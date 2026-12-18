#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QJsonValue>
#include <QList>
#include <QMap>
#include <QString>

enum class DeviceType {
    SmartPlug,
    PowerStrip,
    WallSwitch,
    RollerShutter
};

enum class TuyaProtocolVersion {
    V3_1,
    V3_3,
    V3_4
};

enum class ConnectionState {
    Connected,
    Cloud,
    Connecting,
    Offline
};

enum class ShutterDirection {
    Idle,
    Opening,
    Closing
};

inline QString deviceTypeToString(DeviceType t) {
    switch (t) {
        case DeviceType::SmartPlug: return QStringLiteral("SMART_PLUG");
        case DeviceType::PowerStrip: return QStringLiteral("POWER_STRIP");
        case DeviceType::WallSwitch: return QStringLiteral("WALL_SWITCH");
        case DeviceType::RollerShutter: return QStringLiteral("ROLLER_SHUTTER");
    }
    return QStringLiteral("SMART_PLUG");
}

inline DeviceType deviceTypeFromString(const QString& s) {
    if (s == QLatin1StringView("POWER_STRIP")) return DeviceType::PowerStrip;
    if (s == QLatin1StringView("WALL_SWITCH")) return DeviceType::WallSwitch;
    if (s == QLatin1StringView("ROLLER_SHUTTER")) return DeviceType::RollerShutter;
    return DeviceType::SmartPlug;
}

inline QString protocolCode(TuyaProtocolVersion v) {
    switch (v) {
        case TuyaProtocolVersion::V3_1: return QStringLiteral("3.1");
        case TuyaProtocolVersion::V3_3: return QStringLiteral("3.3");
        case TuyaProtocolVersion::V3_4: return QStringLiteral("3.4");
    }
    return QStringLiteral("3.3");
}

inline TuyaProtocolVersion protocolFromCode(const QString& raw) {
    if (raw.startsWith(QLatin1StringView("3.1")) || raw == QLatin1StringView("V3_1")) return TuyaProtocolVersion::V3_1;
    if (raw.startsWith(QLatin1StringView("3.4")) || raw == QLatin1StringView("V3_4")) return TuyaProtocolVersion::V3_4;
    return TuyaProtocolVersion::V3_3;
}

struct ChannelConfig {
    int dpId = 1;
    QString name = "Principal";
    QString commandCode = "switch_1";

    QJsonObject toJson() const {
        return QJsonObject{
            {"dpId", dpId},
            {"name", name},
            {"commandCode", commandCode}
        };
    }

    static ChannelConfig fromJson(const QJsonObject& obj) {
        ChannelConfig c;
        c.dpId = obj.value("dpId").toInt(1);
        c.name = obj.value("name").toString("Principal");
        c.commandCode = obj.value("commandCode").toString("switch_1");
        return c;
    }
};

struct DeviceConfig {
    QString id;
    QString name;
    QString room = "Maison";
    DeviceType type = DeviceType::SmartPlug;
    QString ip;
    QString deviceId;
    QString localKey;
    TuyaProtocolVersion protocolVersion = TuyaProtocolVersion::V3_3;
    QList<ChannelConfig> channels;

    int shutterControlDp = 1;
    int shutterPositionDp = 2;
    int shutterCurrentPosDp = 3;
    bool shutterUseOnOff = false;
    QString shutterOpenValue = "open";
    QString shutterCloseValue = "close";
    QString shutterStopValue = "stop";
    bool shutterSupportsPosition = true;
    bool strategySynced = false;

    int powerDp = 19;
    int voltageDp = 20;
    int currentDp = 18;
    int countdownDp = 9;

    ShutterDirection resolveShutterDirection(const QString& rawValue, ShutterDirection fallback) const {
        const QStringView trimmed = QStringView(rawValue).trimmed();
        if (trimmed.isEmpty()) return fallback;
        if (trimmed.compare(QLatin1StringView("open"), Qt::CaseInsensitive) == 0 ||
            trimmed.compare(QLatin1StringView("on"), Qt::CaseInsensitive) == 0 ||
            trimmed.compare(shutterOpenValue, Qt::CaseInsensitive) == 0) {
            return ShutterDirection::Opening;
        }
        if (trimmed.compare(QLatin1StringView("close"), Qt::CaseInsensitive) == 0 ||
            trimmed.compare(QLatin1StringView("off"), Qt::CaseInsensitive) == 0 ||
            trimmed.compare(shutterCloseValue, Qt::CaseInsensitive) == 0) {
            return ShutterDirection::Closing;
        }
        if (trimmed.compare(QLatin1StringView("stop"), Qt::CaseInsensitive) == 0 ||
            trimmed.compare(shutterStopValue, Qt::CaseInsensitive) == 0) {
            return ShutterDirection::Idle;
        }
        return fallback;
    }

    QJsonObject toJson() const {
        QJsonArray chArr;
        for (const auto& ch : channels) chArr.append(ch.toJson());
        return QJsonObject{
            {"id", id},
            {"name", name},
            {"room", room},
            {"type", deviceTypeToString(type)},
            {"ip", ip},
            {"deviceId", deviceId},
            {"localKey", localKey},
            {"protocolVersion", protocolCode(protocolVersion)},
            {"channels", chArr},
            {"shutterControlDp", shutterControlDp},
            {"shutterPositionDp", shutterPositionDp},
            {"shutterCurrentPosDp", shutterCurrentPosDp},
            {"shutterUseOnOff", shutterUseOnOff},
            {"shutterOpenValue", shutterOpenValue},
            {"shutterCloseValue", shutterCloseValue},
            {"shutterStopValue", shutterStopValue},
            {"shutterSupportsPosition", shutterSupportsPosition},
            {"strategySynced", strategySynced},
            {"powerDp", powerDp},
            {"voltageDp", voltageDp},
            {"currentDp", currentDp},
            {"countdownDp", countdownDp}
        };
    }

    static DeviceConfig fromJson(const QJsonObject& obj) {
        DeviceConfig d;
        d.id = obj.value("id").toString();
        d.name = obj.value("name").toString();
        d.room = obj.value("room").toString("Maison");
        d.type = deviceTypeFromString(obj.value("type").toString());
        d.ip = obj.value("ip").toString();
        d.deviceId = obj.value("deviceId").toString();
        d.localKey = obj.value("localKey").toString();
        d.protocolVersion = protocolFromCode(obj.value("protocolVersion").toString("3.3"));
        const QJsonArray chArr = obj.value("channels").toArray();
        d.channels.reserve(chArr.size());
        for (const auto& v : chArr) d.channels.append(ChannelConfig::fromJson(v.toObject()));
        d.shutterControlDp = obj.value("shutterControlDp").toInt(1);
        d.shutterPositionDp = obj.value("shutterPositionDp").toInt(2);
        d.shutterCurrentPosDp = obj.value("shutterCurrentPosDp").toInt(3);
        d.shutterUseOnOff = obj.value("shutterUseOnOff").toBool(false);
        d.shutterOpenValue = obj.value("shutterOpenValue").toString("open");
        d.shutterCloseValue = obj.value("shutterCloseValue").toString("close");
        d.shutterStopValue = obj.value("shutterStopValue").toString("stop");
        d.shutterSupportsPosition = obj.value("shutterSupportsPosition").toBool(true);
        d.strategySynced = obj.value("strategySynced").toBool(false);
        d.powerDp = obj.value("powerDp").toInt(19);
        d.voltageDp = obj.value("voltageDp").toInt(20);
        d.currentDp = obj.value("currentDp").toInt(18);
        d.countdownDp = obj.value("countdownDp").toInt(9);
        return d;
    }
};

struct PowerMetrics {
    static constexpr int kMaxHistorySamples = 24;

    double watts = 0.0;
    double voltage = 230.0;
    int currentMa = 0;
    QList<double> historyWatts;

    void recordWatts(double w) {
        watts = w;
        historyWatts.append(w);
        if (historyWatts.size() > kMaxHistorySamples) {
            historyWatts.removeFirst();
        }
    }
};

struct DeviceRuntimeState {
    ConnectionState connectionState = ConnectionState::Offline;
    int latencyMs = -1;
    QString errorMessage;
    QMap<int, QJsonValue> dps;
    QMap<int, bool> channelStates;
    QMap<int, int> countdownSeconds;
    PowerMetrics power;
    int shutterPosition = 0;
    ShutterDirection shutterMoving = ShutterDirection::Idle;

    bool isAnyOn() const {
        for (bool on : channelStates) {
            if (on) return true;
        }
        return false;
    }

    int activeCount() const {
        int c = 0;
        for (bool on : channelStates) {
            if (on) ++c;
        }
        return c;
    }
};

struct SmartLifeTokenInfo {
    QString endpoint;
    QString uid;
    QString accessToken;
    QString refreshToken;
    qint64 expireTimeMs = 0;

    bool isValid() const { return !accessToken.isEmpty() && !refreshToken.isEmpty(); }

    QJsonObject toJson() const {
        return QJsonObject{
            {"endpoint", endpoint},
            {"uid", uid},
            {"accessToken", accessToken},
            {"refreshToken", refreshToken},
            {"expireTimeMs", expireTimeMs}
        };
    }

    static SmartLifeTokenInfo fromJson(const QJsonObject& obj) {
        SmartLifeTokenInfo t;
        t.endpoint = obj.value("endpoint").toString();
        t.uid = obj.value("uid").toString();
        t.accessToken = obj.value("accessToken").toString();
        t.refreshToken = obj.value("refreshToken").toString();
        t.expireTimeMs = static_cast<qint64>(obj.value("expireTimeMs").toDouble(0));
        return t;
    }
};

struct DiscoveredTuyaDevice {
    QString ip;
    QString gwId;
    QString productKey;
    QString version;
    qint64 lastSeenMs = 0;
};

struct DeviceLocalStrategy {
    int shutterControlDp = 1;
    QString shutterOpenValue = "open";
    QString shutterCloseValue = "close";
    QString shutterStopValue = "stop";
    bool shutterSupportsPosition = true;
};
