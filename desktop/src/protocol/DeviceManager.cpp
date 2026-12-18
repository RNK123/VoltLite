#include "protocol/DeviceManager.h"
#include "util/LanNetUtil.h"

#include <QDateTime>
#include <QElapsedTimer>
#include <QJsonDocument>
#include <algorithm>
#include <memory>

namespace {

constexpr int kFocusPreWarmMs = 2500;
constexpr int kMinLocalKeyLength = 16;
constexpr int kCloudPollIntervalMs = 6000;
constexpr int kCloudInitialDelayWithLocalMs = 1800;
constexpr int kCloudInitialDelayNoLocalMs = 10;
constexpr qint64 kHealCooldownMs = 15000;
constexpr int kMaxCloudLatencyMs = 9999;

QString mapShutterAction(const DeviceConfig& cfg, const QString& action) {
    if (action == QLatin1StringView("open")) {
        return (cfg.shutterUseOnOff && cfg.shutterOpenValue == QLatin1StringView("open"))
                   ? QStringLiteral("on")
                   : cfg.shutterOpenValue;
    }
    if (action == QLatin1StringView("close")) {
        return (cfg.shutterUseOnOff && cfg.shutterCloseValue == QLatin1StringView("close"))
                   ? QStringLiteral("off")
                   : cfg.shutterCloseValue;
    }
    if (action == QLatin1StringView("stop")) {
        return cfg.shutterStopValue;
    }
    return action;
}

DeviceConfig buildImportedConfig(const DeviceConfig* existing, const QString& id, const QString& name,
                                 const QString& localKey, const QString& category,
                                 const QList<ChannelConfig>& channels, const QString& roomName,
                                 const QString& lanIp) {
    QList<int> chIds;
    chIds.reserve(channels.size());
    for (const auto& c : channels) chIds.append(c.dpId);
    const DeviceType type = SmartLifeImporter::mapCategoryToDeviceType(category, chIds);

    DeviceConfig cfg = existing ? *existing : DeviceConfig{};
    cfg.id = id;
    cfg.deviceId = id;
    cfg.name = name;
    cfg.localKey = localKey;
    cfg.type = type;
    if (!roomName.isEmpty()) {
        cfg.room = (existing && !existing->room.isEmpty()) ? existing->room : roomName;
    } else if (cfg.room.isEmpty()) {
        cfg.room = QStringLiteral("Maison");
    }
    if (!lanIp.isEmpty()) cfg.ip = lanIp;
    cfg.channels = (type == DeviceType::RollerShutter) ? QList<ChannelConfig>{} : channels;
    return cfg;
}

void applyCloudStatus(const DeviceConfig& cfg, const QMap<QString, QJsonValue>& statusMap,
                      int latencyMs, DeviceRuntimeState& st) {
    st.connectionState = ConnectionState::Cloud;
    st.latencyMs = latencyMs;
    st.errorMessage.clear();

    for (const auto& ch : cfg.channels) {
        QJsonValue v = statusMap.value(ch.commandCode);
        if (v.isUndefined()) v = statusMap.value(QStringLiteral("switch_%1").arg(ch.dpId));
        if (v.isUndefined() && ch.dpId == 1) {
            v = statusMap.contains(QStringLiteral("switch"))
                    ? statusMap.value(QStringLiteral("switch"))
                    : statusMap.value(QStringLiteral("switch_led"));
        }
        if (v.isBool()) st.channelStates.insert(ch.dpId, v.toBool());
    }
    if (const auto it = statusMap.constFind(QStringLiteral("cur_power")); it != statusMap.constEnd()) {
        st.power.recordWatts(it.value().toInt() / 10.0);
    }
    if (const auto it = statusMap.constFind(QStringLiteral("cur_voltage")); it != statusMap.constEnd()) {
        st.power.voltage = it.value().toInt() / 10.0;
    }
    if (const auto it = statusMap.constFind(QStringLiteral("cur_current")); it != statusMap.constEnd()) {
        st.power.currentMa = it.value().toInt();
    }
    if (const auto it = statusMap.constFind(QStringLiteral("control")); it != statusMap.constEnd()) {
        st.shutterMoving = cfg.resolveShutterDirection(it.value().toString(), st.shutterMoving);
    }
}

QList<QPair<QString, QJsonValue>> mapDpsToCloudCommands(const DeviceConfig& cfg, const QMap<int, QJsonValue>& dps) {
    QList<QPair<QString, QJsonValue>> cmds;
    cmds.reserve(dps.size());
    for (auto it = dps.constBegin(); it != dps.constEnd(); ++it) {
        if (cfg.type == DeviceType::RollerShutter) {
            if (it.key() == cfg.shutterControlDp) {
                const QString raw = it.value().toString();
                QString cloudVal = raw;
                if (raw == cfg.shutterOpenValue) cloudVal = QStringLiteral("open");
                else if (raw == cfg.shutterCloseValue) cloudVal = QStringLiteral("close");
                else if (raw == cfg.shutterStopValue) cloudVal = QStringLiteral("stop");
                cmds.append({QStringLiteral("control"), QJsonValue(cloudVal)});
            } else if (it.key() == cfg.shutterPositionDp) {
                cmds.append({QStringLiteral("percent_control"), it.value()});
            }
        } else if (it.key() == cfg.countdownDp) {
            cmds.append({QStringLiteral("countdown_1"), it.value()});
        } else {
            QString code = QStringLiteral("switch_%1").arg(it.key());
            for (const auto& ch : cfg.channels) {
                if (ch.dpId == it.key()) { code = ch.commandCode; break; }
            }
            cmds.append({code, it.value()});
        }
    }
    return cmds;
}

} // namespace

DeviceManager::DeviceManager(QObject* parent, bool startPaused)
    : QObject(parent), m_pollingPaused(startPaused) {
    ConfigStorage::LoadedConfig loaded = m_storage.loadAll();
    m_localOnlyMode = loaded.localOnlyMode;
    m_token = std::move(loaded.token);
    m_devices = std::move(loaded.devices);
    rebuildDeviceIndex();
    rebuildWakeTargets();

    for (const auto& d : m_devices) {
        attachDevice(d, /*deferConnect=*/true);
    }

    // Defer initial network bursts off the constructor so first frame paints immediately
    // and --minimized (even when pausing right after ctor) opens zero sockets.
    QTimer::singleShot(0, this, [this]() {
        if (m_pollingPaused) return;
        for (auto* c : m_clients) {
            if (c) c->connectDevice();
        }
        resolveMissingLanIps();
        if (!m_localOnlyMode) syncDeviceStrategies();
        syncWakePingerActive();
        if (m_windowActive) {
            m_wakePinger.triggerWakeBurst();
            preWarmAll(kFocusPreWarmMs);
        }
    });
}

DeviceManager::~DeviceManager() = default;

SmartLifeImporter* DeviceManager::importer() const {
    if (!m_importer) {
        m_importer = new SmartLifeImporter(const_cast<DeviceManager*>(this));
    }
    return m_importer;
}

const DeviceConfig* DeviceManager::findDevicePtr(const QString& deviceId) const {
    const auto it = m_deviceIndex.constFind(deviceId);
    if (it == m_deviceIndex.constEnd()) return nullptr;
    const int idx = it.value();
    return (idx >= 0 && idx < m_devices.size()) ? &m_devices[idx] : nullptr;
}

void DeviceManager::rebuildDeviceIndex() {
    m_deviceIndex.clear();
    m_deviceIndex.reserve(m_devices.size());
    for (int i = 0; i < m_devices.size(); ++i) {
        m_deviceIndex.insert(m_devices[i].id, i);
    }
}

void DeviceManager::rebuildWakeTargets() {
    QList<QHostAddress> targets;
    targets.reserve(m_devices.size());
    for (const auto& d : m_devices) {
        if (!LanNetUtil::isPrivateLanIp(d.ip)) continue;
        QHostAddress addr;
        if (addr.setAddress(d.ip.trimmed()) && addr.protocol() == QAbstractSocket::IPv4Protocol &&
            !targets.contains(addr)) {
            targets.append(addr);
        }
    }
    m_wakePinger.setTargets(std::move(targets));
}

void DeviceManager::commitDeviceChanges() {
    rebuildWakeTargets();
    m_storage.saveDevices(m_devices);
    syncWakePingerActive();
    emit devicesChanged();
}

void DeviceManager::reattachAllDevices() {
    const auto copy = m_devices;
    for (const auto& d : copy) {
        detachDevice(d.id);
        attachDevice(d);
    }
    syncWakePingerActive();
}

void DeviceManager::syncWakePingerActive() {
    m_wakePinger.setActive(!m_pollingPaused && m_windowActive);
}

DeviceRuntimeState DeviceManager::stateFor(const QString& deviceId) const {
    return m_states.value(deviceId);
}

int DeviceManager::lastRttMs(const QString& deviceId) const {
    const auto it = m_states.constFind(deviceId);
    return (it != m_states.constEnd()) ? it.value().latencyMs : -1;
}

std::optional<DeviceConfig> DeviceManager::findDevice(const QString& deviceId) const {
    if (const DeviceConfig* d = findDevicePtr(deviceId)) return *d;
    return std::nullopt;
}

void DeviceManager::setLocalOnlyMode(bool enabled) {
    if (m_localOnlyMode == enabled) return;
    m_localOnlyMode = enabled;
    m_storage.saveLocalOnlyMode(enabled);
    reattachAllDevices();
    if (!enabled) syncDeviceStrategies();
}

void DeviceManager::clearCloudToken() {
    if (!m_token.has_value()) return;
    m_token.reset();
    m_storage.saveSmartLifeToken(std::nullopt);
    reattachAllDevices();
}

void DeviceManager::upsertDeviceInMemory(const DeviceConfig& config) {
    const auto it = m_deviceIndex.constFind(config.id);
    bool shouldReconnect = true;
    if (it != m_deviceIndex.constEnd()) {
        const DeviceConfig& ex = m_devices[it.value()];
        shouldReconnect = (ex.ip != config.ip || ex.deviceId != config.deviceId ||
                           ex.localKey != config.localKey || ex.protocolVersion != config.protocolVersion ||
                           ex.type != config.type || ex.channels.size() != config.channels.size());
        m_devices[it.value()] = config;
    } else {
        m_deviceIndex.insert(config.id, static_cast<int>(m_devices.size()));
        m_devices.append(config);
    }
    if (shouldReconnect) {
        detachDevice(config.id);
        attachDevice(config);
    } else if (auto* c = m_clients.value(config.id, nullptr)) {
        c->updateConfig(config);
    }
}

void DeviceManager::addOrUpdateDevice(const DeviceConfig& config) {
    upsertDeviceInMemory(config);
    commitDeviceChanges();
}

void DeviceManager::deleteDevice(const QString& deviceId) {
    detachDevice(deviceId);
    if (const auto it = m_deviceIndex.constFind(deviceId); it != m_deviceIndex.constEnd()) {
        m_devices.removeAt(it.value());
        rebuildDeviceIndex();
    }
    m_states.remove(deviceId);
    m_lastHealMs.remove(deviceId);
    m_pendingHealIds.remove(deviceId);
    commitDeviceChanges();
}

void DeviceManager::attachDevice(const DeviceConfig& config, bool deferConnect) {
    DeviceRuntimeState initSt;
    initSt.connectionState = ConnectionState::Connecting;
    for (const auto& ch : config.channels) initSt.channelStates.insert(ch.dpId, false);
    m_states.insert(config.id, initSt);

    if (LanNetUtil::isPrivateLanIp(config.ip) && config.localKey.size() >= kMinLocalKeyLength) {
        attachLocalClient(config, deferConnect);
    } else if (m_localOnlyMode) {
        initSt.connectionState = ConnectionState::Offline;
        initSt.errorMessage = QStringLiteral("IP locale introuvable (mode 100 % local)");
        m_states.insert(config.id, initSt);
    }

    if (!m_localOnlyMode && m_token.has_value()) {
        attachCloudPoller(config);
    }
}

void DeviceManager::attachLocalClient(const DeviceConfig& config, bool deferConnect) {
    auto* client = new TuyaLocalClient(config, this);
    m_clients.insert(config.id, client);
    connect(client, &TuyaLocalClient::stateChanged, this, [this, id = config.id](const DeviceRuntimeState& st) {
        onLocalClientStateChanged(id, st);
    });
    connect(client, &TuyaLocalClient::wrongIpOrKey, this, [this, id = config.id]() {
        healDeviceLanIp(id);
    });
    client->setPollingPaused(m_pollingPaused);
    if (!deferConnect) client->connectDevice();
}

void DeviceManager::onLocalClientStateChanged(const QString& id, const DeviceRuntimeState& st) {
    const auto curIt = m_states.constFind(id);
    const bool isCloud = (curIt != m_states.constEnd() && curIt.value().connectionState == ConnectionState::Cloud);
    if (st.connectionState == ConnectionState::Connected || !isCloud) {
        m_states.insert(id, st);
        emit stateChanged(id);
    }
    maybeAutoDetectNumericShutter(id, st);
}

void DeviceManager::maybeAutoDetectNumericShutter(const QString& id, const DeviceRuntimeState& st) {
    const DeviceConfig* cfg = findDevicePtr(id);
    if (!cfg || cfg->type != DeviceType::RollerShutter || st.dps.isEmpty()) return;
    if (cfg->strategySynced && cfg->shutterOpenValue == QLatin1StringView("1")) return;

    const QString ctrlVal = st.dps.value(cfg->shutterControlDp).toString();
    if (ctrlVal != QLatin1StringView("1") && ctrlVal != QLatin1StringView("2") &&
        ctrlVal != QLatin1StringView("3")) {
        return;
    }

    DeviceConfig updated = *cfg;
    updated.shutterOpenValue = QStringLiteral("1");
    updated.shutterCloseValue = QStringLiteral("2");
    updated.shutterStopValue = QStringLiteral("3");
    updated.shutterUseOnOff = false;
    updated.shutterSupportsPosition = st.dps.contains(cfg->shutterPositionDp) ||
                                      st.dps.contains(cfg->shutterCurrentPosDp);
    updated.strategySynced = true;
    addOrUpdateDevice(updated);
}

void DeviceManager::attachCloudPoller(const DeviceConfig& config) {
    auto* timer = new QTimer(this);
    timer->setInterval(kCloudPollIntervalMs);
    timer->setTimerType(Qt::CoarseTimer);
    m_cloudTimers.insert(config.id, timer);
    connect(timer, &QTimer::timeout, this, [this, id = config.id]() { pollCloudIfNotLocal(id); });

    if (!m_pollingPaused) {
        timer->start();
        const int delayMs = m_clients.contains(config.id) ? kCloudInitialDelayWithLocalMs : kCloudInitialDelayNoLocalMs;
        QTimer::singleShot(delayMs, this, [this, id = config.id]() {
            if (!m_pollingPaused) pollCloudIfNotLocal(id);
        });
    }
}

void DeviceManager::pollCloudIfNotLocal(const QString& deviceId) {
    auto* c = m_clients.value(deviceId, nullptr);
    if (!c || c->state().connectionState != ConnectionState::Connected) {
        pollCloudStatus(deviceId);
    }
}

void DeviceManager::detachDevice(const QString& deviceId) {
    if (auto* t = m_cloudTimers.take(deviceId)) {
        t->stop();
        t->deleteLater();
    }
    if (auto* c = m_clients.take(deviceId)) {
        c->disconnectDevice();
        c->deleteLater();
    }
}

bool DeviceManager::canUseLocalClient(TuyaLocalClient* c) const {
    return c && (c->state().connectionState == ConnectionState::Connected || m_localOnlyMode || !m_token.has_value());
}

void DeviceManager::dispatchDps(const QString& deviceId, const QMap<int, QJsonValue>& dps) {
    if (auto* c = m_clients.value(deviceId, nullptr); canUseLocalClient(c)) {
        c->setDps(dps);
    } else if (!m_localOnlyMode && m_token.has_value()) {
        sendCloudCommands(deviceId, dps);
    }
}

void DeviceManager::setPollingPaused(bool paused) {
    if (m_pollingPaused == paused) return;
    m_pollingPaused = paused;
    if (paused) {
        m_windowActive = false;
        m_wakePinger.stopAll();
    } else {
        syncWakePingerActive();
    }

    for (auto* c : m_clients) {
        if (!c) continue;
        c->setPollingPaused(paused);
        if (!paused && !c->isActive()) {
            c->connectDevice();
        }
    }
    for (auto* t : m_cloudTimers) {
        if (!t) continue;
        if (paused) t->stop();
        else t->start();
    }
    if (!paused) {
        resolveMissingLanIps();
        if (!m_localOnlyMode) syncDeviceStrategies();
    }
}

void DeviceManager::setWindowActive(bool active) {
    if (m_windowActive == active) return;
    m_windowActive = active;
    syncWakePingerActive();
    if (!active) {
        releaseWarmSockets();
    } else if (!m_pollingPaused) {
        m_wakePinger.triggerWakeBurst();
        preWarmAll(kFocusPreWarmMs);
    }
}

void DeviceManager::preWarmDevice(const QString& deviceId, int durationMs) {
    if (m_pollingPaused) return;
    if (auto* c = m_clients.value(deviceId, nullptr)) c->preWarm(durationMs);
}

void DeviceManager::preWarmAll(int durationMs) {
    if (m_pollingPaused) return;
    for (const auto& d : m_devices) {
        if (auto* c = m_clients.value(d.id, nullptr)) c->preWarm(durationMs);
    }
}

void DeviceManager::releaseWarmSockets() {
    for (auto* c : m_clients) {
        if (c) c->releaseWarmSocket();
    }
}

void DeviceManager::toggleChannel(const QString& deviceId, int dpId) {
    const auto stIt = m_states.constFind(deviceId);
    const bool cur = (stIt != m_states.constEnd()) ? stIt.value().channelStates.value(dpId, false) : false;
    dispatchDps(deviceId, {{dpId, QJsonValue(!cur)}});
}

void DeviceManager::toggleAllChannels(const QString& deviceId, bool turnOn) {
    const DeviceConfig* cfg = findDevicePtr(deviceId);
    if (!cfg) return;
    QMap<int, QJsonValue> dps;
    for (const auto& ch : cfg->channels) dps.insert(ch.dpId, QJsonValue(turnOn));
    dispatchDps(deviceId, dps);
}

void DeviceManager::setCountdown(const QString& deviceId, int seconds) {
    const DeviceConfig* cfg = findDevicePtr(deviceId);
    if (!cfg) return;
    dispatchDps(deviceId, {{cfg->countdownDp, QJsonValue(seconds)}});
}

void DeviceManager::controlShutter(const QString& deviceId, const QString& action) {
    const DeviceConfig* cfg = findDevicePtr(deviceId);
    if (!cfg) return;
    dispatchDps(deviceId, {{cfg->shutterControlDp, QJsonValue(mapShutterAction(*cfg, action))}});
}

void DeviceManager::setShutterPosition(const QString& deviceId, int percent) {
    const DeviceConfig* cfg = findDevicePtr(deviceId);
    if (!cfg) return;
    dispatchDps(deviceId, {{cfg->shutterPositionDp, QJsonValue(qBound(0, percent, 100))}});
}

void DeviceManager::turnAllOff() {
    for (const auto& d : m_devices) {
        if (!d.channels.isEmpty()) toggleAllChannels(d.id, false);
    }
}

void DeviceManager::refreshDevice(const QString& deviceId) {
    if (auto* c = m_clients.value(deviceId, nullptr); c && c->state().connectionState == ConnectionState::Connected) {
        c->refresh();
    } else if (!m_localOnlyMode && m_token.has_value()) {
        pollCloudStatus(deviceId);
    }
    if (const DeviceConfig* cfg = findDevicePtr(deviceId); cfg && !LanNetUtil::isPrivateLanIp(cfg->ip)) {
        healDeviceLanIp(cfg->id);
    }
}

void DeviceManager::importSmartLifeDevices(const SmartLifeTokenInfo& token, const QList<SmartLifeImportedDevice>& imported) {
    m_token = token;
    m_storage.saveSmartLifeToken(token);
    for (const auto& item : imported) {
        upsertDeviceInMemory(buildImportedConfig(findDevicePtr(item.id), item.id, item.name, item.localKey,
                                                 item.category, item.channels, item.roomName, item.lanIp));
    }
    commitDeviceChanges();
    resolveMissingLanIps();
    if (!m_localOnlyMode) syncDeviceStrategies();
}

void DeviceManager::importTuyaCloudDevice(const ImportedTuyaDeviceInfo& info) {
    addOrUpdateDevice(buildImportedConfig(findDevicePtr(info.deviceId), info.deviceId, info.name, info.localKey,
                                          info.category, info.channels, {}, {}));
    resolveMissingLanIps();
}

void DeviceManager::importSyncedDevices(const QList<DeviceConfig>& synced) {
    if (synced.isEmpty()) return;
    for (const auto& d : synced) upsertDeviceInMemory(d);
    commitDeviceChanges();
    resolveMissingLanIps();
}

QByteArray DeviceManager::exportDevicesJson() const {
    QJsonArray arr;
    for (const auto& d : m_devices) arr.append(d.toJson());
    return QJsonDocument(QJsonObject{{QStringLiteral("devices"), arr}}).toJson(QJsonDocument::Indented);
}

void DeviceManager::rescanAndHealAll() {
    m_lastHealMs.clear();
    for (const auto& d : m_devices) {
        if (d.localKey.size() >= kMinLocalKeyLength) m_pendingHealIds.insert(d.id);
    }
    flushPendingLanHeal();
}

void DeviceManager::resolveMissingLanIps() {
    if (m_pollingPaused) return;
    bool queued = false;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    for (const auto& d : m_devices) {
        if (!LanNetUtil::isPrivateLanIp(d.ip) && d.localKey.size() >= kMinLocalKeyLength &&
            now - m_lastHealMs.value(d.id, 0) >= kHealCooldownMs) {
            m_lastHealMs.insert(d.id, now);
            m_pendingHealIds.insert(d.id);
            queued = true;
        }
    }
    if (queued) flushPendingLanHeal();
}

void DeviceManager::healDeviceLanIp(const QString& deviceId) {
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (now - m_lastHealMs.value(deviceId, 0) < kHealCooldownMs) return;
    const DeviceConfig* cfg = findDevicePtr(deviceId);
    if (!cfg || cfg->localKey.size() < kMinLocalKeyLength) return;
    m_lastHealMs.insert(deviceId, now);
    m_pendingHealIds.insert(deviceId);
    flushPendingLanHeal();
}

void DeviceManager::flushPendingLanHeal() {
    if (m_lanProbeInFlight || m_pendingHealIds.isEmpty()) return;
    const QList<QString> targetIds = m_pendingHealIds.values();
    m_pendingHealIds.clear();
    m_lanProbeInFlight = true;

    TuyaLanDiscovery::probeLanPort6668(this, [this, targetIds](QStringList hosts) {
        m_lanProbeInFlight = false;
        for (const QString& id : targetIds) {
            const DeviceConfig* cur = findDevicePtr(id);
            if (!cur || cur->localKey.size() < kMinLocalKeyLength) continue;
            const QString devId = cur->deviceId;
            const QString localKey = cur->localKey;
            for (const QString& ip : hosts) {
                TuyaLanDiscovery::verifyDeviceAtIp(this, ip, devId, localKey,
                                                   [this, id, ip](std::optional<TuyaProtocolVersion> ver) {
                    if (!ver.has_value()) return;
                    const DeviceConfig* latest = findDevicePtr(id);
                    if (!latest || (latest->ip == ip && latest->protocolVersion == *ver)) return;
                    DeviceConfig updated = *latest;
                    updated.ip = ip;
                    updated.protocolVersion = *ver;
                    addOrUpdateDevice(updated);
                });
            }
        }
        if (!m_pendingHealIds.isEmpty()) flushPendingLanHeal();
    });
}

void DeviceManager::withActiveCloudToken(std::function<void(SmartLifeTokenInfo)> onReady) {
    if (!m_token.has_value()) return;
    importer()->refreshTokenIfNeeded(*m_token, [this](SmartLifeTokenInfo updated) {
        m_token = updated;
        m_storage.saveSmartLifeToken(updated);
    }, std::move(onReady));
}

void DeviceManager::syncDeviceStrategies() {
    if (!m_token.has_value()) return;
    const bool anyNeeded = std::any_of(m_devices.cbegin(), m_devices.cend(), [](const DeviceConfig& d) {
        return d.type == DeviceType::RollerShutter && !d.strategySynced;
    });
    if (!anyNeeded) return;

    withActiveCloudToken([this](SmartLifeTokenInfo activeToken) {
        for (const auto& d : m_devices) {
            if (d.type != DeviceType::RollerShutter || d.strategySynced) continue;
            importer()->fetchLocalStrategy(activeToken, d.deviceId,
                                           [this, id = d.id](bool ok, const DeviceLocalStrategy& st, const QString&) {
                if (!ok) return;
                const DeviceConfig* latest = findDevicePtr(id);
                if (!latest) return;
                DeviceConfig updated = *latest;
                updated.shutterControlDp = st.shutterControlDp;
                updated.shutterOpenValue = st.shutterOpenValue;
                updated.shutterCloseValue = st.shutterCloseValue;
                updated.shutterStopValue = st.shutterStopValue;
                updated.shutterSupportsPosition = st.shutterSupportsPosition;
                updated.strategySynced = true;
                addOrUpdateDevice(updated);
            });
        }
    });
}

void DeviceManager::pollCloudStatus(const QString& deviceId) {
    withActiveCloudToken([this, deviceId](SmartLifeTokenInfo activeToken) {
        auto timer = std::make_shared<QElapsedTimer>();
        timer->start();
        importer()->fetchDeviceStatus(activeToken, deviceId,
                                      [this, deviceId, timer](bool ok, const QMap<QString, QJsonValue>& statusMap,
                                                              const QString& err) {
            if (!ok) {
                auto st = m_states.value(deviceId);
                if (st.connectionState != ConnectionState::Connected) {
                    st.connectionState = ConnectionState::Offline;
                    st.errorMessage = err;
                    m_states.insert(deviceId, st);
                    emit stateChanged(deviceId);
                }
                return;
            }
            const DeviceConfig* cfg = findDevicePtr(deviceId);
            if (!cfg) return;
            DeviceRuntimeState st = m_states.value(deviceId);
            const int rtt = qBound(1, static_cast<int>(timer->elapsed()), kMaxCloudLatencyMs);
            applyCloudStatus(*cfg, statusMap, rtt, st);
            m_states.insert(deviceId, st);
            emit stateChanged(deviceId);
        });
    });
}

void DeviceManager::sendCloudCommands(const QString& deviceId, const QMap<int, QJsonValue>& dps) {
    if (!m_token.has_value()) return;
    const DeviceConfig* cfg = findDevicePtr(deviceId);
    if (!cfg) return;
    const auto cmds = mapDpsToCloudCommands(*cfg, dps);
    if (cmds.isEmpty()) return;

    withActiveCloudToken([this, deviceId, cmds](SmartLifeTokenInfo activeToken) {
        auto timer = std::make_shared<QElapsedTimer>();
        timer->start();
        importer()->sendDeviceCommands(activeToken, deviceId, cmds, [this, deviceId, timer](bool ok, const QString& err) {
            auto st = m_states.value(deviceId);
            if (ok) {
                st.connectionState = ConnectionState::Cloud;
                st.latencyMs = qBound(1, static_cast<int>(timer->elapsed()), kMaxCloudLatencyMs);
                st.errorMessage.clear();
            } else {
                st.errorMessage = err;
            }
            m_states.insert(deviceId, st);
            emit stateChanged(deviceId);
        });
    });
}

void DeviceManager::startLanScan() {
    if (!m_scanner) {
        m_scanner = new TuyaLanDiscovery::UdpScanner(this);
        connect(m_scanner, &TuyaLanDiscovery::UdpScanner::deviceDiscovered,
                this, &DeviceManager::lanDeviceDiscovered);
    }
    m_scanner->start();
}

void DeviceManager::stopLanScan() {
    if (m_scanner) m_scanner->stop();
}

void DeviceManager::setKeepAlive(bool enabled) {
    if (m_wakePinger.isKeepAliveEnabled() == enabled) return;
    m_wakePinger.setKeepAliveEnabled(enabled);
    emit keepAliveChanged(enabled);
}
