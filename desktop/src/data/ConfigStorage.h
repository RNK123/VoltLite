#pragma once

#include "model/DeviceModels.h"
#include <QList>
#include <QString>
#include <optional>

class ConfigStorage {
public:
    struct LoadedConfig {
        QList<DeviceConfig> devices;
        std::optional<SmartLifeTokenInfo> token;
        bool localOnlyMode = true;
    };

    explicit ConfigStorage(QString filePath = defaultConfigPath());

    static QString defaultConfigPath();

    LoadedConfig loadAll() const;

    QList<DeviceConfig> loadDevices() const;
    void saveDevices(const QList<DeviceConfig>& devices) const;

    std::optional<SmartLifeTokenInfo> loadSmartLifeToken() const;
    void saveSmartLifeToken(const std::optional<SmartLifeTokenInfo>& token) const;

    bool loadLocalOnlyMode() const;
    void saveLocalOnlyMode(bool enabled) const;

private:
    QJsonObject readRoot(QByteArray* rawOut = nullptr) const;
    void writeRoot(const QJsonObject& root, const QByteArray& previousRaw = {}) const;

    QString m_filePath;
};
