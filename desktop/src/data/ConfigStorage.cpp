#include "data/ConfigStorage.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QSaveFile>
#include <QStandardPaths>

namespace {

constexpr QFileDevice::Permissions kOwnerReadWrite = QFileDevice::ReadOwner | QFileDevice::WriteOwner;

QList<DeviceConfig> parseDevices(const QJsonObject& root) {
    QList<DeviceConfig> list;
    const QJsonArray arr = root.value(QLatin1StringView("devices")).toArray();
    list.reserve(arr.size());
    for (const auto& v : arr) {
        if (v.isObject()) list.append(DeviceConfig::fromJson(v.toObject()));
    }
    return list;
}

std::optional<SmartLifeTokenInfo> parseToken(const QJsonObject& root) {
    const QJsonValue val = root.value(QLatin1StringView("smartLifeToken"));
    if (!val.isObject()) return std::nullopt;
    const auto tok = SmartLifeTokenInfo::fromJson(val.toObject());
    return tok.isValid() ? std::optional<SmartLifeTokenInfo>(tok) : std::nullopt;
}

} // namespace

ConfigStorage::ConfigStorage(QString filePath)
    : m_filePath(std::move(filePath)) {}

QString ConfigStorage::defaultConfigPath() {
    const QString base = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation);
    return base + QLatin1StringView("/voltlite/config.json");
}

QJsonObject ConfigStorage::readRoot(QByteArray* rawOut) const {
    QFile f(m_filePath);
    if (!f.open(QIODevice::ReadOnly)) return QJsonObject{};
    const QByteArray raw = f.readAll();
    if (rawOut) *rawOut = raw;
    const QJsonDocument doc = QJsonDocument::fromJson(raw);
    return doc.isObject() ? doc.object() : QJsonObject{};
}

void ConfigStorage::writeRoot(const QJsonObject& root, const QByteArray& previousRaw) const {
    const QByteArray encoded = QJsonDocument(root).toJson(QJsonDocument::Indented);
    if (!previousRaw.isEmpty() && encoded == previousRaw) {
        return;
    }

    const QFileInfo info(m_filePath);
    const QString dirPath = info.absolutePath();
    if (!QDir(dirPath).exists()) {
        QDir().mkpath(dirPath);
    }

    QSaveFile out(m_filePath);
    if (!out.open(QIODevice::WriteOnly)) return;
    out.setPermissions(kOwnerReadWrite);
    if (out.write(encoded) != encoded.size()) {
        out.cancelWriting();
        return;
    }
    if (out.commit()) {
        QFile::setPermissions(m_filePath, kOwnerReadWrite);
    }
}

ConfigStorage::LoadedConfig ConfigStorage::loadAll() const {
    const QJsonObject root = readRoot();
    LoadedConfig cfg;
    cfg.localOnlyMode = root.value(QLatin1StringView("localOnlyMode")).toBool(true);
    cfg.token = parseToken(root);
    cfg.devices = parseDevices(root);
    return cfg;
}

QList<DeviceConfig> ConfigStorage::loadDevices() const {
    return parseDevices(readRoot());
}

void ConfigStorage::saveDevices(const QList<DeviceConfig>& devices) const {
    QByteArray prev;
    QJsonObject root = readRoot(&prev);
    QJsonArray arr;
    for (const auto& d : devices) arr.append(d.toJson());
    root.insert(QStringLiteral("devices"), arr);
    writeRoot(root, prev);
}

std::optional<SmartLifeTokenInfo> ConfigStorage::loadSmartLifeToken() const {
    return parseToken(readRoot());
}

void ConfigStorage::saveSmartLifeToken(const std::optional<SmartLifeTokenInfo>& token) const {
    QByteArray prev;
    QJsonObject root = readRoot(&prev);
    if (token.has_value()) {
        root.insert(QStringLiteral("smartLifeToken"), token->toJson());
    } else {
        root.remove(QLatin1StringView("smartLifeToken"));
    }
    writeRoot(root, prev);
}

bool ConfigStorage::loadLocalOnlyMode() const {
    return readRoot().value(QLatin1StringView("localOnlyMode")).toBool(true);
}

void ConfigStorage::saveLocalOnlyMode(bool enabled) const {
    QByteArray prev;
    QJsonObject root = readRoot(&prev);
    root.insert(QStringLiteral("localOnlyMode"), enabled);
    writeRoot(root, prev);
}
