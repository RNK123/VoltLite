#include "data/ConfigStorage.h"
#include "model/DeviceModels.h"
#include "protocol/DeviceManager.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaLocalClient.h"
#include "protocol/TuyaPacket.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QtEndian>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <iostream>
#include <memory>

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

bool waitUntil(const std::function<bool()>& pred, int timeoutMs = 2000) {
    QElapsedTimer t;
    t.start();
    while (!pred() && t.elapsed() < timeoutMs) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
    }
    return pred();
}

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

struct ScopedXdgConfig {
    bool hadPrev = false;
    QByteArray prev;
    explicit ScopedXdgConfig(const QString& dirPath)
        : hadPrev(qEnvironmentVariableIsSet("XDG_CONFIG_HOME")),
          prev(qgetenv("XDG_CONFIG_HOME")) {
        qputenv("XDG_CONFIG_HOME", dirPath.toUtf8());
    }
    ~ScopedXdgConfig() {
        if (hadPrev) qputenv("XDG_CONFIG_HOME", prev);
        else qunsetenv("XDG_CONFIG_HOME");
    }
};

void testDeviceModelsSerializationAndHelpers() {
    // DeviceType enum round-trip + fallback
    for (DeviceType t : {DeviceType::SmartPlug, DeviceType::PowerStrip, DeviceType::WallSwitch, DeviceType::RollerShutter}) {
        CHECK(deviceTypeFromString(deviceTypeToString(t)) == t);
    }
    CHECK(deviceTypeFromString("UNKNOWN_TYPE") == DeviceType::SmartPlug);
    CHECK(deviceTypeFromString("") == DeviceType::SmartPlug);

    // TuyaProtocolVersion round-trip + variants
    CHECK(protocolCode(TuyaProtocolVersion::V3_1) == "3.1");
    CHECK(protocolCode(TuyaProtocolVersion::V3_3) == "3.3");
    CHECK(protocolCode(TuyaProtocolVersion::V3_4) == "3.4");
    CHECK(protocolFromCode("3.1") == TuyaProtocolVersion::V3_1);
    CHECK(protocolFromCode("V3_1") == TuyaProtocolVersion::V3_1);
    CHECK(protocolFromCode("3.1.2") == TuyaProtocolVersion::V3_1);
    CHECK(protocolFromCode("3.4") == TuyaProtocolVersion::V3_4);
    CHECK(protocolFromCode("V3_4") == TuyaProtocolVersion::V3_4);
    CHECK(protocolFromCode("3.4.0") == TuyaProtocolVersion::V3_4);
    CHECK(protocolFromCode("3.3") == TuyaProtocolVersion::V3_3);
    CHECK(protocolFromCode("V3_3") == TuyaProtocolVersion::V3_3);
    CHECK(protocolFromCode("unknown") == TuyaProtocolVersion::V3_3);

    // ChannelConfig defaults and round-trip
    const ChannelConfig defCh = ChannelConfig::fromJson(QJsonObject{});
    CHECK(defCh.dpId == 1 && defCh.name == "Principal" && defCh.commandCode == "switch_1");
    const ChannelConfig ch{4, "Bureau", "switch_4"};
    const ChannelConfig chRt = ChannelConfig::fromJson(ch.toJson());
    CHECK(chRt.dpId == 4 && chRt.name == "Bureau" && chRt.commandCode == "switch_4");

    // DeviceConfig full 22-field round-trip
    DeviceConfig d;
    d.id = "id-full";
    d.name = "Multiprise Salon";
    d.room = "Salon";
    d.type = DeviceType::PowerStrip;
    d.ip = "192.168.1.44";
    d.deviceId = "dev-full";
    d.localKey = "0123456789abcdef";
    d.protocolVersion = TuyaProtocolVersion::V3_4;
    d.channels = {ChannelConfig{1, "TV", "switch_1"}, ChannelConfig{2, "Box", "switch_2"}};
    d.shutterControlDp = 10;
    d.shutterPositionDp = 11;
    d.shutterCurrentPosDp = 12;
    d.shutterUseOnOff = true;
    d.shutterOpenValue = "up";
    d.shutterCloseValue = "down";
    d.shutterStopValue = "halt";
    d.shutterSupportsPosition = false;
    d.strategySynced = true;
    d.powerDp = 29;
    d.voltageDp = 30;
    d.currentDp = 28;
    d.countdownDp = 15;

    const DeviceConfig dRt = DeviceConfig::fromJson(d.toJson());
    CHECK(dRt.id == d.id && dRt.name == d.name && dRt.room == d.room && dRt.type == d.type);
    CHECK(dRt.ip == d.ip && dRt.deviceId == d.deviceId && dRt.localKey == d.localKey);
    CHECK(dRt.protocolVersion == d.protocolVersion && dRt.channels.size() == 2);
    CHECK(dRt.channels[1].name == "Box" && dRt.channels[1].dpId == 2);
    CHECK(dRt.shutterControlDp == 10 && dRt.shutterPositionDp == 11 && dRt.shutterCurrentPosDp == 12);
    CHECK(dRt.shutterUseOnOff == true && dRt.shutterOpenValue == "up" && dRt.shutterCloseValue == "down");
    CHECK(dRt.shutterStopValue == "halt" && dRt.shutterSupportsPosition == false && dRt.strategySynced == true);
    CHECK(dRt.powerDp == 29 && dRt.voltageDp == 30 && dRt.currentDp == 28 && dRt.countdownDp == 15);

    // DeviceConfig defaults on empty JSON object
    const DeviceConfig defDev = DeviceConfig::fromJson(QJsonObject{});
    CHECK(defDev.room == "Maison" && defDev.type == DeviceType::SmartPlug);
    CHECK(defDev.protocolVersion == TuyaProtocolVersion::V3_3 && defDev.shutterSupportsPosition == true);
    CHECK(defDev.powerDp == 19 && defDev.voltageDp == 20 && defDev.currentDp == 18 && defDev.countdownDp == 9);

    // resolveShutterDirection edge cases
    CHECK(d.resolveShutterDirection("  UP  ", ShutterDirection::Idle) == ShutterDirection::Opening);
    CHECK(d.resolveShutterDirection("on", ShutterDirection::Idle) == ShutterDirection::Opening);
    CHECK(d.resolveShutterDirection("DOWN", ShutterDirection::Idle) == ShutterDirection::Closing);
    CHECK(d.resolveShutterDirection("Off", ShutterDirection::Idle) == ShutterDirection::Closing);
    CHECK(d.resolveShutterDirection("HALT", ShutterDirection::Opening) == ShutterDirection::Idle);
    CHECK(d.resolveShutterDirection("stop", ShutterDirection::Closing) == ShutterDirection::Idle);
    CHECK(d.resolveShutterDirection("   ", ShutterDirection::Closing) == ShutterDirection::Closing);
    CHECK(d.resolveShutterDirection("weird", ShutterDirection::Opening) == ShutterDirection::Opening);

    // DeviceRuntimeState helpers
    DeviceRuntimeState rt;
    CHECK(!rt.isAnyOn() && rt.activeCount() == 0);
    rt.channelStates = {{1, false}, {2, true}, {3, true}};
    CHECK(rt.isAnyOn() && rt.activeCount() == 2);

    // SmartLifeTokenInfo validity & round-trip
    SmartLifeTokenInfo tok;
    CHECK(!tok.isValid());
    tok.accessToken = "acc";
    CHECK(!tok.isValid());
    tok.refreshToken = "ref";
    tok.endpoint = "https://apigw.iotbing.com";
    tok.uid = "u123";
    tok.expireTimeMs = 1700003600000LL;
    CHECK(tok.isValid());
    const SmartLifeTokenInfo tokRt = SmartLifeTokenInfo::fromJson(tok.toJson());
    CHECK(tokRt.isValid() && tokRt.uid == "u123" && tokRt.expireTimeMs == 1700003600000LL);
}

void testConfigStorageEdgeCases() {
    QTemporaryDir dir;
    CHECK(dir.isValid());
    const QString path = dir.filePath("nested/sub/config.json");
    ConfigStorage st(path);

    // Missing file returns safe defaults
    const auto missing = st.loadAll();
    CHECK(missing.localOnlyMode == true && missing.devices.isEmpty() && !missing.token.has_value());
    CHECK(st.loadDevices().isEmpty() && !st.loadSmartLifeToken().has_value() && st.loadLocalOnlyMode() == true);

    // Corrupt / non-object JSON falls back cleanly without crashing
    {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile f(path);
        CHECK(f.open(QIODevice::WriteOnly));
        f.write("{corrupt json!!!");
    }
    CHECK(st.loadAll().devices.isEmpty() && st.loadLocalOnlyMode() == true);

    {
        QFile f(path);
        CHECK(f.open(QIODevice::WriteOnly));
        f.write("[1,2,3]");
    }
    CHECK(st.loadAll().devices.isEmpty() && !st.loadSmartLifeToken().has_value());

    // Non-object entries in devices array and invalid token are safely ignored
    {
        QFile f(path);
        CHECK(f.open(QIODevice::WriteOnly));
        f.write(R"({
            "localOnlyMode": false,
            "smartLifeToken": {"accessToken":"onlyAccess"},
            "devices": ["bad", 123, {"id":"ok1","name":"OK","localKey":"1234567890abcdef"}]
        })");
    }
    const auto partial = st.loadAll();
    CHECK(partial.localOnlyMode == false);
    CHECK(!partial.token.has_value()); // missing refreshToken -> invalid
    CHECK(partial.devices.size() == 1 && partial.devices[0].id == "ok1");

    // Independent save calls preserve sibling keys
    SmartLifeTokenInfo tok{"https://ep", "u1", "acc1", "ref1", 9999999999999LL};
    st.saveSmartLifeToken(tok);
    st.saveLocalOnlyMode(true);
    const auto combined = st.loadAll();
    CHECK(combined.localOnlyMode == true);
    CHECK(combined.token.has_value() && combined.token->accessToken == "acc1");
    CHECK(combined.devices.size() == 1 && combined.devices[0].id == "ok1");

    // Clearing token removes key while keeping devices & localOnlyMode
    st.saveSmartLifeToken(std::nullopt);
    const auto afterClear = st.loadAll();
    CHECK(!afterClear.token.has_value() && afterClear.devices.size() == 1 && afterClear.localOnlyMode == true);
}

void testDeviceManagerPersistenceAndImport() {
    QTemporaryDir cfgDir;
    CHECK(cfgDir.isValid());
    ScopedXdgConfig xdg(cfgDir.path());

    {
        DeviceManager mgr(nullptr, /*startPaused=*/true);
        CHECK(mgr.localOnlyMode() == true);
        CHECK(!mgr.hasCloudToken());

        // Empty importSyncedDevices is a strict no-op (0 signals)
        int devSignals = 0;
        QObject::connect(&mgr, &DeviceManager::devicesChanged, [&]() { ++devSignals; });
        mgr.importSyncedDevices({});
        CHECK(devSignals == 0 && mgr.devices().isEmpty());

        // Device with missing/public IP in local-only mode starts Offline with clear error
        DeviceConfig noIpDev;
        noIpDev.id = "noip1";
        noIpDev.deviceId = "noip1";
        noIpDev.name = "Sans IP";
        noIpDev.ip = "8.8.8.8"; // public IP -> rejected as private LAN
        noIpDev.localKey = "1234567890abcdef";
        mgr.addOrUpdateDevice(noIpDev);
        CHECK(devSignals == 1);
        const auto st = mgr.stateFor("noip1");
        CHECK(st.connectionState == ConnectionState::Offline && !st.errorMessage.isEmpty());

        // Metadata-only update preserves device & updates name/room
        noIpDev.name = "Renommé";
        noIpDev.room = "Cuisine";
        mgr.addOrUpdateDevice(noIpDev);
        CHECK(mgr.findDevice("noip1")->name == "Renommé");
        CHECK(mgr.findDevice("noip1")->room == "Cuisine");

        // importSmartLifeDevices: category mapping, room/IP preservation, roller shutter channel clearing
        SmartLifeTokenInfo tok{"https://apigw.iotbing.com", "uid1", "acc1", "ref1", 1900000000000LL};
        SmartLifeImportedDevice shutter;
        shutter.id = "sh1";
        shutter.name = "Volet Salon";
        shutter.localKey = "1234567890abcdef";
        shutter.category = "cl";
        shutter.roomName = "Salon";
        shutter.channels = {ChannelConfig{1, "Ignored", "switch_1"}};
        shutter.lanIp = "192.168.1.77";

        SmartLifeImportedDevice strip;
        strip.id = "ps1";
        strip.name = "Multiprise";
        strip.localKey = "fedcba0987654321";
        strip.category = "cz";
        strip.roomName = "Bureau";
        strip.channels = {
            ChannelConfig{1, "C1", "switch_1"},
            ChannelConfig{2, "C2", "switch_2"},
            ChannelConfig{3, "C3", "switch_3"}
        };

        mgr.importSmartLifeDevices(tok, {shutter, strip});
        CHECK(mgr.hasCloudToken());
        const auto gotSh = mgr.findDevice("sh1");
        CHECK(gotSh.has_value() && gotSh->type == DeviceType::RollerShutter && gotSh->channels.isEmpty());
        CHECK(gotSh->ip == "192.168.1.77" && gotSh->room == "Salon");
        const auto gotPs = mgr.findDevice("ps1");
        CHECK(gotPs.has_value() && gotPs->type == DeviceType::PowerStrip && gotPs->channels.size() == 3);

        // Re-import preserves existing room & existing IP when new lanIp is empty
        SmartLifeImportedDevice shutterReimport = shutter;
        shutterReimport.roomName = "AutrePiece";
        shutterReimport.lanIp.clear();
        shutterReimport.name = "Volet Renommé";
        mgr.importSmartLifeDevices(tok, {shutterReimport});
        const auto gotSh2 = mgr.findDevice("sh1");
        CHECK(gotSh2.has_value() && gotSh2->name == "Volet Renommé");
        CHECK(gotSh2->room == "Salon" && gotSh2->ip == "192.168.1.77");

        // importTuyaCloudDevice
        ImportedTuyaDeviceInfo cloudDev;
        cloudDev.deviceId = "cloud1";
        cloudDev.name = "Inter Mur";
        cloudDev.localKey = "1234567890abcdef";
        cloudDev.category = "kg";
        cloudDev.channels = {ChannelConfig{1, "Principal", "switch_1"}};
        mgr.importTuyaCloudDevice(cloudDev);
        const auto gotCloud = mgr.findDevice("cloud1");
        CHECK(gotCloud.has_value() && gotCloud->type == DeviceType::WallSwitch && gotCloud->room == "Maison");

        // Control methods with missing/offline IDs must be safe no-ops (no crash)
        mgr.toggleChannel("missing", 1);
        mgr.toggleAllChannels("missing", false);
        mgr.setCountdown("missing", 60);
        mgr.controlShutter("missing", "open");
        mgr.setShutterPosition("missing", 150);
        mgr.refreshDevice("missing");

        // Toggle localOnlyMode & clearCloudToken
        mgr.setLocalOnlyMode(false);
        CHECK(!mgr.localOnlyMode());
        mgr.clearCloudToken();
        CHECK(!mgr.hasCloudToken());
    }

    // Reload from disk in a fresh DeviceManager instance
    {
        DeviceManager reloaded(nullptr, /*startPaused=*/true);
        CHECK(!reloaded.localOnlyMode());
        CHECK(!reloaded.hasCloudToken());
        CHECK(reloaded.devices().size() == 4);
        CHECK(reloaded.findDevice("sh1")->ip == "192.168.1.77");
        CHECK(reloaded.findDevice("cloud1")->type == DeviceType::WallSwitch);
    }
}

void testLocalClientV33TelemetryWrongDevIdAndBufferCap() {
    const QByteArray key("1234567890abcdef");
    QTcpServer server;
    CHECK(server.listen(QHostAddress::LocalHost, 0));

    enum class ReplyKind { TelemetryAndShutter, WrongDevId, OversizedGarbage };
    ReplyKind replyKind = ReplyKind::TelemetryAndShutter;

    QObject::connect(&server, &QTcpServer::newConnection, &server, [&]() {
        while (QTcpSocket* sock = server.nextPendingConnection()) {
            auto buf = std::make_shared<QByteArray>();
            QObject::connect(sock, &QTcpSocket::readyRead, sock, [sock, buf, key, &replyKind]() {
                buf->append(sock->readAll());
                while (auto frame = TuyaPacket::extractCompleteFrame(*buf)) {
                    const auto dec = TuyaPacket::decode(*frame, key, TuyaProtocolVersion::V3_3);
                    if (!dec) continue;
                    if (replyKind == ReplyKind::TelemetryAndShutter) {
                        const QByteArray json(
                            R"({"devId":"dev33","dps":{"1":true,"19":1455,"20":2318,"18":620,"9":300,"3":142,"2":50}})");
                        const QByteArray enc = TuyaCrypto::aesEcbEncrypt(json, key);
                        sock->write(buildCrcResponse(dec->seqNo, TuyaPacket::CMD_DP_QUERY, 0, enc));
                        sock->flush();
                    } else if (replyKind == ReplyKind::WrongDevId) {
                        const QByteArray json(R"({"devId":"OTHER_DEVICE","dps":{"1":false}})");
                        const QByteArray enc = TuyaCrypto::aesEcbEncrypt(json, key);
                        sock->write(buildCrcResponse(dec->seqNo, TuyaPacket::CMD_DP_QUERY, 0, enc));
                        sock->flush();
                    } else {
                        // Send > 65536 bytes of non-frame garbage followed by a valid response
                        sock->write(QByteArray(70000, 'X'));
                        sock->flush();
                    }
                }
            });
            QObject::connect(sock, &QTcpSocket::disconnected, sock, &QTcpSocket::deleteLater);
        }
    });

    DeviceConfig cfg;
    cfg.id = "dev33";
    cfg.deviceId = "dev33";
    cfg.ip = "127.0.0.1";
    cfg.localKey = QString::fromLatin1(key);
    cfg.protocolVersion = TuyaProtocolVersion::V3_3;
    cfg.channels = {ChannelConfig{1, "Prise", "switch_1"}};

    TuyaLocalClient client(cfg, nullptr, server.serverPort());
    int wrongIpCount = 0;
    QObject::connect(&client, &TuyaLocalClient::wrongIpOrKey, [&]() { ++wrongIpCount; });

    // Empty setDps is a no-op
    client.setDps({});
    CHECK(!client.hasActiveSocket());

    // 1. V3.3 query parses power/voltage/current/countdown/shutterPosition (clamped to 100)
    client.connectDevice();
    CHECK(waitUntil([&]() {
        return client.state().connectionState == ConnectionState::Connected && !client.hasActiveSocket();
    }));
    CHECK(client.state().channelStates.value(1) == true);
    CHECK(client.state().power.watts == 145.5);
    CHECK(client.state().power.voltage == 231.8);
    CHECK(client.state().power.currentMa == 620);
    CHECK(client.state().countdownSeconds.value(1) == 300);
    CHECK(client.state().shutterPosition == 100); // clamped from 142
    CHECK(wrongIpCount == 0);

    // 2. Wrong devId in response triggers wrongIpOrKey()
    replyKind = ReplyKind::WrongDevId;
    client.refresh();
    CHECK(waitUntil([&]() { return wrongIpCount >= 1; }));

    // 3. Oversized garbage (> 65536B) does not crash or hang; cleanly times out or disconnects
    client.disconnectDevice();
    replyKind = ReplyKind::OversizedGarbage;
    client.connectDevice();
    CHECK(waitUntil([&]() { return client.hasActiveSocket(); }, 500));
    client.disconnectDevice();
    CHECK(!client.hasActiveSocket());
}

} // namespace

int main(int argc, char* argv[]) {
    QCoreApplication app(argc, argv);
    testDeviceModelsSerializationAndHelpers();
    testConfigStorageEdgeCases();
    testDeviceManagerPersistenceAndImport();
    testLocalClientV33TelemetryWrongDevIdAndBufferCap();
    std::cout << "VoltLiteModelsStorageManagerTests passed (" << gChecksPassed << " checks)" << std::endl;
    return 0;
}
