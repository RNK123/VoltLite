#include "protocol/SmartLifeImporter.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaLanDiscovery.h"

#include <QDateTime>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRandomGenerator>
#include <QUrl>
#include <QUrlQuery>
#include <QUuid>
#include <algorithm>

namespace {
constexpr int kApiTimeoutMs = 8000;
constexpr int kOpenApiTimeoutMs = 6000;
constexpr qint64 kTokenRefreshMarginMs = 60000;
constexpr qint64 kDefaultExpireSec = 3600;
constexpr int kGcmNonceLength = 12;
constexpr int kGcmMinCipherLength = kGcmNonceLength + 16;
constexpr int kSecretLength = 16;
} // namespace

SmartLifeImporter::SmartLifeImporter(QObject* parent)
    : QObject(parent) {}

QNetworkAccessManager* SmartLifeImporter::nam() {
    if (!m_nam) m_nam = new QNetworkAccessManager(this);
    return m_nam;
}

QString SmartLifeImporter::generateSecret(const QString& rid, const QString& hashKey) {
    const QByteArray mac = TuyaCrypto::hmacSha256(hashKey.toUtf8(), rid.toUtf8());
    return QString::fromLatin1(mac.toHex()).left(kSecretLength);
}

QString SmartLifeImporter::aesGcmEncryptParam(const QString& rawJson, const QString& secret) {
    static constexpr const char kChars[] = "ABCDEFGHJKMNPQRSTWXYZabcdefhijkmnprstwxyz2345678";
    QByteArray nonce(kGcmNonceLength, Qt::Uninitialized);
    for (int i = 0; i < kGcmNonceLength; ++i) {
        nonce[i] = kChars[QRandomGenerator::global()->bounded(static_cast<int>(sizeof(kChars) - 1))];
    }
    const QByteArray enc = TuyaCrypto::aesGcmEncrypt(rawJson.toUtf8(), secret.toUtf8(), nonce);
    return QString::fromLatin1(nonce.toBase64() + enc.toBase64());
}

QString SmartLifeImporter::aesGcmDecryptResult(const QString& cipherBase64, const QString& secret, bool* ok) {
    const QByteArray decoded = QByteArray::fromBase64(cipherBase64.toUtf8());
    if (decoded.size() < kGcmMinCipherLength) {
        if (ok) *ok = false;
        return {};
    }
    const QByteArray nonce = decoded.left(kGcmNonceLength);
    const QByteArray ct = decoded.mid(kGcmNonceLength);
    const QByteArray plain = TuyaCrypto::aesGcmDecrypt(ct, secret.toUtf8(), nonce, {}, ok);
    return QString::fromUtf8(plain);
}

QString SmartLifeImporter::restfulSign(const QString& hashKey, const QString& queryEncdata,
                                       const QString& bodyEncdata, const QMap<QString, QString>& headers) {
    static const QStringList kOrder{"X-appKey", "X-requestId", "X-sid", "X-time", "X-token"};
    QStringList parts;
    for (const QString& k : kOrder) {
        const QString v = headers.value(k);
        if (!v.isEmpty()) parts.append(k + "=" + v);
    }
    const QString signStr = parts.join("||") + queryEncdata + bodyEncdata;
    return QString::fromLatin1(TuyaCrypto::hmacSha256(signStr.toUtf8(), hashKey.toUtf8()).toHex());
}

QList<ChannelConfig> SmartLifeImporter::parseChannelsFromStatus(const QJsonArray& statusArray) {
    QList<ChannelConfig> list;
    auto hasDp = [&](int dp) {
        for (const auto& c : list) if (c.dpId == dp) return true;
        return false;
    };
    for (const auto& elem : statusArray) {
        const QString code = elem.toObject().value("code").toString();
        if (code == "switch" || code == "switch_1" || code == "switch_led") {
            if (!hasDp(1)) list.append(ChannelConfig{1, "Principal", code});
        } else if (code.startsWith("switch_")) {
            bool ok = false;
            const int idx = code.mid(7).toInt(&ok);
            if (ok && idx > 0 && !hasDp(idx)) list.append(ChannelConfig{idx, QString("Canal %1").arg(idx), code});
        }
    }
    std::sort(list.begin(), list.end(), [](const ChannelConfig& a, const ChannelConfig& b) { return a.dpId < b.dpId; });
    if (list.isEmpty()) list.append(ChannelConfig{1, "Principal", "switch_1"});
    return list;
}

DeviceType SmartLifeImporter::mapCategoryToDeviceType(const QString& category, const QList<int>& channelIds) {
    const QString c = category.toLower();
    if (c == "cl" || c == "clkg" || c == "mc") return DeviceType::RollerShutter;
    if (c == "pc") return DeviceType::PowerStrip;
    if (c == "kg" || c == "tdq") return channelIds.size() >= 3 ? DeviceType::PowerStrip : DeviceType::WallSwitch;
    return channelIds.size() >= 3 ? DeviceType::PowerStrip : DeviceType::SmartPlug;
}

void SmartLifeImporter::requestQrToken(const QString& userCode, std::function<void(bool, const QString&)> cb) {
    QUrl url(QString("%1/v1.0/m/life/home-assistant/qrcode/tokens").arg(LOGIN_HOST));
    QUrlQuery q;
    q.addQueryItem("clientid", CLIENT_ID);
    q.addQueryItem("usercode", userCode.trimmed());
    q.addQueryItem("schema", SCHEMA);
    url.setQuery(q);

    QNetworkRequest req(url);
    req.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
    req.setTransferTimeout(kApiTimeoutMs);
    QNetworkReply* reply = nam()->post(req, QByteArray{});
    connect(reply, &QNetworkReply::finished, this, [reply, cb]() {
        const QByteArray body = reply->readAll();
        const auto err = reply->error();
        const QString errStr = reply->errorString();
        reply->deleteLater();
        if (err != QNetworkReply::NoError && body.isEmpty()) { cb(false, errStr); return; }
        const QJsonObject root = QJsonDocument::fromJson(body).object();
        if (!root.value("success").toBool()) {
            cb(false, root.value("msg").toString("Impossible de générer le QR Code"));
            return;
        }
        const QString qr = root.value("result").toObject().value("qrcode").toString();
        if (qr.isEmpty()) cb(false, "Token QR manquant");
        else cb(true, qr);
    });
}

void SmartLifeImporter::pollLoginResult(const QString& qrcode, const QString& userCode,
                                        std::function<void(bool, std::optional<SmartLifeTokenInfo>, const QString&)> cb) {
    QUrl url(QString("%1/v1.0/m/life/home-assistant/qrcode/tokens/%2").arg(LOGIN_HOST, qrcode));
    QUrlQuery q;
    q.addQueryItem("clientid", CLIENT_ID);
    q.addQueryItem("usercode", userCode.trimmed());
    url.setQuery(q);

    QNetworkRequest req(url);
    req.setTransferTimeout(kApiTimeoutMs);
    QNetworkReply* reply = nam()->get(req);
    connect(reply, &QNetworkReply::finished, this, [reply, cb]() {
        const QByteArray body = reply->readAll();
        const auto err = reply->error();
        const QString errStr = reply->errorString();
        reply->deleteLater();
        if (err != QNetworkReply::NoError && body.isEmpty()) { cb(false, std::nullopt, errStr); return; }
        const QJsonObject root = QJsonDocument::fromJson(body).object();
        if (root.value("success").toBool()) {
            const QJsonObject res = root.value("result").toObject();
            const qint64 t = static_cast<qint64>(root.value("t").toDouble(QDateTime::currentMSecsSinceEpoch()));
            const qint64 exp = static_cast<qint64>(res.value("expire_time").toDouble(kDefaultExpireSec));
            SmartLifeTokenInfo info;
            info.endpoint = res.value("endpoint").toString(LOGIN_HOST);
            info.uid = res.value("uid").toString();
            info.accessToken = res.value("access_token").toString();
            info.refreshToken = res.value("refresh_token").toString();
            info.expireTimeMs = t + exp * 1000;
            cb(true, info, {});
        } else {
            cb(true, std::nullopt, {});
        }
    });
}

void SmartLifeImporter::refreshTokenIfNeeded(const SmartLifeTokenInfo& token,
                                             std::function<void(SmartLifeTokenInfo)> onUpdated,
                                             std::function<void(SmartLifeTokenInfo)> onReady) {
    if (token.expireTimeMs - kTokenRefreshMarginMs > QDateTime::currentMSecsSinceEpoch()) {
        onReady(token);
        return;
    }
    customerRequest(token, "GET", "/v1.0/m/token/" + token.refreshToken, {}, {},
                    [token, onUpdated, onReady](bool ok, const QJsonValue& result, const QString&) {
        if (!ok || !result.isObject()) { onReady(token); return; }
        const QJsonObject res = result.toObject();
        SmartLifeTokenInfo updated = token;
        updated.uid = res.value("uid").toString(token.uid);
        updated.accessToken = res.value("accessToken").toString(token.accessToken);
        updated.refreshToken = res.value("refreshToken").toString(token.refreshToken);
        const qint64 exp = static_cast<qint64>(res.value("expireTime").toDouble(kDefaultExpireSec));
        updated.expireTimeMs = QDateTime::currentMSecsSinceEpoch() + exp * 1000;
        if (onUpdated) onUpdated(updated);
        onReady(updated);
    });
}

void SmartLifeImporter::fetchAllDevices(const SmartLifeTokenInfo& token,
                                        std::function<void(bool, const QList<SmartLifeImportedDevice>&, const QString&)> cb) {
    customerRequest(token, "GET", "/v1.0/m/life/users/homes", {}, {},
                    [this, token, cb](bool ok, const QJsonValue& homesVal, const QString& err) {
        if (!ok || !homesVal.isArray()) { cb(false, {}, err.isEmpty() ? "Aucun foyer trouvé" : err); return; }
        const QJsonArray homes = homesVal.toArray();
        if (homes.isEmpty()) { cb(true, {}, {}); return; }

        struct State {
            QList<SmartLifeImportedDevice> devices;
            int remaining = 0;
        };
        auto st = std::make_shared<State>();
        st->remaining = homes.size();

        for (const auto& hVal : homes) {
            const QJsonObject hObj = hVal.toObject();
            const QString ownerId = hObj.value("ownerId").toString();
            const QString homeName = hObj.value("name").toString("Maison");
            const QString params = QJsonDocument(QJsonObject{{"homeId", ownerId}}).toJson(QJsonDocument::Compact);

            customerRequest(token, "GET", "/v1.0/m/life/ha/home/devices", params, {},
                            [st, homeName, cb](bool devOk, const QJsonValue& devVal, const QString&) {
                if (devOk && devVal.isArray()) {
                    for (const auto& dVal : devVal.toArray()) {
                        const QJsonObject d = dVal.toObject();
                        const QString id = d.value("id").toString();
                        if (id.isEmpty()) continue;
                        const QString rawIp = d.value("ip").toString();
                        SmartLifeImportedDevice item;
                        item.id = id;
                        item.name = d.value("name").toString("Appareil Tuya");
                        item.localKey = d.value("local_key").toString();
                        item.category = d.value("category").toString("cz");
                        item.roomName = homeName;
                        item.channels = parseChannelsFromStatus(d.value("status").toArray());
                        item.lanIp = TuyaLanDiscovery::isPrivateLanIp(rawIp) ? rawIp : QString{};
                        st->devices.append(item);
                    }
                }
                st->remaining--;
                if (st->remaining <= 0) cb(true, st->devices, {});
            });
        }
    });
}

void SmartLifeImporter::fetchLocalStrategy(const SmartLifeTokenInfo& token, const QString& deviceId,
                                           std::function<void(bool, const DeviceLocalStrategy&, const QString&)> cb) {
    customerRequest(token, "GET", QString("/v1.0/m/life/devices/%1/status").arg(deviceId), {}, {},
                    [cb](bool ok, const QJsonValue& val, const QString& err) {
        if (!ok || !val.isObject()) { cb(false, {}, err); return; }
        DeviceLocalStrategy st;
        st.shutterSupportsPosition = false;
        const QJsonArray dtos = val.toObject().value("dpStatusRelationDTOS").toArray();
        for (const auto& elem : dtos) {
            const QJsonObject obj = elem.toObject();
            const QString statusCode = obj.value("statusCode").toString();
            if (statusCode == "percent_control" || statusCode == "percent_state") {
                st.shutterSupportsPosition = true;
            }
            if (statusCode == "control") {
                st.shutterControlDp = obj.value("dpId").toInt(1);
                const QJsonObject enumMap = obj.value("enumMappingMap").toObject();
                for (auto it = enumMap.constBegin(); it != enumMap.constEnd(); ++it) {
                    const QString mapped = it.value().toObject().value("value").toString().toLower();
                    if (mapped == "open") st.shutterOpenValue = it.key();
                    else if (mapped == "close") st.shutterCloseValue = it.key();
                    else if (mapped == "stop") st.shutterStopValue = it.key();
                }
            }
        }
        cb(true, st, {});
    });
}

void SmartLifeImporter::fetchDeviceStatus(const SmartLifeTokenInfo& token, const QString& deviceId,
                                          std::function<void(bool, const QMap<QString, QJsonValue>&, const QString&)> cb) {
    const QString params = QJsonDocument(QJsonObject{{"devIds", deviceId}}).toJson(QJsonDocument::Compact);
    customerRequest(token, "GET", "/v1.0/m/life/ha/devices/detail", params, {},
                    [cb](bool ok, const QJsonValue& val, const QString& err) {
        if (!ok || !val.isArray() || val.toArray().isEmpty()) { cb(false, {}, err); return; }
        QMap<QString, QJsonValue> out;
        const QJsonArray stArr = val.toArray().first().toObject().value("status").toArray();
        for (const auto& elem : stArr) {
            const QJsonObject o = elem.toObject();
            const QString code = o.value("code").toString();
            if (!code.isEmpty()) out.insert(code, o.value("value"));
        }
        cb(true, out, {});
    });
}

void SmartLifeImporter::sendDeviceCommands(const SmartLifeTokenInfo& token, const QString& deviceId,
                                           const QList<QPair<QString, QJsonValue>>& commands,
                                           std::function<void(bool, const QString&)> cb) {
    QJsonArray arr;
    for (const auto& pair : commands) {
        arr.append(QJsonObject{{"code", pair.first}, {"value", pair.second}});
    }
    const QString body = QJsonDocument(QJsonObject{{"commands", arr}}).toJson(QJsonDocument::Compact);
    customerRequest(token, "POST", QString("/v1.1/m/thing/%1/commands").arg(deviceId), {}, body,
                    [cb](bool ok, const QJsonValue&, const QString& err) { cb(ok, err); });
}

void SmartLifeImporter::customerRequest(const SmartLifeTokenInfo& token, const QString& method, const QString& path,
                                        const QString& paramsJson, const QString& bodyJson,
                                        std::function<void(bool, const QJsonValue&, const QString&)> cb) {
    const QString rid = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const QByteArray hashKeyBytes = TuyaCrypto::md5((rid + token.refreshToken).toUtf8()).toHex();
    const QString hashKey = QString::fromLatin1(hashKeyBytes);
    const QString secret = generateSecret(rid, hashKey);

    QString queryEnc;
    QUrl url(token.endpoint + path);
    if (!paramsJson.isEmpty()) {
        queryEnc = aesGcmEncryptParam(paramsJson, secret);
        QUrlQuery q;
        q.addQueryItem("encdata", QString::fromLatin1(QUrl::toPercentEncoding(queryEnc)));
        url.setQuery(q);
    }

    QString bodyEnc;
    QByteArray httpBody;
    if (!bodyJson.isEmpty()) {
        bodyEnc = aesGcmEncryptParam(bodyJson, secret);
        httpBody = QJsonDocument(QJsonObject{{"encdata", bodyEnc}}).toJson(QJsonDocument::Compact);
    }

    const QString nowMs = QString::number(QDateTime::currentMSecsSinceEpoch());
    QMap<QString, QString> hdrs{
        {"X-appKey", CLIENT_ID},
        {"X-requestId", rid},
        {"X-sid", ""},
        {"X-time", nowMs},
        {"X-token", token.accessToken}
    };
    hdrs["X-sign"] = restfulSign(hashKey, queryEnc, bodyEnc, hdrs);

    QNetworkRequest req(url);
    req.setTransferTimeout(kApiTimeoutMs);
    for (auto it = hdrs.constBegin(); it != hdrs.constEnd(); ++it) {
        req.setRawHeader(it.key().toUtf8(), it.value().toUtf8());
    }
    if (!httpBody.isEmpty()) req.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");

    QNetworkReply* reply = (method == QLatin1StringView("POST")) ? nam()->post(req, httpBody) : nam()->get(req);
    connect(reply, &QNetworkReply::finished, this, [reply, secret, cb]() {
        const QByteArray raw = reply->readAll();
        const auto err = reply->error();
        const QString errStr = reply->errorString();
        reply->deleteLater();
        if (err != QNetworkReply::NoError && raw.isEmpty()) { cb(false, {}, errStr); return; }

        const QJsonObject root = QJsonDocument::fromJson(raw).object();
        if (!root.value("success").toBool()) {
            cb(false, {}, root.value("msg").toString("Erreur API Tuya / Smart Life"));
            return;
        }
        const QJsonValue resVal = root.value("result");
        if (!resVal.isString() || resVal.toString().isEmpty()) {
            cb(true, resVal, {});
            return;
        }
        bool decOk = false;
        const QString decJson = aesGcmDecryptResult(resVal.toString(), secret, &decOk);
        if (!decOk) { cb(false, {}, "Déchiffrement AES-GCM échoué"); return; }
        const QJsonDocument decDoc = QJsonDocument::fromJson(decJson.toUtf8());
        cb(true, decDoc.isArray() ? QJsonValue(decDoc.array()) : QJsonValue(decDoc.object()), {});
    });
}

void SmartLifeImporter::fetchTuyaCloudDevice(const QString& baseUrl, const QString& accessId, const QString& accessSecret,
                                             const QString& deviceId,
                                             std::function<void(bool, const ImportedTuyaDeviceInfo&, const QString&)> cb) {
    auto signReq = [accessId, accessSecret](const QString& ts, const QString& token, const QString& pathWithQuery) {
        static const QString kEmptySha256 =
            QStringLiteral("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
        const QString signStr = QLatin1StringView("GET\n") + kEmptySha256 + QLatin1StringView("\n\n") + pathWithQuery;
        const QString payload = accessId + token + ts + signStr;
        return QString::fromLatin1(TuyaCrypto::hmacSha256(payload.toUtf8(), accessSecret.toUtf8()).toHex()).toUpper();
    };

    const QString tokenPath = "/v1.0/token?grant_type=1";
    const QString ts1 = QString::number(QDateTime::currentMSecsSinceEpoch());
    QNetworkRequest req1(QUrl(baseUrl + tokenPath));
    req1.setTransferTimeout(kOpenApiTimeoutMs);
    req1.setRawHeader("client_id", accessId.toUtf8());
    req1.setRawHeader("sign", signReq(ts1, "", tokenPath).toUtf8());
    req1.setRawHeader("t", ts1.toUtf8());
    req1.setRawHeader("sign_method", "HMAC-SHA256");

    QNetworkReply* r1 = nam()->get(req1);
    connect(r1, &QNetworkReply::finished, this, [this, r1, baseUrl, accessId, deviceId, signReq, cb]() {
        const QByteArray b1 = r1->readAll();
        r1->deleteLater();
        const QJsonObject j1 = QJsonDocument::fromJson(b1).object();
        if (!j1.value("success").toBool()) {
            cb(false, {}, j1.value("msg").toString("Erreur d'authentification Tuya"));
            return;
        }
        const QString token = j1.value("result").toObject().value("access_token").toString();
        const QString devPath = "/v1.0/devices/" + deviceId;
        const QString ts2 = QString::number(QDateTime::currentMSecsSinceEpoch());
        QNetworkRequest req2(QUrl(baseUrl + devPath));
        req2.setTransferTimeout(kOpenApiTimeoutMs);
        req2.setRawHeader("client_id", accessId.toUtf8());
        req2.setRawHeader("access_token", token.toUtf8());
        req2.setRawHeader("sign", signReq(ts2, token, devPath).toUtf8());
        req2.setRawHeader("t", ts2.toUtf8());
        req2.setRawHeader("sign_method", "HMAC-SHA256");

        QNetworkReply* r2 = nam()->get(req2);
        connect(r2, &QNetworkReply::finished, this, [r2, deviceId, cb]() {
            const QByteArray b2 = r2->readAll();
            r2->deleteLater();
            const QJsonObject j2 = QJsonDocument::fromJson(b2).object();
            if (!j2.value("success").toBool()) {
                cb(false, {}, j2.value("msg").toString("Appareil introuvable"));
                return;
            }
            const QJsonObject res = j2.value("result").toObject();
            ImportedTuyaDeviceInfo info;
            info.deviceId = deviceId;
            info.name = res.value("name").toString("Appareil Tuya");
            info.localKey = res.value("local_key").toString();
            info.category = res.value("category").toString();
            info.channels = parseChannelsFromStatus(res.value("status").toArray());
            cb(true, info, {});
        });
    });
}
