#include "ui/MainWindow.h"
#include "protocol/DeviceManager.h"
#include "ui/AddDeviceDialog.h"
#include "ui/CustomWidgets.h"
#include "ui/Theme.h"
#include "ui/UiHelpers.h"
#include "ui/VoltDialogs.h"

#include <QAction>
#include <QApplication>
#include <QCloseEvent>
#include <QHBoxLayout>
#include <QHideEvent>
#include <QIcon>
#include <QKeyEvent>
#include <QLabel>
#include <QMenu>
#include <QMessageBox>
#include <QPushButton>
#include <QScrollArea>
#include <QShortcut>
#include <QShowEvent>
#include <QSignalBlocker>
#include <QStackedWidget>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QVBoxLayout>

namespace {

constexpr int kPageHome = 0;
constexpr int kPageDetail = 1;
constexpr int kDefaultWindowWidth = 860;
constexpr int kDefaultWindowHeight = 600;
constexpr int kMinWindowWidth = 460;
constexpr int kMinWindowHeight = 480;

QScrollArea* makeScrollPage(int spacing, QWidget*& outContainer, QVBoxLayout*& outLayout) {
    auto* scroll = new QScrollArea;
    scroll->setWidgetResizable(true);
    scroll->viewport()->setObjectName(QStringLiteral("ScrollContent"));
    outContainer = new QWidget;
    outContainer->setObjectName(QStringLiteral("ScrollContent"));
    outLayout = new QVBoxLayout(outContainer);
    outLayout->setContentsMargins(0, 4, 4, 8);
    outLayout->setSpacing(spacing);
    scroll->setWidget(outContainer);
    return scroll;
}

} // namespace

MainWindow::MainWindow(DeviceManager* manager, bool startMinimized, QWidget* parent)
    : QMainWindow(parent), m_manager(manager) {
    m_keepAlive = m_settings.value(QStringLiteral("keepAlive"), false).toBool();
    m_manager->setKeepAlive(m_keepAlive);

    connect(m_manager, &DeviceManager::devicesChanged, this, &MainWindow::onDevicesChanged);
    connect(m_manager, &DeviceManager::stateChanged, this, &MainWindow::onStateChanged);
    connect(m_manager, &DeviceManager::keepAliveChanged, this, [this](bool enabled) {
        m_keepAlive = enabled;
        syncKeepAliveControls(enabled);
    });

    if (startMinimized && QSystemTrayIcon::isSystemTrayAvailable()) {
        setupTrayIcon();
    } else {
        ensureUiBuilt();
        QTimer::singleShot(0, this, &MainWindow::setupTrayIcon);
    }
}

void MainWindow::ensureStyleApplied() {
    if (qApp->styleSheet().isEmpty()) {
        qApp->setStyleSheet(VoltTheme::styleSheet());
    }
}

void MainWindow::ensureUiBuilt() {
    if (m_uiBuilt) return;
    m_uiBuilt = true;
    ensureStyleApplied();

    setWindowTitle(QStringLiteral("VoltLite"));
    setWindowIcon(VoltUi::cachedBoltIcon());
    resize(kDefaultWindowWidth, kDefaultWindowHeight);
    setMinimumSize(kMinWindowWidth, kMinWindowHeight);

    auto* central = new QWidget(this);
    central->setObjectName(QStringLiteral("CentralRoot"));
    auto* root = new QVBoxLayout(central);
    root->setContentsMargins(18, 14, 18, 14);
    root->setSpacing(12);

    auto* header = new QHBoxLayout;
    header->setSpacing(8);

    auto* iconLbl = new QLabel;
    iconLbl->setPixmap(VoltUi::cachedBoltIcon().pixmap(VoltUi::kHeaderIconPx, VoltUi::kHeaderIconPx));
    iconLbl->setFixedSize(VoltUi::kHeaderIconPx, VoltUi::kHeaderIconPx);
    header->addWidget(iconLbl);

    auto* titleCol = new QVBoxLayout;
    titleCol->setSpacing(1);
    titleCol->addWidget(VoltUi::makeLabel(QStringLiteral("VoltLite"), QStringLiteral("TitleLarge")));
    m_subtitleLabel = VoltUi::makeLabel(QStringLiteral("Prêt"), QStringLiteral("Subtitle"));
    m_subtitleLabel->setProperty("tone", QStringLiteral("muted"));
    titleCol->addWidget(m_subtitleLabel);
    header->addLayout(titleCol, 1);

    m_allOffBtn = new QPushButton(QStringLiteral("Tout couper"));
    m_allOffBtn->setObjectName(QStringLiteral("DangerBtn"));
    m_allOffBtn->hide();
    connect(m_allOffBtn, &QPushButton::clicked, m_manager, &DeviceManager::turnAllOff);
    header->addWidget(m_allOffBtn);

    m_keepAliveBtn = new QPushButton(QStringLiteral("⚡ Réactivité max"));
    m_keepAliveBtn->setObjectName(QStringLiteral("KeepAliveBtn"));
    m_keepAliveBtn->setCheckable(true);
    m_keepAliveBtn->setChecked(m_keepAlive);
    m_keepAliveBtn->setToolTip(QStringLiteral(
        "Réactivité max (keep-alive) : maintient la connexion prête tant que la fenêtre est active.\n"
        "Libérée instantanément en arrière-plan pour ne jamais bloquer vos autres appareils."));
    connect(m_keepAliveBtn, &QPushButton::toggled, this, [this](bool on) {
        setKeepAliveEnabled(on, true);
    });
    header->addWidget(m_keepAliveBtn);

    m_privacyBtn = new QPushButton(QStringLiteral("100 % Local"));
    m_privacyBtn->setToolTip(QStringLiteral("Confidentialité, mode local et paramètres réseau"));
    connect(m_privacyBtn, &QPushButton::clicked, this, &MainWindow::showPrivacyDialog);
    header->addWidget(m_privacyBtn);

    auto* syncBtn = new QPushButton(QStringLiteral("Synchro Mobile"));
    syncBtn->setToolTip(QStringLiteral("Importer ou exporter via VoltLite Mobile (Ctrl+S)"));
    connect(syncBtn, &QPushButton::clicked, this, &MainWindow::showSyncDialog);
    header->addWidget(syncBtn);

    auto* addBtn = new QPushButton(QStringLiteral("+ Ajouter"));
    addBtn->setObjectName(QStringLiteral("PrimaryAmber"));
    addBtn->setToolTip(QStringLiteral("Ajouter un appareil (Ctrl+N)"));
    connect(addBtn, &QPushButton::clicked, this, [this]() { openAddDialog(); });
    header->addWidget(addBtn);

    root->addLayout(header);

    m_stack = new QStackedWidget;
    m_stack->setObjectName(QStringLiteral("ScrollContent"));
    m_stack->addWidget(makeScrollPage(12, m_homeContainer, m_homeLayout));
    m_stack->addWidget(makeScrollPage(14, m_detailContainer, m_detailLayout));
    root->addWidget(m_stack, 1);

    setCentralWidget(central);

    new QShortcut(QKeySequence(QStringLiteral("Ctrl+N")), this, [this]() { openAddDialog(); });
    new QShortcut(QKeySequence(QStringLiteral("Ctrl+R")), this, m_manager, &DeviceManager::rescanAndHealAll);
    new QShortcut(QKeySequence(QStringLiteral("Ctrl+S")), this, [this]() { showSyncDialog(); });

    const QByteArray geom = m_settings.value(QStringLiteral("geometry")).toByteArray();
    if (!geom.isEmpty()) {
        restoreGeometry(geom);
        m_lastSavedGeometry = geom;
    }

    rebuildHome();
}

bool MainWindow::isEffectivelyHidden() const {
    return !m_uiBuilt || !isVisible() || isMinimized();
}

void MainWindow::saveGeometryIfChanged() {
    if (!m_uiBuilt) return;
    const QByteArray geom = saveGeometry();
    if (geom != m_lastSavedGeometry) {
        m_lastSavedGeometry = geom;
        m_settings.setValue(QStringLiteral("geometry"), geom);
    }
}

void MainWindow::pauseAndRelease() {
    saveGeometryIfChanged();
    m_manager->setWindowActive(false);
    m_manager->releaseWarmSockets();
    m_manager->setPollingPaused(true);
}

void MainWindow::flushDirtyViews() {
    if (m_homeDirty) {
        rebuildHome();
    } else if (m_stateDirtyWhileHidden) {
        syncVisibleStates();
    }
    if (m_stack && m_stack->currentIndex() == kPageDetail && m_detailDirty) {
        rebuildDetail();
    }
}

void MainWindow::bringToFront() {
    ensureUiBuilt();
    showNormal();
    raise();
    activateWindow();
}

void MainWindow::showEvent(QShowEvent* event) {
    ensureUiBuilt();
    QMainWindow::showEvent(event);
    m_manager->setPollingPaused(false);
    flushDirtyViews();
    if (isActiveWindow() && !isMinimized()) {
        m_manager->setWindowActive(true);
    }
}

void MainWindow::hideEvent(QHideEvent* event) {
    QMainWindow::hideEvent(event);
    if (!isVisible()) {
        pauseAndRelease();
    }
}

void MainWindow::changeEvent(QEvent* event) {
    QMainWindow::changeEvent(event);
    if (event->type() == QEvent::ActivationChange) {
        const bool active = isActiveWindow() && isVisible() && !isMinimized();
        m_manager->setWindowActive(active);
        if (!active) {
            m_manager->releaseWarmSockets();
        }
    } else if (event->type() == QEvent::WindowStateChange) {
        if (isMinimized()) {
            pauseAndRelease();
        } else if (isVisible() && m_manager->isPollingPaused()) {
            m_manager->setPollingPaused(false);
            flushDirtyViews();
            if (isActiveWindow()) {
                m_manager->setWindowActive(true);
            }
        }
    }
}

void MainWindow::closeEvent(QCloseEvent* event) {
    saveGeometryIfChanged();
    if (m_tray && m_tray->isVisible()) {
        hide();
        event->ignore();
        return;
    }
    m_manager->setWindowActive(false);
    m_manager->releaseWarmSockets();
    QMainWindow::closeEvent(event);
}

void MainWindow::keyPressEvent(QKeyEvent* event) {
    if (m_uiBuilt && m_stack->currentIndex() == kPageDetail && !m_currentDetailId.isEmpty()) {
        const int key = event->key();
        if (key == Qt::Key_Escape) {
            closeDeviceDetail();
            return;
        }
        if (event->isAutoRepeat() && (key == Qt::Key_Up || key == Qt::Key_Space || key == Qt::Key_Down)) {
            return;
        }
        const auto cfg = m_manager->findDevice(m_currentDetailId);
        if (cfg && cfg->type == DeviceType::RollerShutter) {
            if (key == Qt::Key_Up) {
                triggerShutter(cfg->id, QStringLiteral("open"), m_detailHandles.openBtn);
                return;
            }
            if (key == Qt::Key_Space) {
                triggerShutter(cfg->id, QStringLiteral("stop"), m_detailHandles.stopBtn);
                return;
            }
            if (key == Qt::Key_Down) {
                triggerShutter(cfg->id, QStringLiteral("close"), m_detailHandles.closeBtn);
                return;
            }
        }
    }
    QMainWindow::keyPressEvent(event);
}

// --- System Tray ---

void MainWindow::setupTrayIcon() {
    if (m_tray || !QSystemTrayIcon::isSystemTrayAvailable()) return;
    m_tray = new QSystemTrayIcon(VoltUi::cachedBoltIcon(), this);
    m_tray->setToolTip(QStringLiteral("VoltLite — Contrôle local"));

    m_trayMenu = new QMenu(this);
    connect(m_trayMenu, &QMenu::aboutToShow, this, [this]() {
        m_trayActionTriggered = false;
        ensureStyleApplied();
        syncTrayMenuIfNeeded();
    });
    connect(m_trayMenu, &QMenu::aboutToHide, this, [this]() {
        QTimer::singleShot(VoltUi::kTrayHideReleaseDelayMs, this, [this]() {
            if (!m_trayActionTriggered && !isActiveWindow()) {
                m_manager->releaseWarmSockets();
            }
        });
    });

    m_tray->setContextMenu(m_trayMenu);
    connect(m_tray, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Trigger) {
            if (isVisible() && !isMinimized()) hide();
            else bringToFront();
        }
    });

    // Seed once asynchronously for DBus StatusNotifierItem trays (KDE/GNOME/Waybar).
    QTimer::singleShot(0, this, &MainWindow::syncTrayMenuIfNeeded);
    m_tray->show();
}

QString MainWindow::computeTraySignature() const {
    const auto& devs = m_manager->devices();
    QString sig;
    sig.reserve(devs.size() * 48);
    for (const auto& d : devs) {
        sig += d.id;
        sig += QLatin1Char('\x1f');
        sig += d.name;
        sig += QLatin1Char('\x1f');
        sig += QString::number(static_cast<int>(d.type));
        sig += QLatin1Char('\x1f');
        sig += QString::number(VoltUi::primaryChannelDp(d));
        sig += QLatin1Char('\x1e');
    }
    return sig;
}

void MainWindow::syncTrayMenuIfNeeded() {
    if (!m_trayMenu) return;
    const QString sig = computeTraySignature();
    if (!m_trayMenuDirty && sig == m_lastTraySignature && !m_trayMenu->isEmpty()) {
        syncKeepAliveControls(m_keepAlive);
        return;
    }
    m_trayMenuDirty = false;
    m_lastTraySignature = sig;
    m_trayKeepAliveAction = nullptr;
    m_trayMenu->clear();

    m_trayMenu->addAction(QStringLiteral("Ouvrir VoltLite"), this, &MainWindow::bringToFront);
    const auto& devs = m_manager->devices();
    if (!devs.isEmpty()) {
        m_trayMenu->addSeparator();
        for (const auto& d : devs) {
            auto* sub = m_trayMenu->addMenu(d.name);
            connect(sub, &QMenu::aboutToShow, this, [this, devId = d.id]() {
                preWarmActive(devId);
            });
            if (d.type == DeviceType::RollerShutter) {
                auto addShutterAction = [&](const QString& label, const QString& cmd) {
                    sub->addAction(label, this, [this, devId = d.id, cmd]() {
                        m_trayActionTriggered = true;
                        m_manager->controlShutter(devId, cmd);
                    });
                };
                addShutterAction(QStringLiteral("▲ Monter"), QStringLiteral("open"));
                addShutterAction(QStringLiteral("⏸ Pause"), QStringLiteral("stop"));
                addShutterAction(QStringLiteral("▼ Descendre"), QStringLiteral("close"));
            } else {
                const int dp = VoltUi::primaryChannelDp(d);
                sub->addAction(QStringLiteral("Basculer"), this, [this, devId = d.id, dp]() {
                    m_trayActionTriggered = true;
                    m_manager->toggleChannel(devId, dp);
                });
            }
        }
    }

    m_trayMenu->addSeparator();
    m_trayMenu->addAction(QStringLiteral("Rescanner le réseau local"), m_manager, &DeviceManager::rescanAndHealAll);
    m_trayMenu->addAction(QStringLiteral("Tout couper"), m_manager, &DeviceManager::turnAllOff);

    m_trayKeepAliveAction = m_trayMenu->addAction(QStringLiteral("Réactivité max (keep-alive)"));
    m_trayKeepAliveAction->setCheckable(true);
    m_trayKeepAliveAction->setChecked(m_keepAlive);
    connect(m_trayKeepAliveAction, &QAction::toggled, this, [this](bool on) {
        setKeepAliveEnabled(on, true);
    });

    m_trayMenu->addSeparator();
    m_trayMenu->addAction(QStringLiteral("Quitter"), qApp, &QApplication::quit);
}

// --- Keep-Alive & DeviceViewHost Actions ---

void MainWindow::setKeepAliveEnabled(bool enabled, bool persist) {
    m_keepAlive = enabled;
    if (persist) {
        m_settings.setValue(QStringLiteral("keepAlive"), enabled);
    }
    syncKeepAliveControls(enabled);
    m_manager->setKeepAlive(enabled);
}

void MainWindow::syncKeepAliveControls(bool enabled) {
    if (m_keepAliveBtn && m_keepAliveBtn->isChecked() != enabled) {
        const QSignalBlocker blocker(m_keepAliveBtn);
        m_keepAliveBtn->setChecked(enabled);
    }
    if (m_trayKeepAliveAction && m_trayKeepAliveAction->isChecked() != enabled) {
        const QSignalBlocker blocker(m_trayKeepAliveAction);
        m_trayKeepAliveAction->setChecked(enabled);
    }
}

void MainWindow::openAddDialog(const std::optional<DeviceConfig>& existing) {
    AddDeviceDialog dlg(m_manager, existing, this);
    dlg.exec();
}

void MainWindow::openDeviceDetail(const QString& deviceId) {
    m_currentDetailId = deviceId;
    rebuildDetail();
    m_stack->setCurrentIndex(kPageDetail);
}

void MainWindow::closeDeviceDetail() {
    m_currentDetailId.clear();
    m_stack->setCurrentIndex(kPageHome);
}

void MainWindow::selectRoom(const QString& room) {
    if (m_selectedRoom == room) return;
    m_selectedRoom = room;
    rebuildHome();
}

void MainWindow::refreshDevice(const QString& deviceId) {
    m_manager->refreshDevice(deviceId);
}

void MainWindow::editDevice(const QString& deviceId) {
    if (auto latest = m_manager->findDevice(deviceId)) {
        openAddDialog(latest);
    }
}

void MainWindow::confirmDeleteDevice(const QString& deviceId, const QString& name) {
    if (QMessageBox::question(this, QStringLiteral("Supprimer l'appareil ?"),
                              QStringLiteral("« %1 » sera retiré de VoltLite.").arg(name)) == QMessageBox::Yes) {
        m_currentDetailId.clear();
        m_manager->deleteDevice(deviceId);
        m_stack->setCurrentIndex(kPageHome);
    }
}

void MainWindow::preWarmHover(const QString& deviceId) {
    m_manager->preWarmDevice(deviceId, isActiveWindow() ? VoltUi::kPreWarmMs : VoltUi::kBackgroundPreWarmMs);
}

void MainWindow::preWarmActive(const QString& deviceId) {
    m_manager->preWarmDevice(deviceId, VoltUi::kPreWarmMs);
}

void MainWindow::triggerShutter(const QString& deviceId, const QString& cmd, FastActionButton* sourceBtn) {
    if (sourceBtn) sourceBtn->flashFeedback(VoltUi::kButtonFlashMs);
    m_manager->controlShutter(deviceId, cmd);

    // Instant optimistic fallback if stateChanged wasn't emitted synchronously (e.g. Cloud mode).
    const ShutterDirection targetDir = (cmd == QLatin1StringView("open")) ? ShutterDirection::Opening
                                     : (cmd == QLatin1StringView("close")) ? ShutterDirection::Closing
                                                                           : ShutterDirection::Idle;
    const auto it = m_cardHandles.constFind(deviceId);
    if (it != m_cardHandles.constEnd()) {
        VoltUi::applyShutterDirectionStyles(it->openBtn, it->closeBtn, targetDir);
    }
    if (m_stack && m_stack->currentIndex() == kPageDetail && m_detailHandles.deviceId == deviceId) {
        VoltUi::applyShutterDirectionStyles(m_detailHandles.openBtn, m_detailHandles.closeBtn, targetDir);
    }
}

void MainWindow::triggerToggleChannel(const QString& deviceId, int dpId, FastActionButton* sourceBtn) {
    if (sourceBtn) sourceBtn->flashFeedback(VoltUi::kButtonFlashMs);
    m_manager->toggleChannel(deviceId, dpId);
}

void MainWindow::triggerToggleAllChannels(const QString& deviceId, bool turnOn, FastActionButton* sourceBtn) {
    if (sourceBtn) sourceBtn->flashFeedback(VoltUi::kButtonFlashMs);
    m_manager->toggleAllChannels(deviceId, turnOn);
}

void MainWindow::setCountdown(const QString& deviceId, int seconds) {
    m_manager->setCountdown(deviceId, seconds);
}

void MainWindow::setShutterPosition(const QString& deviceId, int percent) {
    m_manager->setShutterPosition(deviceId, percent);
}

// --- Incremental State & Topology Sync ---

void MainWindow::onDevicesChanged() {
    m_trayMenuDirty = true;
    if (m_trayMenu && m_trayMenu->isVisible()) {
        syncTrayMenuIfNeeded();
    }

    if (isEffectivelyHidden()) {
        m_homeDirty = true;
        m_detailDirty = (m_uiBuilt && m_stack && m_stack->currentIndex() == kPageDetail);
        return;
    }

    if (computeHomeSignature() != m_lastHomeSignature) {
        rebuildHome();
    } else {
        syncVisibleStates();
    }

    if (m_stack->currentIndex() == kPageDetail) {
        const auto cfgOpt = m_manager->findDevice(m_currentDetailId);
        if (!cfgOpt) {
            closeDeviceDetail();
        } else if (computeDetailSignature(*cfgOpt) != m_detailHandles.signature) {
            rebuildDetail();
        } else {
            updateDetailInPlace(m_currentDetailId);
        }
    }
}

void MainWindow::onStateChanged(const QString& deviceId) {
    if (isEffectivelyHidden()) {
        m_stateDirtyWhileHidden = true;
        return;
    }
    updateHeaderSubtitle();
    updateCardInPlace(deviceId);
    if (m_stack->currentIndex() == kPageDetail && m_currentDetailId == deviceId) {
        if (m_detailHandles.deviceId == deviceId) updateDetailInPlace(deviceId);
        else rebuildDetail();
    }
}

void MainWindow::syncVisibleStates() {
    m_stateDirtyWhileHidden = false;
    updateHeaderSubtitle();
    for (auto it = m_cardHandles.constBegin(); it != m_cardHandles.constEnd(); ++it) {
        updateCardInPlace(it.key());
    }
    if (m_stack->currentIndex() == kPageDetail && !m_currentDetailId.isEmpty()) {
        if (m_detailHandles.deviceId == m_currentDetailId) updateDetailInPlace(m_currentDetailId);
        else rebuildDetail();
    }
}

QString MainWindow::computeHomeSignature() const {
    const auto& devs = m_manager->devices();
    QString sig;
    sig.reserve(m_selectedRoom.size() + devs.size() * 80);
    sig += m_selectedRoom;
    sig += QLatin1Char('\x1d');
    for (const auto& d : devs) {
        VoltUi::appendDeviceSignature(sig, d);
        sig += QLatin1Char('\x1e');
    }
    return sig;
}

QString MainWindow::computeDetailSignature(const DeviceConfig& cfg) {
    QString sig;
    sig.reserve(96);
    VoltUi::appendDeviceSignature(sig, cfg);
    return sig;
}

void MainWindow::updateHeaderSubtitle() {
    if (!m_uiBuilt) return;
    const auto& devs = m_manager->devices();
    int active = 0;
    int lanSum = 0;
    int lanCount = 0;
    int cloudSum = 0;
    int cloudCount = 0;
    bool anyLanConnected = false;
    bool allOffline = !devs.isEmpty();

    for (const auto& d : devs) {
        const auto st = m_manager->stateFor(d.id);
        if (st.isAnyOn()) ++active;
        if (st.connectionState != ConnectionState::Offline) allOffline = false;
        if (st.connectionState == ConnectionState::Connected) {
            anyLanConnected = true;
            if (st.latencyMs >= 0) {
                lanSum += st.latencyMs;
                ++lanCount;
            }
        } else if (st.connectionState == ConnectionState::Cloud && st.latencyMs >= 0) {
            cloudSum += st.latencyMs;
            ++cloudCount;
        }
    }

    const bool localOnly = m_manager->localOnlyMode();
    VoltUi::setVisibleIfChanged(m_allOffBtn, active > 0);
    VoltUi::setTextIfChanged(m_privacyBtn, localOnly ? QStringLiteral("100 % Local") : QStringLiteral("Hybride"));

    QString text;
    QString tone;
    if (devs.isEmpty()) {
        text = QStringLiteral("Aucun appareil • Prêt");
        tone = QStringLiteral("muted");
    } else if (lanCount > 0) {
        const int avg = lanSum / lanCount;
        text = localOnly ? QStringLiteral("100 % Local • %1 ms").arg(avg) : QStringLiteral("LAN • %1 ms").arg(avg);
        tone = QStringLiteral("lan");
    } else if (anyLanConnected) {
        text = localOnly ? QStringLiteral("100 % Local • Connecté") : QStringLiteral("LAN • Connecté");
        tone = QStringLiteral("lan");
    } else if (cloudCount > 0) {
        text = QStringLiteral("Cloud • %1 ms").arg(cloudSum / cloudCount);
        tone = QStringLiteral("cloud");
    } else if (allOffline) {
        text = QStringLiteral("Hors ligne");
        tone = QStringLiteral("offline");
    } else {
        text = QStringLiteral("Connexion…");
        tone = QStringLiteral("connecting");
    }

    VoltUi::setTextIfChanged(m_subtitleLabel, text);
    VoltUi::setStringPropIfChanged(m_subtitleLabel, "tone", tone);
}

void MainWindow::rebuildHome() {
    m_homeDirty = false;
    m_stateDirtyWhileHidden = false;

    const auto& devs = m_manager->devices();
    QStringList rooms;
    for (const auto& d : devs) {
        if (!d.room.isEmpty() && !rooms.contains(d.room)) rooms.append(d.room);
    }
    if (!m_selectedRoom.isEmpty() && !rooms.contains(m_selectedRoom)) {
        m_selectedRoom.clear();
    }
    m_lastHomeSignature = computeHomeSignature();

    updateHeaderSubtitle();
    m_cardHandles.clear();
    m_homeContainer->setUpdatesEnabled(false);
    VoltUi::clearLayout(m_homeLayout);
    VoltUi::buildHomeView(m_homeLayout, m_manager, rooms, m_selectedRoom, m_cardHandles, this);
    m_homeContainer->setUpdatesEnabled(true);
}

void MainWindow::updateCardInPlace(const QString& deviceId) {
    const auto it = m_cardHandles.constFind(deviceId);
    if (it == m_cardHandles.constEnd()) return;
    const auto cfgOpt = m_manager->findDevice(deviceId);
    if (!cfgOpt) return;
    VoltUi::updateHomeCard(*cfgOpt, m_manager->stateFor(deviceId), it.value());
}

void MainWindow::rebuildDetail() {
    m_detailDirty = false;
    m_detailHandles = VoltUi::DetailHandles{};
    m_detailContainer->setUpdatesEnabled(false);
    VoltUi::clearLayout(m_detailLayout);

    const auto cfgOpt = m_manager->findDevice(m_currentDetailId);
    if (!cfgOpt.has_value()) {
        m_detailContainer->setUpdatesEnabled(true);
        closeDeviceDetail();
        return;
    }

    preWarmActive(cfgOpt->id);
    VoltUi::buildDetailView(m_detailLayout, *cfgOpt, m_manager->stateFor(cfgOpt->id),
                            computeDetailSignature(*cfgOpt), m_detailHandles, this);
    m_detailContainer->setUpdatesEnabled(true);
}

void MainWindow::updateDetailInPlace(const QString& deviceId) {
    if (m_detailHandles.deviceId != deviceId) return;
    const auto cfgOpt = m_manager->findDevice(deviceId);
    if (!cfgOpt) return;
    VoltUi::updateDetailView(*cfgOpt, m_manager->stateFor(deviceId), m_detailHandles);
}

void MainWindow::showPrivacyDialog() {
    VoltDialogs::showPrivacyDialog(
        this,
        m_manager,
        m_keepAlive,
        [this](bool on) { setKeepAliveEnabled(on, true); },
        [this]() { updateHeaderSubtitle(); });
}

void MainWindow::showSyncDialog() {
    VoltDialogs::showSyncDialog(this, m_manager);
}
