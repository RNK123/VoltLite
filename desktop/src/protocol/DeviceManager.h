#pragma once

#include "data/ConfigStorage.h"
#include "model/DeviceModels.h"
#include "protocol/LanWakePinger.h"
#include "protocol/SmartLifeImporter.h"
#include "protocol/TuyaLanDiscovery.h"
#include "protocol/TuyaLocalClient.h"
#include <QHash>
#include <QObject>
#include <QSet>
#include <QTimer>
#include <functional>
#include <optional>

class DeviceManager : public QObject {
    Q_OBJECT
public:
    explicit DeviceManager(QObject* parent = nullptr, bool startPaused = false);
    ~DeviceManager() override;

    const QList<DeviceConfig>& devices() const { return m_devices; }
    DeviceRuntimeState stateFor(const QString& deviceId) const;
    int lastRttMs(const QString& deviceId) const;
    std::optional<DeviceConfig> findDevice(const QString& deviceId) const;

    bool localOnlyMode() const { return m_localOnlyMode; }
    bool hasCloudToken() const { return m_token.has_value(); }
    SmartLifeImporter* importer() const;

    void setLocalOnlyMode(bool enabled);
    void clearCloudToken();

    void addOrUpdateDevice(const DeviceConfig& config);
    void deleteDevice(const QString& deviceId);

    void toggleChannel(const QString& deviceId, int dpId);
    void toggleAllChannels(const QString& deviceId, bool turnOn);
    void setCountdown(const QString& deviceId, int seconds);
    void controlShutter(const QString& deviceId, const QString& action);
    void setShutterPosition(const QString& deviceId, int percent);
    void turnAllOff();
    void refreshDevice(const QString& deviceId);

    void importSmartLifeDevices(const SmartLifeTokenInfo& token, const QList<SmartLifeImportedDevice>& imported);
    void importTuyaCloudDevice(const ImportedTuyaDeviceInfo& info);
    void importSyncedDevices(const QList<DeviceConfig>& synced);
    QByteArray exportDevicesJson() const;
    void rescanAndHealAll();

    void startLanScan();
    void stopLanScan();
    void setPollingPaused(bool paused);
    bool isPollingPaused() const { return m_pollingPaused; }
    void setWindowActive(bool active);
    bool isWindowActive() const { return m_windowActive; }
    void preWarmDevice(const QString& deviceId, int durationMs = 3500);
    void preWarmAll(int durationMs = 3500);
    void releaseWarmSockets();
    void setKeepAlive(bool enabled);
    bool keepAlive() const { return m_wakePinger.isKeepAliveEnabled(); }

signals:
    void devicesChanged();
    void stateChanged(const QString& deviceId);
    void lanDeviceDiscovered(const DiscoveredTuyaDevice& device);
    void keepAliveChanged(bool enabled);

private:
    const DeviceConfig* findDevicePtr(const QString& deviceId) const;
    void rebuildDeviceIndex();
    void rebuildWakeTargets();
    void commitDeviceChanges();
    void reattachAllDevices();
    void upsertDeviceInMemory(const DeviceConfig& config);
    void dispatchDps(const QString& deviceId, const QMap<int, QJsonValue>& dps);
    void attachDevice(const DeviceConfig& config, bool deferConnect = false);
    void attachLocalClient(const DeviceConfig& config, bool deferConnect);
    void attachCloudPoller(const DeviceConfig& config);
    void onLocalClientStateChanged(const QString& id, const DeviceRuntimeState& st);
    void maybeAutoDetectNumericShutter(const QString& id, const DeviceRuntimeState& st);
    void detachDevice(const QString& deviceId);
    void resolveMissingLanIps();
    void healDeviceLanIp(const QString& deviceId);
    void flushPendingLanHeal();
    void withActiveCloudToken(std::function<void(SmartLifeTokenInfo)> onReady);
    void syncDeviceStrategies();
    void pollCloudIfNotLocal(const QString& deviceId);
    void pollCloudStatus(const QString& deviceId);
    void sendCloudCommands(const QString& deviceId, const QMap<int, QJsonValue>& dps);
    bool canUseLocalClient(TuyaLocalClient* c) const;
    void syncWakePingerActive();

    ConfigStorage m_storage;
    mutable SmartLifeImporter* m_importer = nullptr;
    TuyaLanDiscovery::UdpScanner* m_scanner = nullptr;
    LanWakePinger m_wakePinger;

    QList<DeviceConfig> m_devices;
    QHash<QString, int> m_deviceIndex;
    QHash<QString, DeviceRuntimeState> m_states;
    QHash<QString, TuyaLocalClient*> m_clients;
    QHash<QString, QTimer*> m_cloudTimers;
    QHash<QString, qint64> m_lastHealMs;
    QSet<QString> m_pendingHealIds;

    std::optional<SmartLifeTokenInfo> m_token;
    bool m_localOnlyMode = true;
    bool m_pollingPaused = false;
    bool m_windowActive = false;
    bool m_lanProbeInFlight = false;
};
