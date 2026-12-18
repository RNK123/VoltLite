#include "model/DeviceModels.h"
#include "protocol/PhoneSyncClient.h"
#include "protocol/SmartLifeImporter.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaLanDiscovery.h"
#include "protocol/TuyaPacket.h"
#include "util/LanNetUtil.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QJsonArray>
#include <QJsonObject>
#include <QTcpServer>
#include <QTcpSocket>
#include <QtEndian>
#include <cstdlib>
#include <cstring>
#include <functional>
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

bool waitUntil(const std::function<bool()>& pred, int timeoutMs = 1500) {
    QElapsedTimer t;
    t.start();
    while (!pred() && t.elapsed() < timeoutMs) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
    }
    return pred();
}

QByteArray buildUdp55AAFrame(const QByteArray& payload, bool withReturnCode) {
    const int rcBytes = withReturnCode ? 4 : 0;
    const int hdrAndBody = 16 + rcBytes + static_cast<int>(payload.size());
    QByteArray frame(hdrAndBody + 8, '\0');
    auto* p = reinterpret_cast<uchar*>(frame.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
    qToBigEndian<uint32_t>(0U, p + 4);
    qToBigEndian<uint32_t>(TuyaPacket::CMD_UDP_NEW, p + 8);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(rcBytes + payload.size() + 8), p + 12);
    if (!payload.isEmpty()) {
        std::memcpy(frame.data() + 16 + rcBytes, payload.constData(), static_cast<size_t>(payload.size()));
    }
    qToBigEndian<uint32_t>(TuyaCrypto::crc32(frame.constData(), hdrAndBody), p + hdrAndBody);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + hdrAndBody + 4);
    return frame;
}

QByteArray buildUdpV35Frame(const QByteArray& plainPayload) {
    // Layout: [0..3]=0x00006699, [4..17]=AAD(14B), [18..29]=IV(12B), [30..N-5]=cipher+tag(16B), [N-4..N-1]=0x00009966
    const QByteArray aad(14, '\x01');
    const QByteArray iv("0123456789ab");
    const QByteArray ctAndTag = TuyaCrypto::aesGcmEncrypt(plainPayload, TuyaCrypto::udpBroadcastKey(), iv, aad);
    QByteArray frame(30 + ctAndTag.size() + 4, '\0');
    auto* p = reinterpret_cast<uchar*>(frame.data());
    qToBigEndian<uint32_t>(0x00006699U, p + 0);
    std::memcpy(frame.data() + 4, aad.constData(), 14);
    std::memcpy(frame.data() + 18, iv.constData(), 12);
    std::memcpy(frame.data() + 30, ctAndTag.constData(), static_cast<size_t>(ctAndTag.size()));
    qToBigEndian<uint32_t>(0x00009966U, p + 30 + ctAndTag.size());
    return frame;
}

void testLanDiscoveryUdpParsing() {
    // Plaintext 6666 frame (with 4-byte returnCode) + fallback IP + default version "3.3"
    const QByteArray plainJson(R"({"gwId":"gwPlain1","productKey":"pkPlain"})");
    const QByteArray plainFrameWithRc = buildUdp55AAFrame(plainJson, true);
    const auto d1 = TuyaLanDiscovery::parseUdpFrame(plainFrameWithRc, false, "192.168.1.50");
    CHECK(d1.has_value());
    CHECK(d1->ip == "192.168.1.50");
    CHECK(d1->gwId == "gwPlain1");
    CHECK(d1->productKey == "pkPlain");
    CHECK(d1->version == "3.3");

    // Plaintext 6666 frame starting directly at offset 16 (no returnCode)
    const QByteArray plainFrameNoRc = buildUdp55AAFrame(
        R"({"ip":"192.168.1.51","gwId":"gwPlain2","version":"3.1"})", false);
    const auto d2 = TuyaLanDiscovery::parseUdpFrame(plainFrameNoRc, false, "192.168.1.99");
    CHECK(d2.has_value() && d2->ip == "192.168.1.51" && d2->gwId == "gwPlain2" && d2->version == "3.1");

    // Encrypted 6667 frame WITHOUT returnCode (16-byte aligned at offset 16, unaligned at offset 20)
    const QByteArray encJson(R"({"ip":"10.0.0.42","gwId":"gwEncNoRc","version":"3.4"})");
    const QByteArray encBlob = TuyaCrypto::aesEcbEncrypt(encJson, TuyaCrypto::udpBroadcastKey());
    const QByteArray encFrameNoRc = buildUdp55AAFrame(encBlob, false);
    const auto d3 = TuyaLanDiscovery::parseUdpFrame(encFrameNoRc, true, "10.0.0.99");
    CHECK(d3.has_value() && d3->ip == "10.0.0.42" && d3->gwId == "gwEncNoRc" && d3->version == "3.4");

    // V3.5 AES-GCM frame with 4-byte \0\0\0\0 leading prefix
    QByteArray v35Body(4, '\0');
    v35Body.append(R"({"gwId":"gw35a","productKey":"pk35"})");
    const QByteArray v35Frame1 = buildUdpV35Frame(v35Body);
    const auto d4 = TuyaLanDiscovery::parseUdpFrame(v35Frame1, true, "192.168.10.20");
    CHECK(d4.has_value() && d4->ip == "192.168.10.20" && d4->gwId == "gw35a" && d4->version == "3.5");

    // V3.5 AES-GCM frame without leading zero prefix
    const QByteArray v35Frame2 = buildUdpV35Frame(R"({"ip":"192.168.10.21","gwId":"gw35b","version":"3.5"})");
    const auto d5 = TuyaLanDiscovery::parseUdpFrame(v35Frame2, false, "192.168.10.99");
    CHECK(d5.has_value() && d5->ip == "192.168.10.21" && d5->gwId == "gw35b");

    // V3.5 tampered GCM tag rejected
    QByteArray tamperedV35 = v35Frame1;
    tamperedV35[tamperedV35.size() - 6] = static_cast<char>(tamperedV35[tamperedV35.size() - 6] ^ 0xFF);
    CHECK(!TuyaLanDiscovery::parseUdpFrame(tamperedV35, true, "192.168.10.20").has_value());

    // V3.5 truncated frames (< 40 bytes and 40..49 bytes) rejected cleanly
    for (int sz : {24, 39, 40, 49}) {
        QByteArray trunc(sz, '\0');
        qToBigEndian<uint32_t>(0x00006699U, reinterpret_cast<uchar*>(trunc.data()));
        CHECK(!TuyaLanDiscovery::parseUdpFrame(trunc, true, "192.168.1.1").has_value());
    }

    // Missing gwId or empty ip+fallback rejected
    const QByteArray noGwId = buildUdp55AAFrame(R"({"ip":"192.168.1.10"})", true);
    CHECK(!TuyaLanDiscovery::parseUdpFrame(noGwId, false, "192.168.1.10").has_value());
    const QByteArray noIp = buildUdp55AAFrame(R"({"gwId":"gwOnly"})", true);
    CHECK(!TuyaLanDiscovery::parseUdpFrame(noIp, false, "").has_value());

    // Malformed / overflow lengths in 55AA UDP frame
    CHECK(!TuyaLanDiscovery::parseUdpFrame(QByteArray(23, '\0'), false, "192.168.1.1").has_value());
    for (uint32_t badLen : {0U, 7U, 8U, 65537U, static_cast<uint32_t>(std::numeric_limits<int>::max()), 0xFFFFFFFFU}) {
        QByteArray bad(32, '\0');
        auto* p = reinterpret_cast<uchar*>(bad.data());
        qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
        qToBigEndian<uint32_t>(badLen, p + 12);
        CHECK(!TuyaLanDiscovery::parseUdpFrame(bad, false, "192.168.1.1").has_value());
        CHECK(!TuyaLanDiscovery::parseUdpFrame(bad, true, "192.168.1.1").has_value());
    }
}

void testSmartLifeImporterHelpers() {
    // generateSecret matches exact HMAC-SHA256(hashKey, rid).hex().left(16)
    const QString rid = QStringLiteral("req-42");
    const QString hashKey = QStringLiteral("abcdef0123456789");
    const QString expectedSecret =
        QString::fromLatin1(TuyaCrypto::hmacSha256(hashKey.toUtf8(), rid.toUtf8()).toHex()).left(16);
    CHECK(SmartLifeImporter::generateSecret(rid, hashKey) == expectedSecret);
    CHECK(expectedSecret.size() == 16);

    // aesGcmEncryptParam / aesGcmDecryptResult edge cases
    bool ok = false;
    const QString unicodeJson = QStringLiteral("{\"name\":\"Volet Séjour — Étage 2\"}");
    const QString enc1 = SmartLifeImporter::aesGcmEncryptParam(unicodeJson, expectedSecret);
    const QString enc2 = SmartLifeImporter::aesGcmEncryptParam(unicodeJson, expectedSecret);
    CHECK(enc1 != enc2); // random 12-byte nonce each call
    CHECK(SmartLifeImporter::aesGcmDecryptResult(enc1, expectedSecret, &ok) == unicodeJson && ok);

    // Empty string round-trip
    const QString encEmpty = SmartLifeImporter::aesGcmEncryptParam(QString{}, expectedSecret);
    CHECK(SmartLifeImporter::aesGcmDecryptResult(encEmpty, expectedSecret, &ok).isEmpty() && ok);

    // Wrong secret, truncated base64, corrupted ciphertext
    CHECK(SmartLifeImporter::aesGcmDecryptResult(enc1, QStringLiteral("0000000000000000"), &ok).isEmpty() && !ok);
    CHECK(SmartLifeImporter::aesGcmDecryptResult(QStringLiteral("short"), expectedSecret, &ok).isEmpty() && !ok);
    CHECK(SmartLifeImporter::aesGcmDecryptResult(QString{}, expectedSecret, &ok).isEmpty() && !ok);
    QByteArray tamperedRaw = QByteArray::fromBase64(enc1.toLatin1());
    tamperedRaw[tamperedRaw.size() - 1] = static_cast<char>(tamperedRaw[tamperedRaw.size() - 1] ^ 0x01);
    const QString tampered = QString::fromLatin1(tamperedRaw.toBase64());
    CHECK(SmartLifeImporter::aesGcmDecryptResult(tampered, expectedSecret, &ok).isEmpty() && !ok);

    // restfulSign canonical order, omits empty headers, ignores unknown headers
    const QMap<QString, QString> headers{
        {"X-token", "tok1"},
        {"X-appKey", "app1"},
        {"X-sid", ""}, // empty -> omitted
        {"X-time", "1700000000000"},
        {"X-requestId", "rid1"},
        {"X-extra", "ignored"}
    };
    const QString sign = SmartLifeImporter::restfulSign("hk123", "qEnc", "bEnc", headers);
    const QByteArray expectedSignStr("X-appKey=app1||X-requestId=rid1||X-time=1700000000000||X-token=tok1qEncbEnc");
    const QString expectedSign =
        QString::fromLatin1(TuyaCrypto::hmacSha256(expectedSignStr, QByteArray("hk123")).toHex());
    CHECK(sign == expectedSign);

    // parseChannelsFromStatus: empty -> default channel 1
    const auto defCh = SmartLifeImporter::parseChannelsFromStatus(QJsonArray{});
    CHECK(defCh.size() == 1 && defCh[0].dpId == 1 && defCh[0].commandCode == "switch_1");

    // parseChannelsFromStatus: dedup, sorting, non-numeric & non-positive rejection
    QJsonArray mixedStatus{
        QJsonObject{{"code", "cur_power"}, {"value", 120}},
        QJsonObject{{"code", "switch_4"}, {"value", false}},
        QJsonObject{{"code", "switch_led"}, {"value", true}},
        QJsonObject{{"code", "switch_1"}, {"value", true}},   // dup DP 1
        QJsonObject{{"code", "switch_2"}, {"value", false}},
        QJsonObject{{"code", "switch_2"}, {"value", true}},   // dup DP 2
        QJsonObject{{"code", "switch_0"}, {"value", false}},  // invalid DP <= 0
        QJsonObject{{"code", "switch_-3"}, {"value", false}}, // invalid DP <= 0
        QJsonObject{{"code", "switch_usb"}, {"value", true}}, // non-numeric
        QJsonObject{{"code", "switch_3"}, {"value", false}}
    };
    const auto parsed = SmartLifeImporter::parseChannelsFromStatus(mixedStatus);
    CHECK(parsed.size() == 4);
    CHECK(parsed[0].dpId == 1 && parsed[0].commandCode == "switch_led");
    CHECK(parsed[1].dpId == 2 && parsed[1].commandCode == "switch_2");
    CHECK(parsed[2].dpId == 3 && parsed[2].commandCode == "switch_3");
    CHECK(parsed[3].dpId == 4 && parsed[3].commandCode == "switch_4");

    // mapCategoryToDeviceType exhaustive coverage
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("CL", {}) == DeviceType::RollerShutter);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("clkg", {1, 2, 3}) == DeviceType::RollerShutter);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("mc", {}) == DeviceType::RollerShutter);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("PC", {1}) == DeviceType::PowerStrip);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("kg", {1, 2}) == DeviceType::WallSwitch);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("kg", {1, 2, 3}) == DeviceType::PowerStrip);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("tdq", {1}) == DeviceType::WallSwitch);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("tdq", {1, 2, 3}) == DeviceType::PowerStrip);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("cz", {1, 2}) == DeviceType::SmartPlug);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("cz", {1, 2, 3}) == DeviceType::PowerStrip);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("unknown", {1}) == DeviceType::SmartPlug);
}

void testPhoneSyncPayloadAndLoopbackHttp() {
    QList<DeviceConfig> devs;

    // Top-level JSON array accepted, invalid entries filtered out
    const QByteArray arrJson = R"([
        "not-an-object",
        {"id":"missing-key"},
        {"localKey":"only-key-no-id"},
        {"id":"dev1","deviceId":"dev1","name":"Prise 1","localKey":"1234567890abcdef","protocolVersion":"3.4"}
    ])";
    CHECK(PhoneSyncClient::parseSyncPayload(arrJson, devs));
    CHECK(devs.size() == 1 && devs[0].id == "dev1" && devs[0].protocolVersion == TuyaProtocolVersion::V3_4);

    // Invalid / empty payloads clear outDevices and return false
    CHECK(!PhoneSyncClient::parseSyncPayload(QByteArray("{broken"), devs) && devs.isEmpty());
    CHECK(!PhoneSyncClient::parseSyncPayload(QByteArray(R"({"other":[]})"), devs) && devs.isEmpty());
    CHECK(!PhoneSyncClient::parseSyncPayload(QByteArray(R"({"devices":[]})"), devs) && devs.isEmpty());
    CHECK(!PhoneSyncClient::parseSyncPayload(QByteArray(R"({"devices":[{"id":"noKey"}]})"), devs) && devs.isEmpty());

    // Empty hostPort fails immediately without touching network
    QObject ctx;
    bool emptyDone = false;
    bool emptyOk = true;
    PhoneSyncClient::fetchDevicesFromPhone(&ctx, "   ", [&](bool ok, const QList<DeviceConfig>&, const QString& err) {
        emptyDone = true;
        emptyOk = ok;
        CHECK(!err.isEmpty());
    });
    CHECK(emptyDone && !emptyOk);

    // Loopback QTcpServer testing HTTP/1.1 Content-Length, HTTP/1.0 close-delimited, 404, and invalid body
    QTcpServer server;
    CHECK(server.listen(QHostAddress::LocalHost, 0));

    enum class Mode { Http11WithLength, Http10CloseDelimited, Http404, InvalidJson };
    Mode mode = Mode::Http11WithLength;
    const QByteArray validBody =
        R"({"devices":[{"id":"sync1","deviceId":"sync1","name":"Salon","localKey":"1234567890abcdef","protocolVersion":"3.3"}]})";

    QObject::connect(&server, &QTcpServer::newConnection, &server, [&]() {
        while (QTcpSocket* sock = server.nextPendingConnection()) {
            QObject::connect(sock, &QTcpSocket::readyRead, sock, [sock, &mode, validBody]() {
                (void)sock->readAll();
                if (mode == Mode::Http11WithLength) {
                    const QByteArray resp =
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
                        QByteArray::number(validBody.size()) + "\r\n\r\n" + validBody;
                    sock->write(resp);
                    sock->flush();
                } else if (mode == Mode::Http10CloseDelimited) {
                    sock->write("HTTP/1.0 200 OK\r\n\r\n" + validBody);
                    sock->flush();
                    sock->disconnectFromHost();
                } else if (mode == Mode::Http404) {
                    sock->write("HTTP/1.1 404 Not Found\r\nContent-Length: 4\r\n\r\nnope");
                    sock->flush();
                } else {
                    sock->write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}");
                    sock->flush();
                }
            });
            QObject::connect(sock, &QTcpSocket::disconnected, sock, &QTcpSocket::deleteLater);
        }
    });

    const QString hostPort = QStringLiteral("127.0.0.1:%1").arg(server.serverPort());

    auto runFetch = [&](Mode m, bool expectOk) {
        mode = m;
        bool done = false;
        bool gotOk = false;
        QList<DeviceConfig> gotDevs;
        PhoneSyncClient::fetchDevicesFromPhone(
            &ctx, hostPort, [&](bool ok, const QList<DeviceConfig>& d, const QString&) {
                done = true;
                gotOk = ok;
                gotDevs = d;
            });
        CHECK(waitUntil([&]() { return done; }));
        CHECK(gotOk == expectOk);
        if (expectOk) CHECK(gotDevs.size() == 1 && gotDevs[0].id == "sync1");
    };

    runFetch(Mode::Http11WithLength, true);
    runFetch(Mode::Http10CloseDelimited, true);
    runFetch(Mode::Http404, false);
    runFetch(Mode::InvalidJson, false);
}

void testLanNetUtilBoundaries() {
    // RFC1918 exact boundaries & rejections
    CHECK(LanNetUtil::isPrivateLanIp("10.0.0.0"));
    CHECK(LanNetUtil::isPrivateLanIp("10.255.255.255"));
    CHECK(!LanNetUtil::isPrivateLanIp("11.0.0.1"));
    CHECK(!LanNetUtil::isPrivateLanIp("9.255.255.255"));

    CHECK(LanNetUtil::isPrivateLanIp("172.16.0.0"));
    CHECK(LanNetUtil::isPrivateLanIp("172.31.255.255"));
    CHECK(!LanNetUtil::isPrivateLanIp("172.15.255.255"));
    CHECK(!LanNetUtil::isPrivateLanIp("172.32.0.0"));

    CHECK(LanNetUtil::isPrivateLanIp("192.168.0.0"));
    CHECK(LanNetUtil::isPrivateLanIp("192.168.255.255"));
    CHECK(!LanNetUtil::isPrivateLanIp("192.167.255.255"));
    CHECK(!LanNetUtil::isPrivateLanIp("192.169.0.1"));

    CHECK(!LanNetUtil::isPrivateLanIp("127.0.0.1"));
    CHECK(!LanNetUtil::isPrivateLanIp("::1"));
    CHECK(!LanNetUtil::isPrivateLanIp("fe80::1"));
    CHECK(!LanNetUtil::isPrivateLanIp("   "));

    // trimAsciiBounds edge cases
    {
        const QByteArray allWs(" \t\r\n\x01\x1f ");
        qsizetype s = 0, e = allWs.size();
        LanNetUtil::trimAsciiBounds(allWs.constData(), s, e);
        CHECK(s == e);
    }
    {
        const QByteArray empty;
        qsizetype s = 0, e = 0;
        LanNetUtil::trimAsciiBounds(empty.constData(), s, e);
        CHECK(s == 0 && e == 0);
    }

    // buildSubnetScanQueue deduplicates duplicate subnets and excludes all ownIps
    const QSet<QString> own{"198.51.100.1", "198.51.100.254"};
    const QStringList q = LanNetUtil::buildSubnetScanQueue(
        {"198.51.100.", "198.51.100."}, own, "198.51.100.");
    CHECK(q.size() == 252);
    CHECK(!q.contains("198.51.100.1") && !q.contains("198.51.100.254"));
    CHECK(q.contains("198.51.100.2") && q.contains("198.51.100.253"));
}

} // namespace

int main(int argc, char* argv[]) {
    QCoreApplication app(argc, argv);
    testLanDiscoveryUdpParsing();
    testSmartLifeImporterHelpers();
    testPhoneSyncPayloadAndLoopbackHttp();
    testLanNetUtilBoundaries();
    std::cout << "VoltLiteDiscoveryAndImportTests passed (" << gChecksPassed << " checks)" << std::endl;
    return 0;
}
