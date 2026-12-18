#include "model/DeviceModels.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaPacket.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QtEndian>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <limits>

namespace {

int gChecksPassed = 0;

#define CHECK(cond)                                                                              \
    do {                                                                                         \
        if (!(cond)) {                                                                           \
            std::cerr << "FAILED CHECK at " << __FILE__ << ":" << __LINE__ << ": " #cond << "\n"; \
            std::exit(1);                                                                        \
        }                                                                                        \
        ++gChecksPassed;                                                                         \
    } while (0)

QByteArray buildCrcResponse(int seqNo, int cmd, uint32_t returnCode, const QByteArray& body) {
    const int payloadLen = 4 + static_cast<int>(body.size());
    const int hdrAndBody = 16 + payloadLen;
    QByteArray frame(hdrAndBody + 8, '\0');
    auto* p = reinterpret_cast<uchar*>(frame.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(seqNo), p + 4);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(cmd), p + 8);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(payloadLen + 8), p + 12);
    qToBigEndian<uint32_t>(returnCode, p + 16);
    if (!body.isEmpty()) {
        std::memcpy(frame.data() + 20, body.constData(), static_cast<size_t>(body.size()));
    }
    qToBigEndian<uint32_t>(TuyaCrypto::crc32(frame.constData(), hdrAndBody), p + hdrAndBody);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + hdrAndBody + 4);
    return frame;
}

QByteArray buildV34Response(int seqNo, int cmd, uint32_t returnCode, const QByteArray& rawBody, const QByteArray& key) {
    const int payloadLen = 4 + static_cast<int>(rawBody.size());
    const int hdrAndBody = 16 + payloadLen;
    QByteArray frame(hdrAndBody + 36, '\0');
    auto* p = reinterpret_cast<uchar*>(frame.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(seqNo), p + 4);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(cmd), p + 8);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(payloadLen + 36), p + 12);
    qToBigEndian<uint32_t>(returnCode, p + 16);
    if (!rawBody.isEmpty()) {
        std::memcpy(frame.data() + 20, rawBody.constData(), static_cast<size_t>(rawBody.size()));
    }
    const QByteArray mac = TuyaCrypto::hmacSha256(frame.constData(), hdrAndBody, key);
    CHECK(mac.size() == 32);
    std::memcpy(frame.data() + hdrAndBody, mac.constData(), 32);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + hdrAndBody + 32);
    return frame;
}

void testDecodeMalformedAndOverflowLengths() {
    const QByteArray key("1234567890abcdef");
    const TuyaProtocolVersion versions[] = {
        TuyaProtocolVersion::V3_1,
        TuyaProtocolVersion::V3_3,
        TuyaProtocolVersion::V3_4
    };

    // Empty and truncated frames (< 24 bytes)
    for (auto ver : versions) {
        CHECK(!TuyaPacket::decode(QByteArray{}, key, ver).has_value());
        CHECK(!TuyaPacket::decode(QByteArray(23, '\0'), key, ver).has_value());
    }

    // Wrong prefix
    QByteArray badPrefix(32, '\0');
    qToBigEndian<uint32_t>(0x12345678U, reinterpret_cast<uchar*>(badPrefix.data()));
    qToBigEndian<uint32_t>(16U, reinterpret_cast<uchar*>(badPrefix.data() + 12));
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, reinterpret_cast<uchar*>(badPrefix.data() + 28));
    for (auto ver : versions) {
        CHECK(!TuyaPacket::decode(badPrefix, key, ver).has_value());
    }

    // Wrong suffix
    QByteArray badSuffix = TuyaPacket::encodeV33(1, TuyaPacket::CMD_HEART_BEAT, {}, key);
    badSuffix[badSuffix.size() - 1] = static_cast<char>(badSuffix[badSuffix.size() - 1] ^ 0xFF);
    CHECK(!TuyaPacket::decode(badSuffix, key, TuyaProtocolVersion::V3_3).has_value());

    // Malformed / overflow / boundary length fields
    const uint32_t badLengths[] = {
        0U,
        1U,
        4U,
        7U,
        9U, // larger than 24 - 16 = 8
        65537U,
        static_cast<uint32_t>(std::numeric_limits<int>::max()),
        static_cast<uint32_t>(std::numeric_limits<int>::max()) + 1U,
        0xFFFFFFF0U,
        0xFFFFFFFFU
    };
    for (uint32_t badLen : badLengths) {
        QByteArray f(24, '\0');
        auto* p = reinterpret_cast<uchar*>(f.data());
        qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
        qToBigEndian<uint32_t>(badLen, p + 12);
        qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + 20);
        for (auto ver : versions) {
            CHECK(!TuyaPacket::decode(f, key, ver).has_value());
        }
    }

    // V3.4 rejects lengths < 36 even when buffer is large enough and suffix matches
    for (uint32_t shortLen : {8U, 12U, 20U, 35U}) {
        QByteArray f(16 + static_cast<qsizetype>(shortLen), '\0');
        auto* p = reinterpret_cast<uchar*>(f.data());
        qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
        qToBigEndian<uint32_t>(shortLen, p + 12);
        qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + 16 + shortLen - 4);
        CHECK(!TuyaPacket::decode(f, key, TuyaProtocolVersion::V3_4).has_value());
    }

    // Exact minimum V3.4 empty frame (length == 36, 0-byte body, valid HMAC)
    const QByteArray v34Hb = TuyaPacket::encodeV34(5, TuyaPacket::CMD_HEART_BEAT, {}, key);
    CHECK(v34Hb.size() == 52);
    const auto decV34Hb = TuyaPacket::decode(v34Hb, key, TuyaProtocolVersion::V3_4);
    CHECK(decV34Hb.has_value());
    CHECK(decV34Hb->seqNo == 5 && decV34Hb->cmd == TuyaPacket::CMD_HEART_BEAT);
    CHECK(decV34Hb->returnCode == 0 && decV34Hb->rawPayload.isEmpty() && decV34Hb->jsonText.isEmpty());

    // Exact minimum CRC frame (length == 8, 0-byte body)
    const QByteArray v33Hb = TuyaPacket::encodeV33(6, TuyaPacket::CMD_HEART_BEAT, {}, key);
    CHECK(v33Hb.size() == 24);
    const auto decV33Hb = TuyaPacket::decode(v33Hb, key, TuyaProtocolVersion::V3_3);
    CHECK(decV33Hb.has_value() && decV33Hb->seqNo == 6 && decV33Hb->rawPayload.isEmpty());

    // Frame with 1..3 bytes between header and CRC trailer (smaller than 4-byte returnCode)
    QByteArray tinyBodyFrame(16 + 2 + 8, '\0');
    auto* tp = reinterpret_cast<uchar*>(tinyBodyFrame.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, tp + 0);
    qToBigEndian<uint32_t>(42U, tp + 4);
    qToBigEndian<uint32_t>(TuyaPacket::CMD_STATUS, tp + 8);
    qToBigEndian<uint32_t>(10U, tp + 12);
    tinyBodyFrame[16] = 'O';
    tinyBodyFrame[17] = 'K';
    qToBigEndian<uint32_t>(TuyaCrypto::crc32(tinyBodyFrame.constData(), 18), tp + 18);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, tp + 22);
    const auto decTiny = TuyaPacket::decode(tinyBodyFrame, key, TuyaProtocolVersion::V3_1);
    CHECK(decTiny.has_value() && decTiny->returnCode == 0 && decTiny->rawPayload == "OK" && decTiny->jsonText.isEmpty());

    // Frame exceeding kMaxFrameLength (65536) is rejected cleanly by decode()
    QByteArray oversized(16 + 65540, '\0');
    auto* op = reinterpret_cast<uchar*>(oversized.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, op + 0);
    qToBigEndian<uint32_t>(65540U, op + 12);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, op + 16 + 65536);
    CHECK(!TuyaPacket::decode(oversized, key, TuyaProtocolVersion::V3_3).has_value());
}

void testDecodeProtocolVariantsAndFallbacks() {
    const QByteArray key("1234567890abcdef");
    const QByteArray wrongKey("fedcba0987654321");

    // Non-zero returnCode suppresses jsonText even when payload is valid JSON
    const QByteArray rawJson(R"({"devId":"d1","dps":{"1":true}})");
    const QByteArray errResp = buildCrcResponse(10, TuyaPacket::CMD_STATUS, 1, rawJson);
    const auto decErr = TuyaPacket::decode(errResp, key, TuyaProtocolVersion::V3_1);
    CHECK(decErr.has_value() && decErr->returnCode == 1);
    CHECK(decErr->rawPayload == rawJson && decErr->jsonText.isEmpty());

    // V3.1 plaintext payload (no "3.1" prefix) passes straight through
    const QByteArray plainResp31 = buildCrcResponse(11, TuyaPacket::CMD_DP_QUERY, 0, rawJson);
    const auto decPlain31 = TuyaPacket::decode(plainResp31, key, TuyaProtocolVersion::V3_1);
    CHECK(decPlain31.has_value() && decPlain31->jsonText == QString::fromUtf8(rawJson));

    // V3.1 "3.1" prefix with exact 19 bytes (no base64 data) falls back to raw payload
    const QByteArray shortTag31("3.10123456789abcdef");
    CHECK(shortTag31.size() == 19);
    const QByteArray respShort31 = buildCrcResponse(12, TuyaPacket::CMD_STATUS, 0, shortTag31);
    const auto decShort31 = TuyaPacket::decode(respShort31, key, TuyaProtocolVersion::V3_1);
    CHECK(decShort31.has_value() && decShort31->rawPayload == shortTag31 && decShort31->jsonText.isEmpty());

    // V3.1 with wrong key falls back to raw payload (invalid padding)
    const QByteArray ctrl31 = TuyaPacket::encodeV31(13, TuyaPacket::CMD_CONTROL, rawJson, key);
    const QByteArray resp31 = buildCrcResponse(13, TuyaPacket::CMD_STATUS, 0, ctrl31.mid(16, ctrl31.size() - 24));
    const auto decWrong31 = TuyaPacket::decode(resp31, wrongKey, TuyaProtocolVersion::V3_1);
    CHECK(decWrong31.has_value() && decWrong31->jsonText.isEmpty() && decWrong31->rawPayload.startsWith("3.1"));

    // V3.1 non-control payload is NOT encrypted
    const QByteArray q31 = TuyaPacket::encodeV31(14, TuyaPacket::CMD_DP_QUERY, rawJson, key);
    CHECK(q31.mid(16, rawJson.size()) == rawJson);

    // V3.3 non-control payload has NO "3.3" 15-byte header
    const QByteArray q33 = TuyaPacket::encodeV33(15, TuyaPacket::CMD_DP_QUERY, rawJson, key);
    CHECK(q33.mid(16, 3) != "3.3");
    const QByteArray respQ33 = buildCrcResponse(15, TuyaPacket::CMD_DP_QUERY, 0, q33.mid(16, q33.size() - 24));
    const auto decQ33 = TuyaPacket::decode(respQ33, key, TuyaProtocolVersion::V3_3);
    CHECK(decQ33.has_value() && decQ33->jsonText == QString::fromUtf8(rawJson));

    // V3.3 exact 15-byte "3.3" header with 0 bytes after it -> empty rawPayload, no crash
    QByteArray hdrOnly33("3.3", 3);
    hdrOnly33.append(12, '\0');
    const QByteArray respHdrOnly33 = buildCrcResponse(16, TuyaPacket::CMD_STATUS, 0, hdrOnly33);
    const auto decHdrOnly33 = TuyaPacket::decode(respHdrOnly33, key, TuyaProtocolVersion::V3_3);
    CHECK(decHdrOnly33.has_value() && decHdrOnly33->rawPayload.isEmpty() && decHdrOnly33->jsonText.isEmpty());

    // V3.4 large CMD_CONTROL_NEW payload (> 1024B heap fallback) round-trip
    const QByteArray bigJson34 = "{\"protocol\":5,\"t\":1700000000,\"data\":{\"dps\":{\"1\":\"" +
                                 QByteArray(1400, 'z') + "\"}}}";
    const QByteArray bigFrame34 = TuyaPacket::encodeV34(17, TuyaPacket::CMD_CONTROL_NEW, bigJson34, key);
    CHECK(bigFrame34.size() > 1400);
    // Extract encrypted payload (offset 16 .. size - 36) and wrap as a response with returnCode=0
    const QByteArray encBig34 = bigFrame34.mid(16, bigFrame34.size() - 52);
    const QByteArray respBig34 = buildV34Response(17, TuyaPacket::CMD_STATUS, 0, encBig34, key);
    const auto decBig34 = TuyaPacket::decode(respBig34, key, TuyaProtocolVersion::V3_4);
    CHECK(decBig34.has_value() && decBig34->rawPayload == bigJson34 && decBig34->jsonText == QString::fromUtf8(bigJson34));

    // V3.4 valid HMAC but non-ECB-aligned raw body falls back cleanly to rawPayload
    const QByteArray unalignedResp34 = buildV34Response(18, TuyaPacket::CMD_STATUS, 0, QByteArray("short"), key);
    const auto decUnaligned34 = TuyaPacket::decode(unalignedResp34, key, TuyaProtocolVersion::V3_4);
    CHECK(decUnaligned34.has_value() && decUnaligned34->rawPayload == "short" && decUnaligned34->jsonText.isEmpty());
}

void testExtractCompleteFrameEdgeCases() {
    const QByteArray key("1234567890abcdef");
    const QByteArray f1 = TuyaPacket::encodeV33(1, TuyaPacket::CMD_HEART_BEAT, {}, key);
    const QByteArray f2 = TuyaPacket::encodeV34(2, TuyaPacket::CMD_HEART_BEAT, {}, key);

    // Buffer shorter than 16 bytes returns nullopt and does not lose bytes
    QByteArray shortBuf = f1.left(15);
    CHECK(!TuyaPacket::extractCompleteFrame(shortBuf).has_value());
    CHECK(shortBuf.size() == 15);

    // Garbage without prefix preserves last 3 bytes (in case prefix is split across TCP reads)
    QByteArray splitBuf(20, 'A');
    splitBuf.append('\x00');
    splitBuf.append('\x00');
    splitBuf.append('\x55');
    CHECK(!TuyaPacket::extractCompleteFrame(splitBuf).has_value());
    CHECK(splitBuf == QByteArray("\x00\x00\x55", 3));

    // Appending the remaining byte of PREFIX + rest of frame resyncs seamlessly
    splitBuf.append(f1.mid(3));
    const auto resynced = TuyaPacket::extractCompleteFrame(splitBuf);
    CHECK(resynced.has_value() && *resynced == f1 && splitBuf.isEmpty());

    // Stream with bogus PREFIX + invalid lengths (0, 7, 65537, INT_MAX, UINT32_MAX) skips & resyncs to f2
    QByteArray stream;
    for (uint32_t badLen : {0U, 7U, 65537U, static_cast<uint32_t>(std::numeric_limits<int>::max()), 0xFFFFFFFFU}) {
        QByteArray hdr(16, '\0');
        qToBigEndian<uint32_t>(TuyaPacket::PREFIX, reinterpret_cast<uchar*>(hdr.data()));
        qToBigEndian<uint32_t>(badLen, reinterpret_cast<uchar*>(hdr.data() + 12));
        stream.append(hdr);
    }
    stream.append(f2);
    const auto extracted = TuyaPacket::extractCompleteFrame(stream);
    CHECK(extracted.has_value() && *extracted == f2 && stream.isEmpty());

    // Partial valid frame returns nullopt until complete
    QByteArray partial = f2.left(30);
    CHECK(!TuyaPacket::extractCompleteFrame(partial).has_value());
    CHECK(partial.size() == 30);
    partial.append(f2.mid(30));
    const auto complete = TuyaPacket::extractCompleteFrame(partial);
    CHECK(complete.has_value() && *complete == f2 && partial.isEmpty());
}

void testJsonBuildersAndParsersEdgeCases() {
    // Escaping all JSON control characters & value types
    const QString specialStr = QStringLiteral("q\"b\\bs\b ff\f nl\n cr\r tb\t ctrl") +
                               QChar(0x01) + QChar(0x1f);
    QMap<int, QJsonValue> dps{
        {1, false},
        {2, -42},
        {3, 0},
        {4, specialStr},
        {5, QJsonArray{1, QStringLiteral("two")}},
        {6, QJsonObject{{QStringLiteral("nested"), true}}},
        {7, QJsonValue(std::numeric_limits<double>::quiet_NaN())},
        {8, QJsonValue(std::numeric_limits<double>::infinity())},
        {9, QJsonValue::Undefined}
    };

    // V3.4 control payload structure
    const QByteArray v34Json = TuyaPacket::buildControlJson(QStringLiteral("dev34"), dps, 1700000999, true);
    const QJsonDocument v34Doc = QJsonDocument::fromJson(v34Json);
    CHECK(v34Doc.isObject());
    CHECK(v34Doc.object().value("protocol").toInt() == 5);
    CHECK(v34Doc.object().value("t").toInteger() == 1700000999);

    QString parsedDevId;
    QMap<int, QJsonValue> parsedDps;
    CHECK(TuyaPacket::parsePayloadJson(v34Json, parsedDevId, parsedDps));
    CHECK(parsedDevId.isEmpty()); // v3.4 control omits devId
    CHECK(parsedDps.value(1).isBool() && parsedDps.value(1).toBool() == false);
    CHECK(parsedDps.value(2).toInt() == -42);
    CHECK(parsedDps.value(3).toInt() == 0);
    CHECK(parsedDps.value(4).toString() == specialStr);
    CHECK(parsedDps.value(5).isArray() && parsedDps.value(5).toArray().size() == 2);
    CHECK(parsedDps.value(6).isObject() && parsedDps.value(6).toObject().value("nested").toBool());
    CHECK(parsedDps.value(7).isNull());
    CHECK(parsedDps.value(8).isNull());
    CHECK(parsedDps.value(9).isNull());

    // V3.1 query builder escapes deviceId
    const QByteArray v31Query = TuyaPacket::buildV31QueryJsonUtf8(QByteArray("id\"\\1"));
    const QJsonDocument v31Doc = QJsonDocument::fromJson(v31Query);
    CHECK(v31Doc.isObject());
    CHECK(v31Doc.object().value("gwId").toString() == QStringLiteral("id\"\\1"));
    CHECK(v31Doc.object().value("devId").toString() == QStringLiteral("id\"\\1"));

    // parsePayloadJson with surrounding control/whitespace and non-numeric DP key
    const QByteArray noisy(" \r\n\t{\"devId\":\"d9\",\"dps\":{\"1\":true,\"bad\":\"skip\",\"20\":2315}} \0\n", 62);
    CHECK(TuyaPacket::parsePayloadJson(noisy, parsedDevId, parsedDps));
    CHECK(parsedDevId == QStringLiteral("d9"));
    CHECK(parsedDps.size() == 2);
    CHECK(parsedDps.value(1).toBool() == true);
    CHECK(parsedDps.value(20).toInt() == 2315);

    // Invalid inputs return false / empty cleanly
    CHECK(!TuyaPacket::parsePayloadJson(QByteArray{}, parsedDevId, parsedDps));
    CHECK(!TuyaPacket::parsePayloadJson(QByteArray("   "), parsedDevId, parsedDps));
    CHECK(!TuyaPacket::parsePayloadJson(QByteArray("[1,2,3]"), parsedDevId, parsedDps));
    CHECK(!TuyaPacket::parsePayloadJson(QByteArray("{broken"), parsedDevId, parsedDps));
    CHECK(TuyaPacket::parseDpsFromJson(QStringLiteral("not-json")).isEmpty());
    CHECK(TuyaPacket::parseDpsFromJson(QStringLiteral("[1,2]")).isEmpty());
    CHECK(TuyaPacket::extractDevIdFromJson(QStringLiteral("not-json")).isEmpty());
    CHECK(TuyaPacket::extractDevIdFromJson(QStringLiteral("[]")).isEmpty());
}

void testCryptoBoundaryGuards() {
    const QByteArray key("1234567890abcdef");
    const QByteArray iv12("0123456789ab");

    // Size helper overflow and boundary checks
    CHECK(TuyaCrypto::aesEcbEncryptedSize(-1) == 0);
    CHECK(TuyaCrypto::aesEcbEncryptedSize(0) == 16);
    CHECK(TuyaCrypto::aesEcbEncryptedSize(15) == 16);
    CHECK(TuyaCrypto::aesEcbEncryptedSize(16) == 32);
    CHECK(TuyaCrypto::aesEcbEncryptedSize(std::numeric_limits<int>::max()) == 0);
    CHECK(TuyaCrypto::aesEcbEncryptedSize(std::numeric_limits<int>::max() - 15) == 0);

    CHECK(TuyaCrypto::base64EncodedSize(-1) == 0);
    CHECK(TuyaCrypto::base64EncodedSize(0) == 0);
    CHECK(TuyaCrypto::base64EncodedSize(1) == 4);
    CHECK(TuyaCrypto::base64EncodedSize(3) == 4);
    CHECK(TuyaCrypto::base64EncodedSize(4) == 8);
    CHECK(TuyaCrypto::base64EncodedSize(std::numeric_limits<int>::max()) == 0);

    // aesEcbEncryptInto error paths
    char buf[32]{};
    CHECK(TuyaCrypto::aesEcbEncryptInto("abc", -1, key, buf, 32) == -1);
    CHECK(TuyaCrypto::aesEcbEncryptInto("abc", 3, key, nullptr, 32) == -1);
    CHECK(TuyaCrypto::aesEcbEncryptInto("abc", 3, key, buf, 8) == -1);
    CHECK(TuyaCrypto::aesEcbEncryptInto(nullptr, 3, key, buf, 32) == -1);
    CHECK(TuyaCrypto::aesEcbEncryptInto(nullptr, 0, key, buf, 16) == 16);

    // aesEcbDecrypt error paths
    bool ok = true;
    CHECK(TuyaCrypto::aesEcbDecrypt(nullptr, 16, key, &ok).isEmpty() && !ok);
    CHECK(TuyaCrypto::aesEcbDecrypt("0123456789abcdef", 0, key, &ok).isEmpty() && !ok);
    CHECK(TuyaCrypto::aesEcbDecrypt("0123456789abcdef", 15, key, &ok).isEmpty() && !ok);
    CHECK(TuyaCrypto::aesEcbDecrypt("0123456789abcdef", -16, key, &ok).isEmpty() && !ok);

    // AES-GCM edge cases: empty plaintext, empty IV, truncated ciphertext, AAD mismatch
    const QByteArray emptyGcm = TuyaCrypto::aesGcmEncrypt(QByteArray{}, key, iv12, QByteArray("aad"));
    CHECK(emptyGcm.size() == 16);
    CHECK(TuyaCrypto::aesGcmDecrypt(emptyGcm, key, iv12, QByteArray("aad"), &ok).isEmpty() && ok);
    CHECK(TuyaCrypto::aesGcmDecrypt(emptyGcm, key, iv12, QByteArray("wrong-aad"), &ok).isEmpty() && !ok);
    CHECK(TuyaCrypto::aesGcmEncrypt(QByteArray("hi"), key, QByteArray{}).isEmpty());
    CHECK(TuyaCrypto::aesGcmDecrypt(QByteArray(15, '\0'), key, iv12, {}, &ok).isEmpty() && !ok);
    CHECK(TuyaCrypto::aesGcmDecrypt(emptyGcm, key, QByteArray{}, {}, &ok).isEmpty() && !ok);

    // Misc crypto helpers
    CHECK(TuyaCrypto::constantTimeEquals("a", "b", 0));
    CHECK(!TuyaCrypto::constantTimeEquals("a", "a", -1));
    CHECK(TuyaCrypto::crc32("", 0) == 0U);
    CHECK(TuyaCrypto::crc32("abc", -5) == 0U);
    CHECK(TuyaCrypto::hmacSha256(QByteArray{}, QByteArray{}).size() == 32);
    CHECK(TuyaCrypto::base64EncodeInto("abc", 0, buf) == 0);
    CHECK(TuyaCrypto::base64EncodeInto("abc", -1, buf) == 0);
}

} // namespace

int main() {
    testDecodeMalformedAndOverflowLengths();
    testDecodeProtocolVariantsAndFallbacks();
    testExtractCompleteFrameEdgeCases();
    testJsonBuildersAndParsersEdgeCases();
    testCryptoBoundaryGuards();
    std::cout << "VoltLitePacketEdgeCases passed (" << gChecksPassed << " checks)" << std::endl;
    return 0;
}
