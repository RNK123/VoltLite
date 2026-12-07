#pragma once

#include "ui/DeviceViews.h"
#include <QByteArray>
#include <QHash>
#include <QMainWindow>
#include <QSettings>
#include <QString>
#include <optional>

class DeviceManager;
class FastActionButton;
class QAction;
class QLabel;
class QMenu;
class QPushButton;
class QStackedWidget;
class QSystemTrayIcon;
class QVBoxLayout;

class MainWindow : public QMainWindow, private VoltUi::DeviceViewHost {
    Q_OBJECT
public:
    explicit MainWindow(DeviceManager* manager, bool startMinimized = false, QWidget* parent = nullptr);
    void bringToFront();

protected:
    void closeEvent(QCloseEvent* event) override;
    void showEvent(QShowEvent* event) override;
    void hideEvent(QHideEvent* event) override;
    void changeEvent(QEvent* event) override;
    void keyPressEvent(QKeyEvent* event) override;

private:
    // VoltUi::DeviceViewHost
    void openAddDialog(const std::optional<DeviceConfig>& existing = std::nullopt) override;
    void openDeviceDetail(const QString& deviceId) override;
    void closeDeviceDetail() override;
    void selectRoom(const QString& room) override;
    void refreshDevice(const QString& deviceId) override;
    void editDevice(const QString& deviceId) override;
    void confirmDeleteDevice(const QString& deviceId, const QString& name) override;
    void preWarmHover(const QString& deviceId) override;
    void preWarmActive(const QString& deviceId) override;
    void triggerShutter(const QString& deviceId, const QString& cmd, FastActionButton* sourceBtn = nullptr) override;
    void triggerToggleChannel(const QString& deviceId, int dpId, FastActionButton* sourceBtn = nullptr) override;
    void triggerToggleAllChannels(const QString& deviceId, bool turnOn, FastActionButton* sourceBtn = nullptr) override;
    void setCountdown(const QString& deviceId, int seconds) override;
    void setShutterPosition(const QString& deviceId, int percent) override;

    void ensureStyleApplied();
    void ensureUiBuilt();
    bool isEffectivelyHidden() const;
    void saveGeometryIfChanged();
    void pauseAndRelease();
    void flushDirtyViews();

    void onDevicesChanged();
    void onStateChanged(const QString& deviceId);
    void syncVisibleStates();

    QString computeHomeSignature() const;
    QString computeTraySignature() const;
    static QString computeDetailSignature(const DeviceConfig& cfg);

    void rebuildHome();
    void updateCardInPlace(const QString& deviceId);
    void rebuildDetail();
    void updateDetailInPlace(const QString& deviceId);
    void updateHeaderSubtitle();

    void setKeepAliveEnabled(bool enabled, bool persist);
    void syncKeepAliveControls(bool enabled);

    void showPrivacyDialog();
    void showSyncDialog();

    void setupTrayIcon();
    void syncTrayMenuIfNeeded();

    DeviceManager* m_manager = nullptr;
    QSettings m_settings{QStringLiteral("VoltLite"), QStringLiteral("VoltLiteDesktop")};
    QByteArray m_lastSavedGeometry;

    VoltUi::DetailHandles m_detailHandles;
    QHash<QString, VoltUi::CardHandles> m_cardHandles;

    QLabel* m_subtitleLabel = nullptr;
    QPushButton* m_allOffBtn = nullptr;
    QPushButton* m_keepAliveBtn = nullptr;
    QPushButton* m_privacyBtn = nullptr;
    QStackedWidget* m_stack = nullptr;

    QWidget* m_homeContainer = nullptr;
    QVBoxLayout* m_homeLayout = nullptr;
    QWidget* m_detailContainer = nullptr;
    QVBoxLayout* m_detailLayout = nullptr;

    QString m_selectedRoom;
    QString m_currentDetailId;
    QString m_lastHomeSignature;
    QString m_lastTraySignature;

    QSystemTrayIcon* m_tray = nullptr;
    QMenu* m_trayMenu = nullptr;
    QAction* m_trayKeepAliveAction = nullptr;

    bool m_uiBuilt = false;
    bool m_homeDirty = true;
    bool m_detailDirty = false;
    bool m_stateDirtyWhileHidden = false;
    bool m_trayMenuDirty = true;
    bool m_trayActionTriggered = false;
    bool m_keepAlive = false;
};
