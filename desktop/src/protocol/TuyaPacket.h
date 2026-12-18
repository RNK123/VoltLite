#pragma once

#include "model/DeviceModels.h"
#include <QByteArray>
#include <QJsonValue>
#include <QMap>
#include <QString>
#include <cstdint>
#include <optional>

struct DecodedPacket {
    int seqNo = 0;
    int cmd = 0;
    int returnCode = 0;
    QByteArray rawPayload;
    QString jsonText;
};

namespace TuyaPacket {

constexpr uint32_t PREFIX = 0x000055AAU;
constexpr uint32_t SUFFIX = 0x0000AA55U;

constexpr int CMD_UDP = 0;
constexpr int CMD_SESS_KEY_NEG_START = 3;
constexpr int CMD_SESS_KEY_NEG_RESP = 4;
constexpr int CMD_SESS_KEY_NEG_FINISH = 5;
constexpr int CMD_CONTROL = 7;
constexpr int CMD_STATUS = 8;
constexpr int CMD_HEART_BEAT = 9;
constexpr int CMD_DP_QUERY = 10;
constexpr int CMD_CONTROL_NEW = 13;
constexpr int CMD_DP_QUERY_NEW = 16;
constexpr int CMD_UDP_NEW = 19;

QByteArray encodeV31(int seqNo, int cmd, const QByteArray& payload, const QByteArray& key);
QByteArray encodeV33(int seqNo, int cmd, const QByteArray& payload, const QByteArray& key);
QByteArray encodeV34(int seqNo, int cmd, const QByteArray& payload, const QByteArray& sessionKey);

std::optional<DecodedPacket> decode(const QByteArray& frame, const QByteArray& key, TuyaProtocolVersion version);
std::optional<QByteArray> extractCompleteFrame(QByteArray& buffer);

QByteArray buildControlJson(const QString& deviceId, const QMap<int, QJsonValue>& dps, qint64 timestampSec, bool isV34);
QByteArray buildControlJsonUtf8(const QByteArray& deviceIdUtf8, const QMap<int, QJsonValue>& dps, qint64 timestampSec, bool isV34);
QByteArray buildQueryJson(const QString& deviceId, qint64 timestampSec);
QByteArray buildQueryJsonUtf8(const QByteArray& deviceIdUtf8, qint64 timestampSec);
QByteArray buildV31QueryJsonUtf8(const QByteArray& deviceIdUtf8);

bool parsePayloadJson(const QByteArray& jsonUtf8, QString& outDevId, QMap<int, QJsonValue>& outDps);
QMap<int, QJsonValue> parseDpsFromJson(const QString& jsonText);
QString extractDevIdFromJson(const QString& jsonText);

} // namespace TuyaPacket
