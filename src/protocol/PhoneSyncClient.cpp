#include "protocol/PhoneSyncClient.h"
#include "util/LanNetUtil.h"

#include <QByteArrayAlgorithms>
#include <QHostAddress>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QSet>
#include <QSignalBlocker>
#include <QTcpSocket>
#include <QTimer>
#include <QUdpSocket>
#include <memory>

namespace {

constexpr qsizetype kMaxHttpResponseBytes = 4 * 1024 * 1024;
constexpr int kMaxScanConcurrency = 48;
constexpr int kInfoTimeoutMs = 1100;
constexpr int kExportTimeoutMs = 3000;
constexpr int kUdpRetryDelayMs = 300;
constexpr int kUdpWindowMs = 1500;

inline bool isHttp200(const QByteArray& raw) {
    return raw.startsWith("HTTP/1.1 200") || raw.startsWith("HTTP/1.0 200");
}

int parseContentLength(const char* headers, qsizetype hdrLen) {
    static constexpr char kKey[] = "content-length:";
    static constexpr qsizetype kKeyLen = sizeof(kKey) - 1;
    qsizetype pos = 0;
    while (pos < hdrLen) {
        qsizetype end = pos;
        while (end < hdrLen && headers[end] != '\n') ++end;
        qsizetype lineStart = pos;
        qsizetype lineEnd = end;
        LanNetUtil::trimAsciiBounds(headers, lineStart, lineEnd);
        if (lineEnd - lineStart >= kKeyLen && qstrnicmp(headers + lineStart, kKey, kKeyLen) == 0) {
            qsizetype valStart = lineStart + kKeyLen;
            LanNetUtil::trimAsciiBounds(headers, valStart, lineEnd);
            bool ok = false;
            const int len = QByteArray::fromRawData(headers + valStart, lineEnd - valStart).toInt(&ok);
            if (ok && len >= 0) return len;
        }
        pos = end + 1;
    }
    return -1;
}

QByteArray extractHttpBody(const QByteArray& raw) {
    const qsizetype idx = raw.indexOf("\r\n\r\n");
    return (idx < 0) ? QByteArray{} : raw.mid(idx + 4);
}

void httpGet(
    QObject* context,
    const QString& ip,
    quint16 port,
    const QString& path,
    int timeoutMs,
    std::function<void(bool ok, const QByteArray& body, const QString& err)> callback)
{
    QPointer<QObject> guard(context);
    auto* sock = new QTcpSocket(context);
    auto* timer = new QTimer(sock);
    timer->setSingleShot(true);
    auto buffer = std::make_shared<QByteArray>();
    auto finished = std::make_shared<bool>(false);

    auto finish = [guard, sock, timer, finished, callback](bool ok, const QByteArray& body, const QString& err) {
        if (*finished) return;
        *finished = true;
        if (timer->isActive()) timer->stop();
        LanNetUtil::abortSocketQuietly(sock);
        sock->deleteLater();
        if (guard && callback) callback(ok, body, err);
    };

    QObject::connect(timer, &QTimer::timeout, sock, [finish]() {
        finish(false, {}, QStringLiteral("Délai dépassé"));
    });
    timer->start(timeoutMs);

    QObject::connect(sock, &QTcpSocket::connected, sock, [sock, ip, port, path]() {
        sock->setSocketOption(QAbstractSocket::LowDelayOption, 1);
        QByteArray req;
        req.reserve(64 + path.size() + ip.size());
        req.append("GET ");
        req.append(path.toUtf8());
        req.append(" HTTP/1.1\r\nHost: ");
        req.append(ip.toUtf8());
        req.append(':');
        req.append(QByteArray::number(port));
        req.append("\r\nConnection: close\r\n\r\n");
        sock->write(req);
        sock->flush();
    });

    QObject::connect(sock, &QTcpSocket::readyRead, sock, [sock, buffer, finish]() {
        if (buffer->isEmpty()) *buffer = sock->readAll();
        else buffer->append(sock->readAll());
        if (buffer->size() > kMaxHttpResponseBytes) {
            finish(false, {}, QStringLiteral("Réponse HTTP trop volumineuse"));
            return;
        }
        const qsizetype hdrEnd = buffer->indexOf("\r\n\r\n");
        if (hdrEnd < 0) return;
        const int contentLen = parseContentLength(buffer->constData(), hdrEnd);
        if (contentLen >= 0 && buffer->size() >= hdrEnd + 4 + contentLen) {
            if (isHttp200(*buffer)) {
                finish(true, buffer->mid(hdrEnd + 4, contentLen), {});
            } else {
                finish(false, {}, QStringLiteral("Réponse HTTP invalide"));
            }
        }
    });

    QObject::connect(sock, &QTcpSocket::disconnected, sock, [sock, buffer, finish]() {
        if (sock->bytesAvailable() > 0) {
            if (buffer->isEmpty()) *buffer = sock->readAll();
            else buffer->append(sock->readAll());
        }
        if (buffer->size() > kMaxHttpResponseBytes) {
            finish(false, {}, QStringLiteral("Réponse HTTP trop volumineuse"));
            return;
        }
        if (isHttp200(*buffer)) {
            finish(true, extractHttpBody(*buffer), {});
        } else {
            finish(false, {}, QStringLiteral("Réponse HTTP invalide"));
        }
    });

    QObject::connect(sock, &QTcpSocket::errorOccurred, sock, [sock, finish](QAbstractSocket::SocketError err) {
        // RemoteHostClosedError fires before disconnected() on normal Connection: close EOF.
        if (err == QAbstractSocket::RemoteHostClosedError) return;
        finish(false, {}, sock->errorString());
    });

    sock->connectToHost(ip, port);
}

std::optional<DiscoveredSyncPhone> parseInfoJson(const QByteArray& body, const QString& fallbackIp, quint16 fallbackPort) {
    const QJsonDocument doc = QJsonDocument::fromJson(body);
    if (!doc.isObject()) return std::nullopt;
    const QJsonObject obj = doc.object();
    if (obj.value(QLatin1StringView("app")).toString() != QLatin1StringView("VoltLite")) return std::nullopt;

    DiscoveredSyncPhone phone;
    phone.ip = obj.value(QLatin1StringView("ip")).toString(fallbackIp);
    if (phone.ip.isEmpty()) phone.ip = fallbackIp;
    phone.port = static_cast<quint16>(obj.value(QLatin1StringView("port")).toInt(fallbackPort));
    phone.deviceCount = obj.value(QLatin1StringView("deviceCount")).toInt();
    const auto namesArr = obj.value(QLatin1StringView("names")).toArray();
    phone.deviceNames.reserve(namesArr.size());
    for (const auto& n : namesArr) {
        phone.deviceNames.append(n.toString());
    }
    return phone;
}

void startUdpBroadcastDiscovery(
    QObject* context,
    const QList<QHostAddress>& broadcasts,
    const std::function<void(const DiscoveredSyncPhone&)>& emitFound,
    const std::function<void()>& onDone)
{
    auto* udp = new QUdpSocket(context);
    if (!udp->bind(QHostAddress::AnyIPv4, 0, QUdpSocket::ShareAddress)) {
        udp->deleteLater();
        onDone();
        return;
    }

    const QByteArray probe = QByteArrayLiteral("VOLTLITE_DISCOVER");
    auto sendProbe = [udp, probe, broadcasts]() {
        for (const auto& addr : broadcasts) {
            udp->writeDatagram(probe, addr, PhoneSyncClient::DEFAULT_SYNC_PORT);
        }
    };

    QObject::connect(udp, &QUdpSocket::readyRead, udp, [udp, emitFound]() {
        while (udp->hasPendingDatagrams()) {
            const qint64 sz = udp->pendingDatagramSize();
            if (sz <= 0 || sz > LanNetUtil::kMaxDatagramBytes) {
                udp->readDatagram(nullptr, 0);
                continue;
            }
            QByteArray datagram(static_cast<qsizetype>(sz), Qt::Uninitialized);
            QHostAddress sender;
            quint16 senderPort = 0;
            udp->readDatagram(datagram.data(), datagram.size(), &sender, &senderPort);
            if (auto phone = parseInfoJson(datagram, sender.toString(), PhoneSyncClient::DEFAULT_SYNC_PORT)) {
                emitFound(*phone);
            }
        }
    });

    sendProbe();
    QTimer::singleShot(kUdpRetryDelayMs, udp, sendProbe);
    QTimer::singleShot(kUdpWindowMs, udp, [udp, onDone]() {
        {
            QSignalBlocker blocker(udp);
            udp->close();
        }
        udp->deleteLater();
        onDone();
    });
}

} // namespace

bool PhoneSyncClient::parseSyncPayload(const QByteArray& json, QList<DeviceConfig>& outDevices) {
    outDevices.clear();
    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
    if (err.error != QJsonParseError::NoError) return false;

    QJsonArray arr;
    if (doc.isObject() && doc.object().contains(QLatin1StringView("devices"))) {
        arr = doc.object().value(QLatin1StringView("devices")).toArray();
    } else if (doc.isArray()) {
        arr = doc.array();
    } else {
        return false;
    }

    outDevices.reserve(arr.size());
    for (const auto& v : arr) {
        if (!v.isObject()) continue;
        const auto dev = DeviceConfig::fromJson(v.toObject());
        if (!dev.id.isEmpty() && !dev.localKey.isEmpty()) {
            outDevices.append(dev);
        }
    }
    return !outDevices.isEmpty();
}

void PhoneSyncClient::discoverPhonesIncremental(
    QObject* context,
    std::function<void(const DiscoveredSyncPhone&)> onFound,
    std::function<void()> onFinished)
{
    QPointer<QObject> guard(context);
    auto seenIps = std::make_shared<QSet<QString>>();
    auto remainingChannels = std::make_shared<int>(2);

    auto finishChannel = [guard, remainingChannels, onFinished]() {
        if (--(*remainingChannels) == 0 && guard && onFinished) {
            onFinished();
        }
    };

    auto emitFound = [guard, seenIps, onFound](const DiscoveredSyncPhone& phone) {
        if (!guard || seenIps->contains(phone.ip)) return;
        seenIps->insert(phone.ip);
        if (onFound) onFound(phone);
    };

    const LanNetUtil::LocalNetInfo netInfo = LanNetUtil::collectLocalNetworkInfo();

    // Channel 1: Instant UDP broadcast discovery (~10 ms)
    startUdpBroadcastDiscovery(context, netInfo.broadcasts, emitFound, finishChannel);

    // Channel 2: ARP-first + batched TCP /info fallback (when UDP broadcast is filtered)
    struct ScanState {
        QStringList queue;
        qsizetype nextIdx = 0;
        int inFlight = 0;
    };
    auto scan = std::make_shared<ScanState>();
    scan->queue = LanNetUtil::buildSubnetScanQueue(netInfo.subnets, netInfo.ownIps);
    if (scan->queue.isEmpty()) {
        finishChannel();
        return;
    }

    auto pump = std::make_shared<std::function<void()>>();
    std::weak_ptr<std::function<void()>> weakPump = pump;
    *pump = [guard, context, scan, emitFound, finishChannel, weakPump]() {
        auto self = weakPump.lock();
        if (!self) return;
        if (!guard) {
            *self = nullptr;
            return;
        }
        while (scan->inFlight < kMaxScanConcurrency && scan->nextIdx < scan->queue.size()) {
            const QString ip = scan->queue[scan->nextIdx++];
            scan->inFlight++;
            httpGet(context, ip, DEFAULT_SYNC_PORT, QStringLiteral("/info"), kInfoTimeoutMs,
                [guard, ip, scan, emitFound, finishChannel, self](bool ok, const QByteArray& body, const QString&) {
                    scan->inFlight--;
                    if (ok) {
                        if (auto phone = parseInfoJson(body, ip, DEFAULT_SYNC_PORT)) {
                            emitFound(*phone);
                        }
                    }
                    if (!guard) {
                        *self = nullptr;
                        return;
                    }
                    if (scan->nextIdx < scan->queue.size()) {
                        if (*self) (*self)();
                    } else if (scan->inFlight == 0) {
                        auto doneCb = finishChannel;
                        *self = nullptr;
                        doneCb();
                    }
                });
        }
    };
    (*pump)();
}

void PhoneSyncClient::discoverPhonesOnLan(
    QObject* context,
    std::function<void(QList<DiscoveredSyncPhone>)> callback)
{
    auto results = std::make_shared<QList<DiscoveredSyncPhone>>();
    discoverPhonesIncremental(
        context,
        [results](const DiscoveredSyncPhone& phone) { results->append(phone); },
        [results, callback]() {
            if (callback) callback(*results);
        });
}

void PhoneSyncClient::fetchDevicesFromPhone(
    QObject* context,
    const QString& hostPort,
    std::function<void(bool ok, const QList<DeviceConfig>& devices, const QString& err)> callback)
{
    const QString trimmed = hostPort.trimmed();
    const qsizetype colonIdx = trimmed.lastIndexOf(':');
    QString ip = trimmed;
    quint16 port = DEFAULT_SYNC_PORT;
    if (colonIdx > 0) {
        ip = trimmed.left(colonIdx);
        bool okPort = false;
        const quint16 parsed = trimmed.mid(colonIdx + 1).toUShort(&okPort);
        if (okPort && parsed > 0) port = parsed;
    }

    if (ip.isEmpty()) {
        if (callback) callback(false, {}, QStringLiteral("Adresse IP invalide"));
        return;
    }

    httpGet(context, ip, port, QStringLiteral("/export"), kExportTimeoutMs,
        [callback](bool ok, const QByteArray& body, const QString& err) {
            if (!callback) return;
            if (!ok) {
                callback(false, {}, err.isEmpty() ? QStringLiteral("Connexion impossible") : err);
                return;
            }
            QList<DeviceConfig> devices;
            if (!parseSyncPayload(body, devices)) {
                callback(false, {}, QStringLiteral("Aucun appareil valide reçu"));
                return;
            }
            callback(true, devices, {});
        });
}
