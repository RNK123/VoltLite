#include "data/ConfigStorage.h"
#include "model/DeviceModels.h"
#include "protocol/DeviceManager.h"
#include "protocol/PhoneSyncClient.h"
#include "protocol/SmartLifeImporter.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaLanDiscovery.h"
#include "protocol/TuyaLocalClient.h"
#include "protocol/TuyaPacket.h"
#include "util/LanNetUtil.h"
#include "util/SingleInstanceGuard.h"

#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTimer>
#include <QtEndian>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <iostream>
#include <memory>
#include <qrencode.h>

// Always-active test assertion (never compiled out by Release -DNDEBUG).
#define CHECK(cond)                                                                              \
    do {                                                                                         \
        if (!(cond)) {                                                                           \
            std::cerr << "FAILED CHECK at " << __FILE__ << ":" << __LINE__ << ": " #cond << "\n"; \
            std::exit(1);                                                                        \
        }                                                                                        \
    } while (0)

static bool waitUntil(const std::function<bool()>& pred, int timeoutMs = 1500) {
    QElapsedTimer t;
    t.start();
    while (!pred() && t.elapsed() < timeoutMs) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
    }
    return pred();
}

static QByteArray buildRawCrcResp(int seqNo, int cmd, uint32_t returnCode, const QByteArray& body) {
    const int payloadLen = 4 + static_cast<int>(body.size());
    const int hdrAndBody = 16 + payloadLen;
    QByteArray frame(hdrAndBody + 8, '\0');
    uchar* p = reinterpret_cast<uchar*>(frame.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(seqNo), p + 4);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(cmd), p + 8);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(payloadLen + 8), p + 12);
    qToBigEndian<uint32_t>(returnCode, p + 16);
    if (!body.isEmpty()) {
        std::memcpy(frame.data() + 20, body.constData(), static_cast<size_t>(body.size()));
    }
    const uint32_t crc = TuyaCrypto::crc32(frame.constData(), hdrAndBody);
    qToBigEndian<uint32_t>(crc, p + hdrAndBody);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + hdrAndBody + 4);
    return frame;
}

static QByteArray buildRawV34Resp(int seqNo, int cmd, uint32_t returnCode, const QByteArray& plainPayload, const QByteArray& key) {
    const QByteArray enc = plainPayload.isEmpty() ? QByteArray{} : TuyaCrypto::aesEcbEncrypt(plainPayload, key);
    const int payloadLen = 4 + static_cast<int>(enc.size());
    const int hdrAndBody = 16 + payloadLen;
    QByteArray frame(hdrAndBody + 36, '\0');
    uchar* p = reinterpret_cast<uchar*>(frame.data());
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, p + 0);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(seqNo), p + 4);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(cmd), p + 8);
    qToBigEndian<uint32_t>(static_cast<uint32_t>(payloadLen + 36), p + 12);
    qToBigEndian<uint32_t>(returnCode, p + 16);
    if (!enc.isEmpty()) {
        std::memcpy(frame.data() + 20, enc.constData(), static_cast<size_t>(enc.size()));
    }
    const QByteArray mac = TuyaCrypto::hmacSha256(frame.constData(), hdrAndBody, key);
    CHECK(mac.size() == 32);
    std::memcpy(frame.data() + hdrAndBody, mac.constData(), 32);
    qToBigEndian<uint32_t>(TuyaPacket::SUFFIX, p + hdrAndBody + 32);
    return frame;
}

static void testCryptoAndCrc() {
    // Known CRC32, MD5, SHA-256, HMAC-SHA256 vectors
    CHECK(TuyaCrypto::crc32("123456789", 9) == 0xCBF43926U);
    CHECK(TuyaCrypto::md5(QByteArray("abc")).toHex() == "900150983cd24fb0d6963f7d28e17f72");
    CHECK(TuyaCrypto::sha256(QByteArray{}).toHex() ==
          "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(TuyaCrypto::hmacSha256(QByteArray("Hi There"), QByteArray(20, '\x0b')).toHex() ==
          "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7");
    CHECK(TuyaCrypto::udpBroadcastKey().size() == 16);

    // AES-128-ECB context reuse across same key, key change, short key, empty input, and error recovery
    const QByteArray key1("1234567890abcdef");
    const QByteArray key2("fedcba0987654321");
    const QByteArray shortKey("short");
    const QByteArray plain("{\"dps\":{\"1\":true}}");

    for (int i = 0; i < 4; ++i) {
        const QByteArray enc1 = TuyaCrypto::aesEcbEncrypt(plain, key1);
        bool ok = false;
        const QByteArray dec1 = TuyaCrypto::aesEcbDecrypt(enc1, key1, &ok);
        CHECK(ok && dec1 == plain);
    }

    const QByteArray enc2 = TuyaCrypto::aesEcbEncrypt(plain, key2);
    CHECK(enc2 != TuyaCrypto::aesEcbEncrypt(plain, key1));
    bool ok = false;
    CHECK(TuyaCrypto::aesEcbDecrypt(enc2, key2, &ok) == plain && ok);

    // Trigger padding failure with wrong key and ensure cached context recovers cleanly
    CHECK(TuyaCrypto::aesEcbDecrypt(enc2, key1, &ok).isEmpty() && !ok);
    CHECK(TuyaCrypto::aesEcbDecrypt(enc2, key2, &ok) == plain && ok);

    // Short key zero-padding + empty plaintext
    const QByteArray encEmpty = TuyaCrypto::aesEcbEncrypt(QByteArray{}, shortKey);
    CHECK(encEmpty.size() == 16);
    CHECK(TuyaCrypto::aesEcbDecrypt(encEmpty, shortKey, &ok).isEmpty() && ok);

    // AES-128-GCM reuse across different IV lengths + AAD + tamper recovery
    const QByteArray iv12("0123456789ab");
    const QByteArray iv16("0123456789abcdef");
    const QByteArray aad("header-aad");
    QByteArray gcm1 = TuyaCrypto::aesGcmEncrypt(plain, key1, iv12, aad);
    CHECK(TuyaCrypto::aesGcmDecrypt(gcm1, key1, iv12, aad, &ok) == plain && ok);
    QByteArray tampered = gcm1;
    tampered[tampered.size() - 1] = static_cast<char>(tampered[tampered.size() - 1] ^ 0xFF);
    CHECK(TuyaCrypto::aesGcmDecrypt(tampered, key1, iv12, aad, &ok).isEmpty() && !ok);
    const QByteArray gcm2 = TuyaCrypto::aesGcmEncrypt(plain, key2, iv16);
    CHECK(TuyaCrypto::aesGcmDecrypt(gcm2, key2, iv16, {}, &ok) == plain && ok);

    // Constant-time compare
    CHECK(TuyaCrypto::constantTimeEquals("abcdef", "abcdef", 6));
    CHECK(!TuyaCrypto::constantTimeEquals("abcdef", "abcdeg", 6));

    // v3.4 random nonce & session key derivation helper
    QByteArray nonceA;
    QByteArray nonceB;
    TuyaCrypto::fillRandomNonce16(nonceA);
    TuyaCrypto::fillRandomNonce16(nonceB);
    CHECK(nonceA.size() == 16 && nonceB.size() == 16 && nonceA != nonceB);
    const QByteArray derived = TuyaCrypto::deriveV34SessionKey(nonceA, nonceB, key1);
    QByteArray expectedXor(16, '\0');
    for (int i = 0; i < 16; ++i) expectedXor[i] = nonceA[i] ^ nonceB[i];
    CHECK(derived == TuyaCrypto::aesEcbEncrypt(expectedXor, key1).left(16));
    CHECK(TuyaCrypto::deriveV34SessionKey("short", nonceB, key1).isEmpty());

    // v3.1 streaming MD5 signature matches reference formula
    const QByteArray b64 = TuyaCrypto::aesEcbEncrypt(plain, key1).toBase64();
    const QByteArray refSig = TuyaCrypto::md5("data=" + b64 + "||lpv=3.1||" + key1.left(16)).toHex().mid(8, 16);
    char fastSig[16]{};
    TuyaCrypto::tuyaV31SignatureHex(b64.constData(), static_cast<int>(b64.size()),
                                    key1.constData(), static_cast<int>(key1.size()), fastSig);
    CHECK(QByteArray(fastSig, 16) == refSig);
}

static void testPacketsV31V33V34() {
    const QByteArray key("1234567890abcdef");

    // V3.1 Control: verify exact reference wire layout + decode
    const QByteArray json31("{\"devId\":\"58063204bcddc281aabc\",\"dps\":{\"1\":\"1\"}}");
    const QByteArray frame31 = TuyaPacket::encodeV31(3, TuyaPacket::CMD_CONTROL, json31, key);
    const QByteArray refB64 = TuyaCrypto::aesEcbEncrypt(json31, key).toBase64();
    const QByteArray refSig = TuyaCrypto::md5("data=" + refB64 + "||lpv=3.1||" + key).toHex().mid(8, 16);
    CHECK(frame31.mid(16, frame31.size() - 24) == ("3.1" + refSig + refB64));

    const QByteArray resp31 = buildRawCrcResp(3, TuyaPacket::CMD_STATUS, 0, frame31.mid(16, frame31.size() - 24));
    const auto dec31 = TuyaPacket::decode(resp31, key, TuyaProtocolVersion::V3_1);
    CHECK(dec31.has_value());
    CHECK(dec31->returnCode == 0);
    CHECK(dec31->jsonText == QString::fromUtf8(json31));

    // Corrupt CRC rejected
    QByteArray badCrc = resp31;
    badCrc[badCrc.size() - 6] = static_cast<char>(badCrc[badCrc.size() - 6] ^ 0x01);
    CHECK(!TuyaPacket::decode(badCrc, key, TuyaProtocolVersion::V3_1).has_value());

    // Large V3.1 control payload (>1024B heap fallback)
    const QByteArray bigJson = "{\"devId\":\"d1\",\"dps\":{\"1\":\"" + QByteArray(1500, 'x') + "\"}}";
    const QByteArray bigFrame = TuyaPacket::encodeV31(9, TuyaPacket::CMD_CONTROL, bigJson, key);
    const QByteArray bigResp = buildRawCrcResp(9, TuyaPacket::CMD_STATUS, 0, bigFrame.mid(16, bigFrame.size() - 24));
    const auto decBig = TuyaPacket::decode(bigResp, key, TuyaProtocolVersion::V3_1);
    CHECK(decBig.has_value() && decBig->rawPayload == bigJson);

    // V3.3 Control round-trip
    const QByteArray json33("{\"devId\":\"dev33\",\"dps\":{\"1\":true,\"2\":50}}");
    const QByteArray frame33 = TuyaPacket::encodeV33(7, TuyaPacket::CMD_CONTROL, json33, key);
    CHECK(frame33.mid(16, 3) == "3.3");
    const QByteArray resp33 = buildRawCrcResp(7, TuyaPacket::CMD_STATUS, 0, frame33.mid(16, frame33.size() - 24));
    const auto dec33 = TuyaPacket::decode(resp33, key, TuyaProtocolVersion::V3_3);
    CHECK(dec33.has_value() && dec33->seqNo == 7 && dec33->jsonText == QString::fromUtf8(json33));

    // V3.4 Control round-trip + HMAC tamper rejection
    const QByteArray json34("{\"protocol\":5,\"t\":1700000000,\"data\":{\"dps\":{\"1\":\"open\"}}}");
    const QByteArray frame34 = TuyaPacket::encodeV34(11, TuyaPacket::CMD_CONTROL_NEW, json34, key);
    QByteArray v34WithHdr("3.4", 3);
    v34WithHdr.append(12, '\0');
    v34WithHdr.append(json34);
    const QByteArray resp34 = buildRawV34Resp(11, TuyaPacket::CMD_STATUS, 0, v34WithHdr, key);
    const auto dec34 = TuyaPacket::decode(resp34, key, TuyaProtocolVersion::V3_4);
    CHECK(dec34.has_value() && dec34->seqNo == 11 && dec34->jsonText == QString::fromUtf8(json34));
    CHECK(TuyaPacket::parseDpsFromJson(dec34->jsonText).value(1).toString() == "open");
    QByteArray badMac = resp34;
    badMac[badMac.size() - 10] = static_cast<char>(badMac[badMac.size() - 10] ^ 0x80);
    CHECK(!TuyaPacket::decode(badMac, key, TuyaProtocolVersion::V3_4).has_value());
    CHECK(frame34.size() >= 52);

    // Overflow length guard in decode()
    QByteArray overflowFrame(24, '\0');
    qToBigEndian<uint32_t>(TuyaPacket::PREFIX, reinterpret_cast<uchar*>(overflowFrame.data()));
    qToBigEndian<uint32_t>(0xFFFFFFFFU, reinterpret_cast<uchar*>(overflowFrame.data() + 12));
    CHECK(!TuyaPacket::decode(overflowFrame, key, TuyaProtocolVersion::V3_1).has_value());

    // extractCompleteFrame: resync, concatenated frames, exact swap
    const QByteArray hb1 = TuyaPacket::encodeV33(1, TuyaPacket::CMD_HEART_BEAT, {}, key);
    const QByteArray hb2 = TuyaPacket::encodeV33(2, TuyaPacket::CMD_HEART_BEAT, {}, key);
    QByteArray garbage("\x00\x00\x55\xAA\x00\x00\x00\x01\x00\x00\x00\x09\x0F\x00\x00\x00", 16);
    QByteArray buf = garbage + hb1 + hb2;
    const auto ext1 = TuyaPacket::extractCompleteFrame(buf);
    CHECK(ext1.has_value() && *ext1 == hb1);
    const auto ext2 = TuyaPacket::extractCompleteFrame(buf);
    CHECK(ext2.has_value() && *ext2 == hb2 && buf.isEmpty());

    // Fast JSON builders + escaping + single-pass parser
    QMap<int, QJsonValue> dps{
        {1, true},
        {2, 75},
        {3, QStringLiteral("a\"b\\c\nd")},
        {4, 12.5},
        {5, QJsonValue::Null}
    };
    const QByteArray ctrlJson = TuyaPacket::buildControlJson(QStringLiteral("dev\"1"), dps, 1700000123, false);
    QString parsedDevId;
    QMap<int, QJsonValue> parsedDps;
    CHECK(TuyaPacket::parsePayloadJson(ctrlJson, parsedDevId, parsedDps));
    CHECK(parsedDevId == QStringLiteral("dev\"1"));
    CHECK(parsedDps.value(1).toBool() == true);
    CHECK(parsedDps.value(2).toInt() == 75);
    CHECK(parsedDps.value(3).toString() == QStringLiteral("a\"b\\c\nd"));
    CHECK(parsedDps.value(4).toDouble() == 12.5);
    CHECK(parsedDps.value(5).isNull());

    const QByteArray qJson = TuyaPacket::buildQueryJson(QStringLiteral("devABC"), 1700000000);
    const QJsonDocument qDoc = QJsonDocument::fromJson(qJson);
    CHECK(qDoc.isObject() && qDoc.object().value("gwId").toString() == "devABC");
    CHECK(TuyaPacket::extractDevIdFromJson("{\"devId\":\"devABC\",\"dps\":{\"1\":true}}") == "devABC");
}

static void testSmartLifeAndLan() {
    const QString secret = SmartLifeImporter::generateSecret("rid-1234", "0123456789abcdef0123456789abcdef");
    CHECK(secret.size() == 16);
    const QString json = "{\"homeId\":\"998877\"}";
    const QString enc = SmartLifeImporter::aesGcmEncryptParam(json, secret);
    bool ok = false;
    const QString dec = SmartLifeImporter::aesGcmDecryptResult(enc, secret, &ok);
    CHECK(ok && dec == json);

    CHECK(TuyaLanDiscovery::isPrivateLanIp("192.168.1.12"));
    CHECK(TuyaLanDiscovery::isPrivateLanIp(" 10.0.0.5 "));
    CHECK(TuyaLanDiscovery::isPrivateLanIp("172.16.0.1"));
    CHECK(TuyaLanDiscovery::isPrivateLanIp("172.31.255.254"));
    CHECK(!TuyaLanDiscovery::isPrivateLanIp("172.15.0.1"));
    CHECK(!TuyaLanDiscovery::isPrivateLanIp("172.32.0.1"));
    CHECK(!TuyaLanDiscovery::isPrivateLanIp("82.64.120.11"));
    CHECK(!TuyaLanDiscovery::isPrivateLanIp("192.168.foo.bar"));
    CHECK(!TuyaLanDiscovery::isPrivateLanIp(""));
    CHECK(LanNetUtil::isPrivateLanIp("192.168.1.12"));

    // Shared LanNetUtil helpers: ASCII trimming & deduplicated subnet scan queue
    const QByteArray padded(" \t\r\n{\"ok\":1}  \n");
    qsizetype ts = 0;
    qsizetype te = padded.size();
    LanNetUtil::trimAsciiBounds(padded.constData(), ts, te);
    CHECK(padded.mid(ts, te - ts) == "{\"ok\":1}");

    const QSet<QString> own{QStringLiteral("192.0.2.10")};
    const QStringList scanQueue = LanNetUtil::buildSubnetScanQueue(
        {QStringLiteral("192.0.2.")}, own, QStringLiteral("192.0.2."));
    CHECK(scanQueue.size() == 253);
    CHECK(!scanQueue.contains(QStringLiteral("192.0.2.10")));
    CHECK(scanQueue.contains(QStringLiteral("192.0.2.1")));
    CHECK(scanQueue.contains(QStringLiteral("192.0.2.254")));

    // PowerMetrics rolling history cap
    PowerMetrics pm;
    for (int i = 0; i < 30; ++i) pm.recordWatts(static_cast<double>(i));
    CHECK(pm.historyWatts.size() == PowerMetrics::kMaxHistorySamples);
    CHECK(pm.watts == 29.0 && pm.historyWatts.first() == 6.0);

    // Encrypted UDP 6667 frame parsing
    const QByteArray udpJson(R"({"ip":"192.168.1.12","gwId":"gw123","productKey":"pk1","version":"3.3"})");
    const QByteArray udpEnc = TuyaCrypto::aesEcbEncrypt(udpJson, TuyaCrypto::udpBroadcastKey());
    const QByteArray udpFrame = buildRawCrcResp(0, TuyaPacket::CMD_UDP_NEW, 0, udpEnc);
    const auto disc = TuyaLanDiscovery::parseUdpFrame(udpFrame, true, "192.168.1.99");
    CHECK(disc.has_value() && disc->ip == "192.168.1.12" && disc->gwId == "gw123");

    CHECK(SmartLifeImporter::mapCategoryToDeviceType("cl", {}) == DeviceType::RollerShutter);
    CHECK(SmartLifeImporter::mapCategoryToDeviceType("pc", {1, 2, 3, 4}) == DeviceType::PowerStrip);
}

static void testStorageAndQr() {
    QTemporaryDir dir;
    CHECK(dir.isValid());
    const QString path = dir.filePath("config.json");
    ConfigStorage st(path);
    DeviceConfig d;
    d.id = "58063204bcddc281aabc";
    d.name = "Volet Chambre";
    d.type = DeviceType::RollerShutter;
    d.protocolVersion = TuyaProtocolVersion::V3_1;
    d.shutterOpenValue = "1";
    d.shutterCloseValue = "2";
    d.shutterStopValue = "3";
    CHECK(d.resolveShutterDirection("1", ShutterDirection::Idle) == ShutterDirection::Opening);
    CHECK(d.resolveShutterDirection("2", ShutterDirection::Idle) == ShutterDirection::Closing);
    CHECK(d.resolveShutterDirection("3", ShutterDirection::Opening) == ShutterDirection::Idle);
    CHECK(d.resolveShutterDirection(" OPEN ", ShutterDirection::Idle) == ShutterDirection::Opening);

    st.saveDevices({d});
    st.saveDevices({d}); // idempotent skip-write path
    const auto all = st.loadAll();
    CHECK(all.localOnlyMode == true);
    CHECK(!all.token.has_value());
    CHECK(all.devices.size() == 1);
    CHECK(all.devices.first().id == d.id);
    CHECK(all.devices.first().protocolVersion == TuyaProtocolVersion::V3_1);

#ifdef Q_OS_UNIX
    const auto perms = QFileInfo(path).permissions();
    CHECK((perms & QFileDevice::ReadGroup) == 0);
    CHECK((perms & QFileDevice::ReadOther) == 0);
#endif

    QRcode* qr = QRcode_encodeString("tuyaSmart--qrLogin?token=test123", 0, QR_ECLEVEL_M, QR_MODE_8, 1);
    CHECK(qr != nullptr && qr->width > 0);
    QRcode_free(qr);

    QList<DeviceConfig> synced;
    const QByteArray syncJson = R"({"devices":[{"id":"58063204bcddc281aabc","name":"Volet","room":"Chambre","type":"ROLLER_SHUTTER","ip":"192.168.1.12","deviceId":"58063204bcddc281aabc","localKey":"1234567890abcdef","protocolVersion":"3.1"}]})";
    CHECK(PhoneSyncClient::parseSyncPayload(syncJson, synced));
    CHECK(synced.size() == 1 && synced.first().protocolVersion == TuyaProtocolVersion::V3_1);
}

static void testSingleInstanceGuard() {
    const QString key = QStringLiteral("voltlite-test-%1").arg(QCoreApplication::applicationPid());
    SingleInstanceGuard primary(key);
    CHECK(primary.listen());
    CHECK(primary.listen()); // idempotent

    bool activated = false;
    QObject::connect(&primary, &SingleInstanceGuard::activateRequested, [&]() {
        activated = true;
    });

    SingleInstanceGuard secondary(key);
    CHECK(secondary.tryActivateExisting(500));
    CHECK(waitUntil([&]() { return activated; }, 1000));
}

static void testLocalClientBurstWarmAndPause() {
    const QByteArray key("1234567890abcdef");
    QTcpServer server;
    CHECK(server.listen(QHostAddress::LocalHost, 0));

    int connections = 0;
    int controlFrames = 0;
    int controlAcks = 0;
    int rstDropsRemaining = 0;
    bool delayControlAck = false;
    QObject::connect(&server, &QTcpServer::newConnection, &server, [&]() {
        while (QTcpSocket* sock = server.nextPendingConnection()) {
            connections++;
            auto buf = std::make_shared<QByteArray>();
            QObject::connect(sock, &QTcpSocket::readyRead, sock, [sock, buf, key, &controlFrames, &controlAcks, &rstDropsRemaining, &delayControlAck]() {
                buf->append(sock->readAll());
                while (auto frame = TuyaPacket::extractCompleteFrame(*buf)) {
                    const auto dec = TuyaPacket::decode(*frame, key, TuyaProtocolVersion::V3_1);
                    if (!dec) continue;
                    if (dec->cmd == TuyaPacket::CMD_CONTROL) {
                        controlFrames++;
                        if (rstDropsRemaining > 0) {
                            rstDropsRemaining--;
                            sock->abort(); // Simulate lwIP backlog accept + immediate TCP RST contention
                            return;
                        }
                        const int seq = dec->seqNo;
                        auto sendAck = [sock, seq, &controlAcks]() {
                            if (sock->state() == QAbstractSocket::ConnectedState) {
                                controlAcks++;
                                sock->write(buildRawCrcResp(seq, TuyaPacket::CMD_CONTROL, 0, {}));
                                sock->flush();
                            }
                        };
                        if (delayControlAck) {
                            QTimer::singleShot(120, sock, sendAck);
                        } else {
                            sendAck();
                        }
                    } else {
                        const QByteArray respBody = R"({"devId":"testdev","dps":{"1":true}})";
                        sock->write(buildRawCrcResp(dec->seqNo, dec->cmd, 0, respBody));
                        sock->flush();
                    }
                }
            });
            QObject::connect(sock, &QTcpSocket::disconnected, sock, &QTcpSocket::deleteLater);
        }
    });

    DeviceConfig cfg;
    cfg.id = "testdev";
    cfg.deviceId = "testdev";
    cfg.ip = "127.0.0.1";
    cfg.localKey = QString::fromLatin1(key);
    cfg.protocolVersion = TuyaProtocolVersion::V3_1;
    cfg.channels.append(ChannelConfig{1, "Prise", "switch_1"});

    TuyaLocalClient client(cfg, nullptr, server.serverPort());
    bool gotConnected = false;
    QObject::connect(&client, &TuyaLocalClient::stateChanged, [&](const DeviceRuntimeState& st) {
        if (st.connectionState == ConnectionState::Connected && st.channelStates.value(1, false)) {
            gotConnected = true;
        }
    });

    // 1. Initial burst connects, verifies, and releases socket cleanly
    client.connectDevice();
    CHECK(waitUntil([&]() { return gotConnected && !client.hasActiveSocket(); }));
    CHECK(connections == 1);
    CHECK(client.state().latencyMs >= 1);

    // 2. Pre-warm opens socket once; two rapid back-to-back commands pipeline on the SAME TCP connection
    client.preWarm(3000);
    CHECK(waitUntil([&]() { return connections == 2 && client.isSocketConnected(); }));
    client.setDps({{1, QJsonValue(false)}});
    client.setDps({{1, QJsonValue(true)}});
    CHECK(waitUntil([&]() { return controlFrames == 2; }));
    CHECK(connections == 2); // zero reconnect!

    // 3. releaseWarmSocket() closes idle warm socket immediately
    client.releaseWarmSocket();
    CHECK(!client.hasActiveSocket());

    // 4. releaseWarmSocket() while control ACK is in-flight defers close until ACK arrives
    delayControlAck = true;
    client.preWarm(3000);
    CHECK(waitUntil([&]() { return connections == 3 && client.isSocketConnected(); }));
    client.setDps({{1, QJsonValue(false)}});
    client.releaseWarmSocket();
    CHECK(client.hasActiveSocket()); // still awaiting ACK
    CHECK(waitUntil([&]() { return controlFrames == 3 && !client.hasActiveSocket(); }));
    delayControlAck = false;

    // 5. Multi-client lwIP contention: unverified socket accepted then RSTed preserves in-flight control DPs & retries
    rstDropsRemaining = 1;
    const int connsBeforeRst = connections;
    const int acksBeforeRst = controlAcks;
    client.setDps({{1, QJsonValue(true)}});
    CHECK(waitUntil([&]() { return rstDropsRemaining == 0 && controlAcks == acksBeforeRst + 1; }, 1500));
    CHECK(connections == connsBeforeRst + 2);
    client.releaseWarmSocket();
    CHECK(!client.hasActiveSocket());

    // 6. Pause in tray = ZERO background TCP connections; preWarm is suppressed
    client.setPollingPaused(true);
    const int countAtPause = connections;
    client.preWarm(2000);
    QEventLoop pauseLoop;
    QTimer::singleShot(180, &pauseLoop, &QEventLoop::quit);
    pauseLoop.exec();
    CHECK(connections == countAtPause);
    CHECK(!client.hasActiveSocket());

    // 7. Explicit command while paused (e.g. tray menu action) survives RST contention & closes right after ACK
    rstDropsRemaining = 1;
    const int acksBeforePausedCmd = controlAcks;
    client.setDps({{1, QJsonValue(false)}});
    CHECK(waitUntil([&]() { return controlAcks == acksBeforePausedCmd + 1 && !client.hasActiveSocket(); }, 1500));
    CHECK(connections == countAtPause + 2);

    client.disconnectDevice();
}

static void testLocalClientV34HandshakePipeline() {
    const QByteArray baseKey("1234567890abcdef");
    const QByteArray remoteNonce("fedcba9876543210");
    QTcpServer server;
    CHECK(server.listen(QHostAddress::LocalHost, 0));

    bool sawFinish = false;
    bool sawQuery = false;
    QObject::connect(&server, &QTcpServer::newConnection, &server, [&]() {
        while (QTcpSocket* sock = server.nextPendingConnection()) {
            auto buf = std::make_shared<QByteArray>();
            auto sessionKey = std::make_shared<QByteArray>(baseKey);
            auto localNonce = std::make_shared<QByteArray>();
            QObject::connect(sock, &QTcpSocket::readyRead, sock,
                             [sock, buf, baseKey, remoteNonce, sessionKey, localNonce, &sawFinish, &sawQuery]() {
                buf->append(sock->readAll());
                while (auto frame = TuyaPacket::extractCompleteFrame(*buf)) {
                    if (localNonce->isEmpty()) {
                        const auto dec = TuyaPacket::decode(*frame, baseKey, TuyaProtocolVersion::V3_4);
                        CHECK(dec.has_value() && dec->cmd == TuyaPacket::CMD_SESS_KEY_NEG_START);
                        // Request frame has no 4-byte returnCode; decode consumed first 4 bytes as returnCode!
                        // Extract raw encrypted payload at offset 16..size-36.
                        const QByteArray encNonce = frame->mid(16, frame->size() - 52);
                        bool ok = false;
                        *localNonce = TuyaCrypto::aesEcbDecrypt(encNonce, baseKey, &ok);
                        CHECK(ok && localNonce->size() == 16);
                        const QByteArray rMac = TuyaCrypto::hmacSha256(*localNonce, baseKey);
                        sock->write(buildRawV34Resp(dec->seqNo, TuyaPacket::CMD_SESS_KEY_NEG_RESP, 0,
                                                    remoteNonce + rMac, baseKey));
                        sock->flush();
                    } else if (!sawFinish) {
                        const QByteArray encFin = frame->mid(16, frame->size() - 52);
                        bool ok = false;
                        const QByteArray fin = TuyaCrypto::aesEcbDecrypt(encFin, baseKey, &ok);
                        CHECK(ok && fin == TuyaCrypto::hmacSha256(remoteNonce, baseKey));
                        sawFinish = true;
                        QByteArray xored(16, '\0');
                        for (int i = 0; i < 16; ++i) xored[i] = (*localNonce)[i] ^ remoteNonce[i];
                        *sessionKey = TuyaCrypto::aesEcbEncrypt(xored, baseKey).left(16);
                    } else {
                        const int seq = static_cast<int>(qFromBigEndian<uint32_t>(
                            reinterpret_cast<const uchar*>(frame->constData() + 4)));
                        const int cmd = static_cast<int>(qFromBigEndian<uint32_t>(
                            reinterpret_cast<const uchar*>(frame->constData() + 8)));
                        CHECK(cmd == TuyaPacket::CMD_DP_QUERY_NEW);
                        unsigned char mac[32];
                        CHECK(TuyaCrypto::hmacSha256Into(frame->constData(), static_cast<int>(frame->size() - 36),
                                                         *sessionKey, mac));
                        CHECK(TuyaCrypto::constantTimeEquals(frame->constData() + frame->size() - 36, mac, 32));
                        sawQuery = true;
                        const QByteArray respJson(R"({"devId":"dev34","dps":{"1":true}})");
                        sock->write(buildRawV34Resp(seq, TuyaPacket::CMD_DP_QUERY_NEW, 0, respJson, *sessionKey));
                        sock->flush();
                    }
                }
            });
            QObject::connect(sock, &QTcpSocket::disconnected, sock, &QTcpSocket::deleteLater);
        }
    });

    DeviceConfig cfg;
    cfg.id = "dev34";
    cfg.deviceId = "dev34";
    cfg.ip = "127.0.0.1";
    cfg.localKey = QString::fromLatin1(baseKey);
    cfg.protocolVersion = TuyaProtocolVersion::V3_4;
    cfg.channels.append(ChannelConfig{1, "Prise", "switch_1"});

    TuyaLocalClient client(cfg, nullptr, server.serverPort());
    client.connectDevice();
    CHECK(waitUntil([&]() {
        return sawFinish && sawQuery &&
               client.state().connectionState == ConnectionState::Connected &&
               client.state().channelStates.value(1, false) &&
               !client.hasActiveSocket();
    }));
    client.disconnectDevice();
}

static void testDeviceManagerLifecycle() {
    QTemporaryDir cfgDir;
    CHECK(cfgDir.isValid());
    const bool hadXdg = qEnvironmentVariableIsSet("XDG_CONFIG_HOME");
    const QByteArray prevXdg = qgetenv("XDG_CONFIG_HOME");
    qputenv("XDG_CONFIG_HOME", cfgDir.path().toUtf8());

    {
        DeviceManager mgr(nullptr, /*startPaused=*/true);
        CHECK(mgr.isPollingPaused());
        CHECK(!mgr.isWindowActive());
        CHECK(!mgr.keepAlive());
        CHECK(mgr.lastRttMs("missing") == -1);

        int kaSignals = 0;
        bool lastKa = false;
        QObject::connect(&mgr, &DeviceManager::keepAliveChanged, [&](bool on) {
            kaSignals++;
            lastKa = on;
        });
        mgr.setKeepAlive(true);
        mgr.setKeepAlive(true); // idempotent
        CHECK(kaSignals == 1 && lastKa && mgr.keepAlive());

        int devChanged = 0;
        QObject::connect(&mgr, &DeviceManager::devicesChanged, [&]() { devChanged++; });
        DeviceConfig d1;
        d1.id = "dev-a";
        d1.deviceId = "dev-a";
        d1.name = "Volet A";
        d1.type = DeviceType::RollerShutter;
        d1.localKey = "1234567890abcdef";
        d1.protocolVersion = TuyaProtocolVersion::V3_1;
        DeviceConfig d2 = d1;
        d2.id = "dev-b";
        d2.deviceId = "dev-b";
        d2.name = "Volet B";
        // Batch sync emits devicesChanged ONCE for multiple devices
        mgr.importSyncedDevices({d1, d2});
        CHECK(devChanged == 1);
        CHECK(mgr.devices().size() == 2);
        CHECK(mgr.findDevice("dev-b").has_value());

        mgr.setWindowActive(true);
        CHECK(mgr.isWindowActive());
        mgr.setWindowActive(false);
        CHECK(!mgr.isWindowActive());

        QList<DeviceConfig> roundTrip;
        CHECK(PhoneSyncClient::parseSyncPayload(mgr.exportDevicesJson(), roundTrip));
        CHECK(roundTrip.size() == 2);

        mgr.deleteDevice("dev-a");
        CHECK(mgr.devices().size() == 1);
        mgr.setKeepAlive(false);
        CHECK(kaSignals == 2 && !lastKa);
    }

    if (hadXdg) qputenv("XDG_CONFIG_HOME", prevXdg);
    else qunsetenv("XDG_CONFIG_HOME");
}

int main(int argc, char* argv[]) {
    QCoreApplication app(argc, argv);
    testCryptoAndCrc();
    testPacketsV31V33V34();
    testSmartLifeAndLan();
    testStorageAndQr();
    testSingleInstanceGuard();
    testLocalClientBurstWarmAndPause();
    testLocalClientV34HandshakePipeline();
    testDeviceManagerLifecycle();
    std::cout << "All VoltLite Desktop tests passed!" << std::endl;
    return 0;
}
