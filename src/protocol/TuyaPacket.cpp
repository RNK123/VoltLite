#include "protocol/TuyaPacket.h"
#include "protocol/TuyaCrypto.h"
#include "util/LanNetUtil.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QtEndian>
#include <charconv>
#include <cmath>
#include <cstring>

namespace TuyaPacket {

namespace {

constexpr int kHeaderSize = 16;
constexpr int kCrcTrailerSize = 8;
constexpr int kV34HmacSize = 32;
constexpr int kV34TrailerSize = kV34HmacSize + 4;
constexpr int kVersionHeaderSize = 15;
constexpr int kV31TagSize = 3;
constexpr int kV31SigSize = 16;
constexpr int kV31PrefixSize = kV31TagSize + kV31SigSize;
constexpr int kMinFrameSize = kHeaderSize + kCrcTrailerSize;
constexpr uint32_t kMaxFrameLength = 65536U;

constexpr char kHeader33[kVersionHeaderSize] = {'3', '.', '3', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
constexpr char kHeader34[kVersionHeaderSize] = {'3', '.', '4', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
constexpr int kStackEncLimit = 1024;

inline bool hasVersionHeader(const char* ptr, int len) {
    return len >= kVersionHeaderSize && ptr[0] == '3' && ptr[1] == '.' && (ptr[2] == '3' || ptr[2] == '4');
}

inline void putU32BE(char* dst, uint32_t v) { qToBigEndian(v, reinterpret_cast<uchar*>(dst)); }
inline uint32_t getU32BE(const char* src) { return qFromBigEndian<uint32_t>(reinterpret_cast<const uchar*>(src)); }

inline void writeFrameHeader(char* p, int seqNo, int cmd, uint32_t lengthField) {
    putU32BE(p + 0, PREFIX);
    putU32BE(p + 4, static_cast<uint32_t>(seqNo));
    putU32BE(p + 8, static_cast<uint32_t>(cmd));
    putU32BE(p + 12, lengthField);
}

inline void writeCrcTrailer(char* p, int hdrAndBody) {
    putU32BE(p + hdrAndBody, TuyaCrypto::crc32(p, hdrAndBody));
    putU32BE(p + hdrAndBody + 4, SUFFIX);
}

QByteArray buildCrcFrame(int seqNo, int cmd, const char* body, int bodyLen) {
    const int hdrAndBody = kHeaderSize + bodyLen;
    QByteArray out(hdrAndBody + kCrcTrailerSize, Qt::Uninitialized);
    char* p = out.data();
    writeFrameHeader(p, seqNo, cmd, static_cast<uint32_t>(bodyLen + kCrcTrailerSize));
    if (bodyLen > 0) std::memcpy(p + kHeaderSize, body, static_cast<size_t>(bodyLen));
    writeCrcTrailer(p, hdrAndBody);
    return out;
}

void appendJsonEscaped(QByteArray& out, const char* data, qsizetype len) {
    static constexpr char kHex[16] = {'0', '1', '2', '3', '4', '5', '6', '7',
                                      '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'};
    out.append('"');
    qsizetype start = 0;
    for (qsizetype i = 0; i < len; ++i) {
        const unsigned char c = static_cast<unsigned char>(data[i]);
        if (c == '"' || c == '\\' || c < 0x20) {
            if (i > start) out.append(data + start, i - start);
            switch (c) {
                case '"':  out.append("\\\"", 2); break;
                case '\\': out.append("\\\\", 2); break;
                case '\b': out.append("\\b", 2); break;
                case '\f': out.append("\\f", 2); break;
                case '\n': out.append("\\n", 2); break;
                case '\r': out.append("\\r", 2); break;
                case '\t': out.append("\\t", 2); break;
                default: {
                    char esc[6] = {'\\', 'u', '0', '0', kHex[(c >> 4) & 0x0FU], kHex[c & 0x0FU]};
                    out.append(esc, 6);
                    break;
                }
            }
            start = i + 1;
        }
    }
    if (len > start) out.append(data + start, len - start);
    out.append('"');
}

inline void appendInt(QByteArray& out, qint64 value) {
    char buf[24];
    const auto res = std::to_chars(buf, buf + sizeof(buf), value);
    if (res.ec == std::errc{}) {
        out.append(buf, static_cast<qsizetype>(res.ptr - buf));
    }
}

void appendJsonValue(QByteArray& out, const QJsonValue& v) {
    switch (v.type()) {
        case QJsonValue::Bool:
            if (v.toBool()) out.append("true", 4);
            else out.append("false", 5);
            break;
        case QJsonValue::Double: {
            const double d = v.toDouble();
            double intPart = 0.0;
            if (std::isfinite(d) && std::modf(d, &intPart) == 0.0 &&
                intPart >= -9007199254740992.0 && intPart <= 9007199254740992.0) {
                appendInt(out, static_cast<qint64>(intPart));
            } else if (std::isfinite(d)) {
                out.append(QByteArray::number(d, 'g', 15));
            } else {
                out.append("null", 4);
            }
            break;
        }
        case QJsonValue::String: {
            const QByteArray u = v.toString().toUtf8();
            appendJsonEscaped(out, u.constData(), u.size());
            break;
        }
        case QJsonValue::Array:
            out.append(QJsonDocument(v.toArray()).toJson(QJsonDocument::Compact));
            break;
        case QJsonValue::Object:
            out.append(QJsonDocument(v.toObject()).toJson(QJsonDocument::Compact));
            break;
        case QJsonValue::Null:
        case QJsonValue::Undefined:
            out.append("null", 4);
            break;
    }
}

inline void extractDpsFromObject(const QJsonObject& root, QMap<int, QJsonValue>& out) {
    QJsonObject dpsObj = root.value(QLatin1StringView("dps")).toObject();
    if (dpsObj.isEmpty()) {
        dpsObj = root.value(QLatin1StringView("data")).toObject().value(QLatin1StringView("dps")).toObject();
    }
    for (auto it = dpsObj.constBegin(); it != dpsObj.constEnd(); ++it) {
        bool ok = false;
        const int dpId = it.key().toInt(&ok);
        if (ok) out.insert(dpId, it.value());
    }
}

} // namespace

QByteArray encodeV31(int seqNo, int cmd, const QByteArray& payload, const QByteArray& key) {
    if (payload.isEmpty() || cmd != CMD_CONTROL) {
        return buildCrcFrame(seqNo, cmd, payload.constData(), static_cast<int>(payload.size()));
    }

    const int plainLen = static_cast<int>(payload.size());
    const int encCap = TuyaCrypto::aesEcbEncryptedSize(plainLen);

    char stackEnc[kStackEncLimit + 16];
    QByteArray heapEnc;
    char* encBuf = stackEnc;
    if (encCap > static_cast<int>(sizeof(stackEnc))) {
        heapEnc.resize(encCap);
        encBuf = heapEnc.data();
    }

    const int encLen = TuyaCrypto::aesEcbEncryptInto(payload.constData(), plainLen, key, encBuf, encCap);
    if (encLen < 0) return {};

    const int b64Len = TuyaCrypto::base64EncodedSize(encLen);
    const int bodyLen = kV31PrefixSize + b64Len;
    const int hdrAndBody = kHeaderSize + bodyLen;

    // 8 trailer bytes after hdrAndBody also cover EVP_EncodeBlock's single trailing NUL.
    QByteArray out(hdrAndBody + kCrcTrailerSize, Qt::Uninitialized);
    char* p = out.data();
    writeFrameHeader(p, seqNo, cmd, static_cast<uint32_t>(bodyLen + kCrcTrailerSize));
    p[kHeaderSize + 0] = '3';
    p[kHeaderSize + 1] = '.';
    p[kHeaderSize + 2] = '1';
    const int b64Offset = kHeaderSize + kV31PrefixSize;
    const int writtenB64 = TuyaCrypto::base64EncodeInto(encBuf, encLen, p + b64Offset);
    TuyaCrypto::tuyaV31SignatureHex(p + b64Offset, writtenB64, key.constData(),
                                    static_cast<int>(key.size()), p + kHeaderSize + kV31TagSize);
    writeCrcTrailer(p, hdrAndBody);
    return out;
}

QByteArray encodeV33(int seqNo, int cmd, const QByteArray& payload, const QByteArray& key) {
    if (payload.isEmpty()) {
        return buildCrcFrame(seqNo, cmd, nullptr, 0);
    }

    const int plainLen = static_cast<int>(payload.size());
    const int prefixLen = (cmd == CMD_CONTROL) ? kVersionHeaderSize : 0;
    const int encCap = TuyaCrypto::aesEcbEncryptedSize(plainLen);
    QByteArray out(kHeaderSize + prefixLen + encCap + kCrcTrailerSize, Qt::Uninitialized);
    char* p = out.data();
    if (prefixLen > 0) std::memcpy(p + kHeaderSize, kHeader33, kVersionHeaderSize);
    const int encLen = TuyaCrypto::aesEcbEncryptInto(payload.constData(), plainLen, key,
                                                     p + kHeaderSize + prefixLen, encCap);
    if (encLen < 0) return {};

    const int bodyLen = prefixLen + encLen;
    const int hdrAndBody = kHeaderSize + bodyLen;
    writeFrameHeader(p, seqNo, cmd, static_cast<uint32_t>(bodyLen + kCrcTrailerSize));
    writeCrcTrailer(p, hdrAndBody);
    out.resize(hdrAndBody + kCrcTrailerSize);
    return out;
}

QByteArray encodeV34(int seqNo, int cmd, const QByteArray& payload, const QByteArray& sessionKey) {
    int encLen = 0;
    const int plainLen = static_cast<int>(payload.size());
    const bool withHdr = (!payload.isEmpty() && cmd == CMD_CONTROL_NEW);
    const int totalPlain = plainLen + (withHdr ? kVersionHeaderSize : 0);
    const int encCap = payload.isEmpty() ? 0 : TuyaCrypto::aesEcbEncryptedSize(totalPlain);

    QByteArray out(kHeaderSize + encCap + kV34TrailerSize, Qt::Uninitialized);
    char* p = out.data();

    if (!payload.isEmpty()) {
        if (withHdr) {
            char stackPlain[kStackEncLimit + kVersionHeaderSize];
            QByteArray heapPlain;
            char* plainBuf = stackPlain;
            if (totalPlain > static_cast<int>(sizeof(stackPlain))) {
                heapPlain.resize(totalPlain);
                plainBuf = heapPlain.data();
            }
            std::memcpy(plainBuf, kHeader34, kVersionHeaderSize);
            std::memcpy(plainBuf + kVersionHeaderSize, payload.constData(), static_cast<size_t>(plainLen));
            encLen = TuyaCrypto::aesEcbEncryptInto(plainBuf, totalPlain, sessionKey, p + kHeaderSize, encCap);
        } else {
            encLen = TuyaCrypto::aesEcbEncryptInto(payload.constData(), plainLen, sessionKey, p + kHeaderSize, encCap);
        }
        if (encLen < 0) return {};
    }

    const int hdrAndBody = kHeaderSize + encLen;
    writeFrameHeader(p, seqNo, cmd, static_cast<uint32_t>(encLen + kV34TrailerSize));
    if (!TuyaCrypto::hmacSha256Into(p, hdrAndBody, sessionKey,
                                    reinterpret_cast<unsigned char*>(p + hdrAndBody))) {
        return {};
    }
    putU32BE(p + hdrAndBody + kV34HmacSize, SUFFIX);
    out.resize(hdrAndBody + kV34TrailerSize);
    return out;
}

std::optional<DecodedPacket> decode(const QByteArray& frame, const QByteArray& key, TuyaProtocolVersion version) {
    if (frame.size() < kMinFrameSize) return std::nullopt;
    const char* p = frame.constData();
    if (getU32BE(p + 0) != PREFIX) return std::nullopt;
    const int seqNo = static_cast<int>(getU32BE(p + 4));
    const int cmd = static_cast<int>(getU32BE(p + 8));
    const uint32_t length = getU32BE(p + 12);
    const uint32_t minLength = (version == TuyaProtocolVersion::V3_4)
                                   ? static_cast<uint32_t>(kV34TrailerSize)
                                   : static_cast<uint32_t>(kCrcTrailerSize);
    if (length < minLength ||
        length > kMaxFrameLength ||
        static_cast<uint64_t>(length) > static_cast<uint64_t>(frame.size() - kHeaderSize)) {
        return std::nullopt;
    }

    const int suffixOffset = 16 + static_cast<int>(length) - 4;
    if (getU32BE(p + suffixOffset) != SUFFIX) return std::nullopt;

    const int trailerSize = (version == TuyaProtocolVersion::V3_4) ? 32 : 4;
    const int dataEnd = suffixOffset - trailerSize;
    if (dataEnd < 16) return std::nullopt;

    if (version == TuyaProtocolVersion::V3_4) {
        unsigned char actual[32];
        if (!TuyaCrypto::hmacSha256Into(p, dataEnd, key, actual)) return std::nullopt;
        if (!TuyaCrypto::constantTimeEquals(p + dataEnd, actual, 32)) return std::nullopt;
    } else {
        const uint32_t expectedCrc = getU32BE(p + dataEnd);
        const uint32_t actualCrc = TuyaCrypto::crc32(p, dataEnd);
        if (expectedCrc != actualCrc) return std::nullopt;
    }

    int returnCode = 0;
    int payloadStart = 16;
    if (dataEnd - 16 >= 4) {
        returnCode = static_cast<int>(getU32BE(p + 16));
        payloadStart = 20;
    }

    const char* rawPtr = p + payloadStart;
    const int rawLen = dataEnd - payloadStart;
    if (rawLen == 0) {
        return DecodedPacket{seqNo, cmd, returnCode, QByteArray{}, QString{}};
    }

    QByteArray decrypted;
    bool decOk = false;
    if (version == TuyaProtocolVersion::V3_4) {
        decrypted = TuyaCrypto::aesEcbDecrypt(rawPtr, rawLen, key, &decOk);
        if (decOk) {
            if (hasVersionHeader(decrypted.constData(), static_cast<int>(decrypted.size()))) {
                decrypted.remove(0, 15);
            }
        } else {
            decrypted = QByteArray(rawPtr, rawLen);
        }
    } else if (version == TuyaProtocolVersion::V3_3) {
        const char* stripPtr = rawPtr;
        int stripLen = rawLen;
        if (hasVersionHeader(stripPtr, stripLen)) {
            stripPtr += 15;
            stripLen -= 15;
        }
        decrypted = TuyaCrypto::aesEcbDecrypt(stripPtr, stripLen, key, &decOk);
        if (!decOk) decrypted = QByteArray(stripPtr, stripLen);
    } else {
        if (rawLen > 19 && rawPtr[0] == '3' && rawPtr[1] == '.' && rawPtr[2] == '1') {
            const QByteArray rawEnc = QByteArray::fromBase64(QByteArray::fromRawData(rawPtr + 19, rawLen - 19));
            decrypted = TuyaCrypto::aesEcbDecrypt(rawEnc.constData(), static_cast<int>(rawEnc.size()), key, &decOk);
            if (!decOk) decrypted = QByteArray(rawPtr, rawLen);
        } else {
            decrypted = QByteArray(rawPtr, rawLen);
        }
    }

    QString jsonText;
    if (returnCode == 0) {
        const char* d = decrypted.constData();
        qsizetype s = 0;
        qsizetype e = decrypted.size();
        LanNetUtil::trimAsciiBounds(d, s, e);
        if (s < e && d[s] == '{') {
            jsonText = QString::fromUtf8(d + s, e - s);
        }
    }
    return DecodedPacket{seqNo, cmd, returnCode, std::move(decrypted), std::move(jsonText)};
}

std::optional<QByteArray> extractCompleteFrame(QByteArray& buffer) {
    while (buffer.size() >= 16) {
        const char* p = buffer.constData();
        if (getU32BE(p) != PREFIX) {
            qsizetype syncIdx = -1;
            const qsizetype limit = buffer.size() - 4;
            for (qsizetype i = 1; i <= limit; ++i) {
                if (getU32BE(p + i) == PREFIX) {
                    syncIdx = i;
                    break;
                }
            }
            if (syncIdx < 0) {
                buffer.remove(0, buffer.size() - 3);
                return std::nullopt;
            }
            buffer.remove(0, syncIdx);
            continue;
        }
        const uint32_t length = getU32BE(p + 12);
        if (length < static_cast<uint32_t>(kCrcTrailerSize) || length > kMaxFrameLength) {
            buffer.remove(0, 4);
            continue;
        }
        const qsizetype totalLen = 16 + static_cast<qsizetype>(length);
        if (buffer.size() < totalLen) return std::nullopt;
        if (buffer.size() == totalLen) {
            QByteArray frame;
            frame.swap(buffer);
            return frame;
        }
        QByteArray frame(p, totalLen);
        buffer.remove(0, totalLen);
        return frame;
    }
    return std::nullopt;
}

QByteArray buildControlJsonUtf8(const QByteArray& deviceIdUtf8, const QMap<int, QJsonValue>& dps, qint64 timestampSec, bool isV34) {
    QByteArray out;
    out.reserve(96 + deviceIdUtf8.size() * 2 + dps.size() * 16);
    if (isV34) {
        out.append("{\"protocol\":5,\"t\":");
        appendInt(out, timestampSec);
        out.append(",\"data\":{\"dps\":{");
    } else {
        out.append("{\"devId\":");
        appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
        out.append(",\"uid\":");
        appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
        out.append(",\"t\":\"");
        appendInt(out, timestampSec);
        out.append("\",\"dps\":{");
    }
    bool first = true;
    for (auto it = dps.constBegin(); it != dps.constEnd(); ++it) {
        if (!first) out.append(',');
        first = false;
        out.append('"');
        appendInt(out, it.key());
        out.append("\":", 2);
        appendJsonValue(out, it.value());
    }
    if (isV34) out.append("}}}", 3);
    else out.append("}}", 2);
    return out;
}

QByteArray buildControlJson(const QString& deviceId, const QMap<int, QJsonValue>& dps, qint64 timestampSec, bool isV34) {
    return buildControlJsonUtf8(deviceId.toUtf8(), dps, timestampSec, isV34);
}

QByteArray buildQueryJsonUtf8(const QByteArray& deviceIdUtf8, qint64 timestampSec) {
    QByteArray out;
    out.reserve(64 + deviceIdUtf8.size() * 3);
    out.append("{\"gwId\":");
    appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
    out.append(",\"devId\":");
    appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
    out.append(",\"uid\":");
    appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
    out.append(",\"t\":\"");
    appendInt(out, timestampSec);
    out.append("\"}", 2);
    return out;
}

QByteArray buildQueryJson(const QString& deviceId, qint64 timestampSec) {
    return buildQueryJsonUtf8(deviceId.toUtf8(), timestampSec);
}

QByteArray buildV31QueryJsonUtf8(const QByteArray& deviceIdUtf8) {
    QByteArray out;
    out.reserve(32 + deviceIdUtf8.size() * 2);
    out.append("{\"gwId\":");
    appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
    out.append(",\"devId\":");
    appendJsonEscaped(out, deviceIdUtf8.constData(), deviceIdUtf8.size());
    out.append('}');
    return out;
}

bool parsePayloadJson(const QByteArray& jsonUtf8, QString& outDevId, QMap<int, QJsonValue>& outDps) {
    outDevId.clear();
    outDps.clear();
    const char* d = jsonUtf8.constData();
    qsizetype s = 0;
    qsizetype e = jsonUtf8.size();
    LanNetUtil::trimAsciiBounds(d, s, e);
    if (s >= e || d[s] != '{') return false;

    const QJsonDocument doc = QJsonDocument::fromJson(QByteArray::fromRawData(d + s, e - s));
    if (!doc.isObject()) return false;
    const QJsonObject root = doc.object();
    outDevId = root.value(QLatin1StringView("devId")).toString();
    extractDpsFromObject(root, outDps);
    return true;
}

QMap<int, QJsonValue> parseDpsFromJson(const QString& jsonText) {
    QMap<int, QJsonValue> out;
    const QJsonDocument doc = QJsonDocument::fromJson(jsonText.toUtf8());
    if (!doc.isObject()) return out;
    extractDpsFromObject(doc.object(), out);
    return out;
}

QString extractDevIdFromJson(const QString& jsonText) {
    const QJsonDocument doc = QJsonDocument::fromJson(jsonText.toUtf8());
    if (!doc.isObject()) return {};
    return doc.object().value(QLatin1StringView("devId")).toString();
}

} // namespace TuyaPacket
