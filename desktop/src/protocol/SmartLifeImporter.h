#pragma once

#include "model/DeviceModels.h"
#include <QJsonArray>
#include <QNetworkAccessManager>
#include <QObject>
#include <functional>
#include <optional>

struct SmartLifeImportedDevice {
    QString id;
    QString name;
    QString localKey;
    QString category;
    QString roomName;
    QList<ChannelConfig> channels;
    QString lanIp;
};

struct ImportedTuyaDeviceInfo {
    QString deviceId;
    QString name;
    QString localKey;
    QString category;
    QList<ChannelConfig> channels;
};

class SmartLifeImporter : public QObject {
    Q_OBJECT
public:
    static constexpr const char* LOGIN_HOST = "https://apigw.iotbing.com";
    static constexpr const char* CLIENT_ID = "HA_3y9q4ak7g4ephrvke";
    static constexpr const char* SCHEMA = "haauthorize";

    explicit SmartLifeImporter(QObject* parent = nullptr);

    void requestQrToken(const QString& userCode, std::function<void(bool ok, const QString& qrOrErr)> cb);
    void pollLoginResult(const QString& qrcode, const QString& userCode,
                         std::function<void(bool ok, std::optional<SmartLifeTokenInfo> token, const QString& err)> cb);
    void refreshTokenIfNeeded(const SmartLifeTokenInfo& token,
                              std::function<void(SmartLifeTokenInfo)> onUpdated,
                              std::function<void(SmartLifeTokenInfo)> onReady);
    void fetchAllDevices(const SmartLifeTokenInfo& token,
                         std::function<void(bool ok, const QList<SmartLifeImportedDevice>& devices, const QString& err)> cb);
    void fetchLocalStrategy(const SmartLifeTokenInfo& token, const QString& deviceId,
                            std::function<void(bool ok, const DeviceLocalStrategy& strategy, const QString& err)> cb);
    void fetchDeviceStatus(const SmartLifeTokenInfo& token, const QString& deviceId,
                           std::function<void(bool ok, const QMap<QString, QJsonValue>& status, const QString& err)> cb);
    void sendDeviceCommands(const SmartLifeTokenInfo& token, const QString& deviceId,
                            const QList<QPair<QString, QJsonValue>>& commands,
                            std::function<void(bool ok, const QString& err)> cb);

    void fetchTuyaCloudDevice(const QString& baseUrl, const QString& accessId, const QString& accessSecret,
                              const QString& deviceId,
                              std::function<void(bool ok, const ImportedTuyaDeviceInfo& info, const QString& err)> cb);

    // Pure helpers (also unit-tested)
    static QString generateSecret(const QString& rid, const QString& hashKey);
    static QString aesGcmEncryptParam(const QString& rawJson, const QString& secret);
    static QString aesGcmDecryptResult(const QString& cipherBase64, const QString& secret, bool* ok = nullptr);
    static QString restfulSign(const QString& hashKey, const QString& queryEncdata,
                               const QString& bodyEncdata, const QMap<QString, QString>& headers);
    static QList<ChannelConfig> parseChannelsFromStatus(const QJsonArray& statusArray);
    static DeviceType mapCategoryToDeviceType(const QString& category, const QList<int>& channelIds);

private:
    void customerRequest(const SmartLifeTokenInfo& token, const QString& method, const QString& path,
                         const QString& paramsJson, const QString& bodyJson,
                         std::function<void(bool ok, const QJsonValue& result, const QString& err)> cb);

    QNetworkAccessManager* nam();
    QNetworkAccessManager* m_nam = nullptr;
};
