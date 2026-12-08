#include "protocol/TuyaLanDiscovery.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaPacket.h"
#include "util/LanNetUtil.h"

#include <QDateTime>
#include <QHostAddress>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QSignalBlocker>
#include <QTcpSocket>
#include <QTimer>
#include <QtEndian>
#include <memory>

namespace TuyaLanDiscovery {

namespace {

constexpr quint16 kUdpPlainPort = 6666;
constexpr quint16 kUdpEncryptedPort = 6667;
constexpr uint32_t kV35Prefix = 0x00006699U;
constexpr int kV35AadOffset = 4;
constexpr int kV35AadLen = 14;
constexpr int kV35IvOffset = 18;
constexpr int kV35IvLen = 12;
constexpr int kV35CipherOffset = 30;
constexpr int kV35GcmTagBytes = 16;
constexpr int kV35SuffixBytes = 4;
constexpr int kV35MinFrameSize = kV35CipherOffset + kV35GcmTagBytes + kV35SuffixBytes;
constexpr int kMinFrameSize = 24;
constexpr int kHeaderSize = 16;
constexpr int kTrailerSize = 8;
constexpr int kMinKeyLength = 16;
constexpr int kMaxProbeConcurrency = 64;
constexpr int kProbeTimeoutMs = 700;
constexpr int kVerifyTimeoutMs = 1200;

std::optional<DiscoveredTuyaDevice> parseDiscoveredJson(const char* ptr, qsizetype len,
                                                        const QString& fallbackIp,
                                                        QLatin1StringView defaultVersion) {
    qsizetype s = 0;
    qsizetype e = len;
    LanNetUtil::trimAsciiBounds(ptr, s, e);
    if (s >= e || ptr[s] != '{') return std::nullopt;

    const QJsonDocument doc = QJsonDocument::fromJson(QByteArray::fromRawData(ptr + s, e - s));
    if (!doc.isObject()) return std::nullopt;
    const QJsonObject obj = doc.object();
    const QString ip = obj.value(QLatin1StringView("ip")).toString(fallbackIp);
    const QString gwId = obj.value(QLatin1StringView("gwId")).toString();
    if (ip.isEmpty() || gwId.isEmpty()) return std::nullopt;

    return DiscoveredTuyaDevice{
        ip, gwId,
        obj.value(QLatin1StringView("productKey")).toString(),
        obj.value(QLatin1StringView("version")).toString(defaultVersion),
        QDateTime::currentMSecsSinceEpoch()
    };
}

std::optional<DiscoveredTuyaDevice> parseV35UdpFrame(const QByteArray& data, const QString& fallbackIp) {
    if (data.size() < kV35MinFrameSize) return std::nullopt;
    const QByteArray aad = data.mid(kV35AadOffset, kV35AadLen);
    const QByteArray iv = data.mid(kV35IvOffset, kV35IvLen);
    const QByteArray cipherAndTag = data.mid(kV35CipherOffset, data.size() - kV35CipherOffset - kV35SuffixBytes);

    bool ok = false;
    const QByteArray plain = TuyaCrypto::aesGcmDecrypt(cipherAndTag, TuyaCrypto::udpBroadcastKey(), iv, aad, &ok);
    if (!ok) return std::nullopt;

    const qsizetype offset = (plain.size() > 4 && plain[0] == '\0' && plain[1] == '\0') ? 4 : 0;
    return parseDiscoveredJson(plain.constData() + offset, plain.size() - offset,
                               fallbackIp, QLatin1StringView("3.5"));
}

void closeUdpSocket(QUdpSocket*& sock) {
    if (!sock) return;
    {
        QSignalBlocker blocker(sock);
        sock->close();
    }
    sock->deleteLater();
    sock = nullptr;
}

} // namespace

bool isPrivateLanIp(const QString& ip) {
    return LanNetUtil::isPrivateLanIp(ip);
}

QString findLocalWifiIpv4() {
    return LanNetUtil::collectLocalNetworkInfo().preferredLocalIp;
}

std::optional<DiscoveredTuyaDevice> parseUdpFrame(const QByteArray& data, bool encrypted, const QString& fallbackIp) {
    if (data.size() < kMinFrameSize) return std::nullopt;
    const auto* p = reinterpret_cast<const uchar*>(data.constData());
    const uint32_t prefix = qFromBigEndian<uint32_t>(p);
    if (prefix == kV35Prefix) return parseV35UdpFrame(data, fallbackIp);
    if (prefix != TuyaPacket::PREFIX) return std::nullopt;

    const uint32_t length = qFromBigEndian<uint32_t>(p + 12);
    if (length < static_cast<uint32_t>(kTrailerSize) ||
        length > static_cast<uint32_t>(LanNetUtil::kMaxDatagramBytes) ||
        static_cast<uint64_t>(length) > static_cast<uint64_t>(data.size() - kHeaderSize)) {
        return std::nullopt;
    }
    const int payloadEnd = kHeaderSize + static_cast<int>(length) - kTrailerSize;
    if (payloadEnd <= kHeaderSize) return std::nullopt;

    int starts[2] = {20, kHeaderSize};
    if (encrypted && (payloadEnd - kHeaderSize) % 16 == 0 && (payloadEnd - 20) % 16 != 0) {
        starts[0] = kHeaderSize;
        starts[1] = 20;
    }

    for (int start : starts) {
        if (payloadEnd <= start) continue;
        const char* rawPtr = data.constData() + start;
        const int rawLen = payloadEnd - start;
        QByteArray decBuf;
        const char* jsonPtr = rawPtr;
        qsizetype jsonLen = rawLen;
        if (encrypted) {
            bool ok = false;
            decBuf = TuyaCrypto::aesEcbDecrypt(rawPtr, rawLen, TuyaCrypto::udpBroadcastKey(), &ok);
            if (!ok) continue;
            jsonPtr = decBuf.constData();
            jsonLen = decBuf.size();
        }
        if (auto dev = parseDiscoveredJson(jsonPtr, jsonLen, fallbackIp, QLatin1StringView("3.3"))) {
            return dev;
        }
    }
    return std::nullopt;
}

void probeLanPort6668(QObject* context, std::function<void(QStringList)> callback) {
    const QString localIp = findLocalWifiIpv4();
    if (localIp.isEmpty()) {
        if (callback) callback({});
        return;
    }
    const QString prefixDot = localIp.left(localIp.lastIndexOf('.') + 1);

    struct State {
        QStringList queue;
        QStringList found;
        qsizetype nextIdx = 0;
        int inFlight = 0;
        bool done = false;
    };
    auto state = std::make_shared<State>();
    state->queue = LanNetUtil::buildSubnetScanQueue({prefixDot}, {localIp}, prefixDot);
    QPointer<QObject> guard(context);

    auto pump = std::make_shared<std::function<void()>>();
    std::weak_ptr<std::function<void()>> weakPump = pump;
    *pump = [context, state, guard, callback, weakPump]() {
        auto self = weakPump.lock();
        if (!self) return;
        if (!guard || state->done) {
            *self = nullptr;
            return;
        }
        if (state->nextIdx >= state->queue.size() && state->inFlight == 0) {
            state->done = true;
            auto cb = callback;
            auto results = std::move(state->found);
            *self = nullptr;
            if (cb) cb(std::move(results));
            return;
        }
        while (state->inFlight < kMaxProbeConcurrency && state->nextIdx < state->queue.size()) {
            const QString target = state->queue[state->nextIdx++];
            state->inFlight++;

            auto* sock = new QTcpSocket(context);
            auto* timer = new QTimer(sock);
            timer->setSingleShot(true);
            auto finished = std::make_shared<bool>(false);

            auto completeOne = [sock, timer, finished, state, guard, self](bool open, const QString& ip) {
                if (*finished) return;
                *finished = true;
                if (timer->isActive()) timer->stop();
                LanNetUtil::abortSocketQuietly(sock);
                sock->deleteLater();
                if (open) state->found.append(ip);
                state->inFlight--;
                if (guard && *self) (*self)();
            };

            QObject::connect(sock, &QTcpSocket::connected, sock, [completeOne, target]() { completeOne(true, target); });
            QObject::connect(sock, &QTcpSocket::errorOccurred, sock, [completeOne](QAbstractSocket::SocketError) { completeOne(false, {}); });
            QObject::connect(timer, &QTimer::timeout, sock, [completeOne]() { completeOne(false, {}); });

            timer->start(kProbeTimeoutMs);
            sock->connectToHost(target, LanNetUtil::kTuyaTcpPort);
        }
    };
    (*pump)();
}

void verifyDeviceAtIp(QObject* context, const QString& ip, const QString& deviceId, const QString& localKey,
                      std::function<void(std::optional<TuyaProtocolVersion>)> callback) {
    if (localKey.size() < kMinKeyLength) {
        if (callback) callback(std::nullopt);
        return;
    }
    const QByteArray key = localKey.toUtf8().left(kMinKeyLength);
    const QByteArray devIdUtf8 = deviceId.toUtf8();
    QPointer<QObject> guard(context);

    static constexpr TuyaProtocolVersion kVersions[3] = {
        TuyaProtocolVersion::V3_1, TuyaProtocolVersion::V3_3, TuyaProtocolVersion::V3_4
    };

    auto tryVersion = std::make_shared<std::function<void(int)>>();
    std::weak_ptr<std::function<void(int)>> weakTry = tryVersion;
    *tryVersion = [context, guard, ip, deviceId, devIdUtf8, key, callback, weakTry](int step) {
        auto self = weakTry.lock();
        if (!self) return;
        if (!guard || step >= 3) {
            auto cb = callback;
            *self = nullptr;
            if (guard && cb) cb(std::nullopt);
            return;
        }
        const TuyaProtocolVersion ver = kVersions[step];

        auto* sock = new QTcpSocket(context);
        auto* timer = new QTimer(sock);
        timer->setSingleShot(true);

        struct ProbeCtx {
            QByteArray buffer;
            QByteArray localNonce;
            QByteArray sessionKey;
            bool v34NegSent = false;
            bool finished = false;
        };
        auto pctx = std::make_shared<ProbeCtx>();
        pctx->sessionKey = key;

        auto finish = [sock, timer, pctx, guard, callback, self, step](std::optional<TuyaProtocolVersion> matched) {
            if (pctx->finished) return;
            pctx->finished = true;
            timer->stop();
            LanNetUtil::abortSocketQuietly(sock);
            sock->deleteLater();
            if (matched.has_value()) {
                auto cb = callback;
                *self = nullptr;
                if (guard && cb) cb(matched);
            } else if (*self) {
                (*self)(step + 1);
            }
        };

        QObject::connect(timer, &QTimer::timeout, sock, [finish]() { finish(std::nullopt); });
        QObject::connect(sock, &QTcpSocket::errorOccurred, sock, [finish](QAbstractSocket::SocketError) { finish(std::nullopt); });

        QObject::connect(sock, &QTcpSocket::connected, sock, [sock, ver, devIdUtf8, key, pctx]() {
            sock->setSocketOption(QAbstractSocket::LowDelayOption, 1);
            if (ver == TuyaProtocolVersion::V3_4) {
                TuyaCrypto::fillRandomNonce16(pctx->localNonce);
                sock->write(TuyaPacket::encodeV34(1, TuyaPacket::CMD_SESS_KEY_NEG_START, pctx->localNonce, key));
                pctx->v34NegSent = true;
            } else if (ver == TuyaProtocolVersion::V3_1) {
                sock->write(TuyaPacket::encodeV31(1, TuyaPacket::CMD_DP_QUERY,
                                                  TuyaPacket::buildV31QueryJsonUtf8(devIdUtf8), key));
            } else {
                const QByteArray q = TuyaPacket::buildQueryJsonUtf8(devIdUtf8, QDateTime::currentSecsSinceEpoch());
                sock->write(TuyaPacket::encodeV33(1, TuyaPacket::CMD_DP_QUERY, q, key));
            }
            sock->flush();
        });

        QObject::connect(sock, &QTcpSocket::readyRead, sock, [sock, ver, deviceId, devIdUtf8, key, pctx, finish]() {
            if (pctx->buffer.isEmpty()) pctx->buffer = sock->readAll();
            else pctx->buffer.append(sock->readAll());
            while (auto frameOpt = TuyaPacket::extractCompleteFrame(pctx->buffer)) {
                if (ver == TuyaProtocolVersion::V3_4 && pctx->v34NegSent) {
                    const auto dec = TuyaPacket::decode(*frameOpt, key, TuyaProtocolVersion::V3_4);
                    if (dec && dec->cmd == TuyaPacket::CMD_SESS_KEY_NEG_RESP && dec->rawPayload.size() >= kMinKeyLength) {
                        const QByteArray rNonce = dec->rawPayload.left(kMinKeyLength);
                        const QByteArray finishPayload = TuyaCrypto::hmacSha256(rNonce, key);
                        sock->write(TuyaPacket::encodeV34(2, TuyaPacket::CMD_SESS_KEY_NEG_FINISH, finishPayload, key));
                        pctx->sessionKey = TuyaCrypto::deriveV34SessionKey(pctx->localNonce, rNonce, key);
                        pctx->v34NegSent = false;
                        const QByteArray q = TuyaPacket::buildQueryJsonUtf8(devIdUtf8, QDateTime::currentSecsSinceEpoch());
                        sock->write(TuyaPacket::encodeV34(3, TuyaPacket::CMD_DP_QUERY_NEW, q, pctx->sessionKey));
                        sock->flush();
                        continue;
                    }
                }

                const auto dec = TuyaPacket::decode(*frameOpt, pctx->sessionKey, ver);
                if (dec && dec->returnCode == 0 && !dec->jsonText.isEmpty()) {
                    const QString respDevId = TuyaPacket::extractDevIdFromJson(dec->jsonText);
                    if (respDevId.isEmpty() || respDevId == deviceId) {
                        finish(ver);
                        return;
                    }
                }
            }
        });

        timer->start(kVerifyTimeoutMs);
        sock->connectToHost(ip, LanNetUtil::kTuyaTcpPort);
    };

    (*tryVersion)(0);
}

UdpScanner::UdpScanner(QObject* parent) : QObject(parent) {}
UdpScanner::~UdpScanner() { stop(); }

void UdpScanner::start() {
    if (m_running) return;
    m_running = true;

    auto bindListener = [this](quint16 port, bool encrypted) {
        auto* sock = new QUdpSocket(this);
        sock->bind(QHostAddress::AnyIPv4, port, QUdpSocket::ShareAddress | QUdpSocket::ReuseAddressHint);
        connect(sock, &QUdpSocket::readyRead, this, [this, sock, encrypted]() { readSocket(sock, encrypted); });
        return sock;
    };
    m_sock6666 = bindListener(kUdpPlainPort, false);
    m_sock6667 = bindListener(kUdpEncryptedPort, true);
}

void UdpScanner::stop() {
    m_running = false;
    closeUdpSocket(m_sock6666);
    closeUdpSocket(m_sock6667);
}

void UdpScanner::readSocket(QUdpSocket* sock, bool encrypted) {
    while (sock && sock->hasPendingDatagrams()) {
        const qint64 sz = sock->pendingDatagramSize();
        if (sz <= 0 || sz > LanNetUtil::kMaxDatagramBytes) {
            sock->readDatagram(nullptr, 0);
            continue;
        }
        QByteArray data(static_cast<qsizetype>(sz), Qt::Uninitialized);
        QHostAddress sender;
        sock->readDatagram(data.data(), data.size(), &sender);
        if (auto dev = parseUdpFrame(data, encrypted, sender.toString())) {
            emit deviceDiscovered(*dev);
        }
    }
}

} // namespace TuyaLanDiscovery
