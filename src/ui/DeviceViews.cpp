#include "ui/DeviceViews.h"
#include "protocol/DeviceManager.h"
#include "ui/CustomWidgets.h"
#include "ui/UiHelpers.h"

#include <QFrame>
#include <QGridLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QPushButton>
#include <QVBoxLayout>
#include <utility>

namespace VoltUi {

namespace {

struct ShutterDockRefs {
    FastActionButton* openBtn = nullptr;
    FastActionButton* stopBtn = nullptr;
    FastActionButton* closeBtn = nullptr;
};

FastActionButton* makePreWarmButton(const QString& label,
                                    const QString& devId,
                                    DeviceViewHost* host,
                                    const QString& objectName = {}) {
    auto* btn = new FastActionButton(label);
    if (!objectName.isEmpty()) btn->setObjectName(objectName);
    QObject::connect(btn, &FastActionButton::hovered, btn, [host, devId]() {
        host->preWarmHover(devId);
    });
    return btn;
}

ShutterDockRefs buildShutterDock(QVBoxLayout* parentLayout,
                                 const QString& devId,
                                 ShutterDirection moving,
                                 int spacing,
                                 int minHeight,
                                 DeviceViewHost* host) {
    auto* dock = new QHBoxLayout;
    dock->setSpacing(spacing);

    auto addBtn = [&](const QString& label, const QString& cmd, bool active) {
        auto* btn = makePreWarmButton(
            label, devId, host,
            active ? QStringLiteral("ShutterActive") : QStringLiteral("ShutterBtn"));
        // TabFocus prevents mouse-clicking Monter/Descendre from trapping Space away from Pause.
        btn->setFocusPolicy(Qt::TabFocus);
        if (minHeight > 0) btn->setMinimumHeight(minHeight);
        QObject::connect(btn, &QPushButton::pressed, btn, [host, devId, cmd, btn]() {
            host->triggerShutter(devId, cmd, btn);
        });
        dock->addWidget(btn, 1);
        return btn;
    };

    ShutterDockRefs refs;
    refs.openBtn = addBtn(QStringLiteral("▲ Monter"), QStringLiteral("open"), moving == ShutterDirection::Opening);
    refs.stopBtn = addBtn(QStringLiteral("⏸ Pause"), QStringLiteral("stop"), false);
    refs.closeBtn = addBtn(QStringLiteral("▼ Descendre"), QStringLiteral("close"), moving == ShutterDirection::Closing);
    parentLayout->addLayout(dock);
    return refs;
}

void buildEmptyHomeState(QVBoxLayout* homeLayout, DeviceViewHost* host) {
    auto* card = new QFrame;
    card->setObjectName(QStringLiteral("BentoCard"));
    auto* lay = new QVBoxLayout(card);
    lay->setContentsMargins(28, 28, 28, 28);
    lay->setSpacing(12);
    lay->setAlignment(Qt::AlignCenter);

    lay->addWidget(makeLabel(QStringLiteral("Aucun appareil configuré"),
                             QStringLiteral("TitleLarge"), Qt::AlignCenter));
    lay->addWidget(makeLabel(
        QStringLiteral("Importez vos appareils depuis Smart Life / Tuya Smart\n"
                       "ou scannez votre réseau Wi-Fi local."),
        QStringLiteral("Muted"), Qt::AlignCenter));
    lay->addSpacing(6);

    auto* btn = new QPushButton(QStringLiteral("Importer depuis Smart Life (QR)"));
    btn->setObjectName(QStringLiteral("PrimaryAmber"));
    QObject::connect(btn, &QPushButton::clicked, btn, [host]() {
        host->openAddDialog(std::nullopt);
    });
    lay->addWidget(btn);

    homeLayout->addStretch();
    homeLayout->addWidget(card);
    homeLayout->addStretch();
}

void buildRoomChips(QVBoxLayout* homeLayout,
                    const QStringList& rooms,
                    const QString& selectedRoom,
                    DeviceViewHost* host) {
    if (rooms.isEmpty()) return;
    auto* chipRow = new QHBoxLayout;
    chipRow->setSpacing(8);

    auto addChip = [&](const QString& label, const QString& val) {
        auto* chip = new QPushButton(label);
        chip->setObjectName(QStringLiteral("RoomChip"));
        chip->setProperty("selected", selectedRoom == val);
        QObject::connect(chip, &QPushButton::clicked, chip, [host, val]() {
            host->selectRoom(val);
        });
        chipRow->addWidget(chip);
    };

    addChip(QStringLiteral("Tous"), QString());
    for (const QString& r : rooms) {
        addChip(r, r);
    }
    chipRow->addStretch();
    homeLayout->addLayout(chipRow);
}

CardHandles buildDeviceCard(const DeviceConfig& cfg,
                            const DeviceRuntimeState& st,
                            DeviceViewHost* host) {
    const bool anyOn = st.isAnyOn();
    auto* card = new ClickableCardFrame;
    card->setObjectName(QStringLiteral("BentoCard"));
    card->setProperty("active", anyOn);

    QObject::connect(card, &ClickableCardFrame::clicked, card, [host, devId = cfg.id]() {
        host->openDeviceDetail(devId);
    });
    QObject::connect(card, &ClickableCardFrame::hovered, card, [host, devId = cfg.id]() {
        host->preWarmHover(devId);
    });
    QObject::connect(card, &ClickableCardFrame::pressed, card, [host, devId = cfg.id]() {
        host->preWarmActive(devId);
    });

    auto* cardLayout = new QVBoxLayout(card);
    cardLayout->setContentsMargins(18, 16, 18, 16);
    cardLayout->setSpacing(14);

    auto* top = new QHBoxLayout;
    auto* iconWidget = new DeviceIconWidget(cfg.type, anyOn);
    top->addWidget(iconWidget);
    top->addSpacing(8);

    auto* titleCol = new QVBoxLayout;
    titleCol->setSpacing(2);
    titleCol->addWidget(makeLabel(cfg.name, QStringLiteral("CardTitle")));
    auto* subLbl = makeLabel(formatCardSubtitle(cfg, st), QStringLiteral("Muted"));
    titleCol->addWidget(subLbl);
    top->addLayout(titleCol, 1);

    auto* pill = makeLatencyPill(st);
    top->addWidget(pill);
    top->addWidget(makeLabel(QStringLiteral("›"), QStringLiteral("Chevron")));
    cardLayout->addLayout(top);

    CardHandles handles;
    handles.card = card;
    handles.iconWidget = iconWidget;
    handles.subLabel = subLbl;
    handles.pillLabel = pill;

    if (cfg.type == DeviceType::RollerShutter) {
        const ShutterDockRefs refs = buildShutterDock(cardLayout, cfg.id, st.shutterMoving, 8, 0, host);
        handles.openBtn = refs.openBtn;
        handles.stopBtn = refs.stopBtn;
        handles.closeBtn = refs.closeBtn;
    } else if (cfg.type == DeviceType::PowerStrip) {
        auto* chRow = new QHBoxLayout;
        chRow->setSpacing(8);
        handles.channelBtns.reserve(cfg.channels.size());
        for (const auto& ch : cfg.channels) {
            const bool isOn = st.channelStates.value(ch.dpId, false);
            auto* btn = makePreWarmButton(
                ch.name, cfg.id, host, isOn ? QStringLiteral("PrimaryAmber") : QString());
            QObject::connect(btn, &QPushButton::pressed, btn, [host, devId = cfg.id, dp = ch.dpId, btn]() {
                host->triggerToggleChannel(devId, dp, btn);
            });
            chRow->addWidget(btn, 1);
            handles.channelBtns.append({ch.dpId, btn});
        }
        cardLayout->addLayout(chRow);
    } else {
        const int dp = primaryChannelDp(cfg);
        auto* toggleBtn = makePreWarmButton(
            anyOn ? QStringLiteral("Allumé") : QStringLiteral("Éteint"),
            cfg.id, host, anyOn ? QStringLiteral("PrimaryAmber") : QString());
        QObject::connect(toggleBtn, &QPushButton::pressed, toggleBtn, [host, devId = cfg.id, dp, toggleBtn]() {
            host->triggerToggleChannel(devId, dp, toggleBtn);
        });
        cardLayout->addWidget(toggleBtn);
        handles.toggleBtn = toggleBtn;
    }

    return handles;
}

void buildDetailTopBar(QVBoxLayout* detailLayout,
                       const DeviceConfig& cfg,
                       const DeviceRuntimeState& st,
                       DetailHandles& handles,
                       DeviceViewHost* host) {
    auto* bar = new QHBoxLayout;
    auto* backBtn = new QPushButton(QStringLiteral("← Retour"));
    QObject::connect(backBtn, &QPushButton::clicked, backBtn, [host]() {
        host->closeDeviceDetail();
    });
    bar->addWidget(backBtn);

    auto* titleCol = new QVBoxLayout;
    titleCol->addWidget(makeLabel(cfg.name, QStringLiteral("TitleLarge")));
    titleCol->addWidget(makeLabel(cfg.room, QStringLiteral("Muted")));
    bar->addLayout(titleCol, 1);

    handles.pillLabel = makeLatencyPill(st);
    bar->addWidget(handles.pillLabel);

    auto* refBtn = new QPushButton(QStringLiteral("Actualiser"));
    QObject::connect(refBtn, &QPushButton::clicked, refBtn, [host, devId = cfg.id]() {
        host->refreshDevice(devId);
    });
    auto* editBtn = new QPushButton(QStringLiteral("Modifier"));
    QObject::connect(editBtn, &QPushButton::clicked, editBtn, [host, devId = cfg.id]() {
        host->editDevice(devId);
    });
    auto* delBtn = new QPushButton(QStringLiteral("Supprimer"));
    delBtn->setObjectName(QStringLiteral("DangerBtn"));
    QObject::connect(delBtn, &QPushButton::clicked, delBtn, [host, devId = cfg.id, devName = cfg.name]() {
        host->confirmDeleteDevice(devId, devName);
    });

    bar->addWidget(refBtn);
    bar->addWidget(editBtn);
    bar->addWidget(delBtn);
    detailLayout->addLayout(bar);
}

void buildSmartPlugDetail(QVBoxLayout* detailLayout,
                          const DeviceConfig& cfg,
                          const DeviceRuntimeState& st,
                          DetailHandles& handles,
                          DeviceViewHost* host) {
    const int dp = primaryChannelDp(cfg);
    const bool isOn = st.isAnyOn();

    auto* pwrBtn = makePreWarmButton(
        isOn ? QStringLiteral("ALLUMÉ") : QStringLiteral("ÉTEINT"),
        cfg.id, host, QStringLiteral("PowerCircle"));
    pwrBtn->setProperty("on", isOn);
    pwrBtn->setFixedSize(kPowerCirclePx, kPowerCirclePx);
    QObject::connect(pwrBtn, &QPushButton::pressed, pwrBtn, [host, devId = cfg.id, dp, pwrBtn]() {
        host->triggerToggleChannel(devId, dp, pwrBtn);
    });
    handles.toggleBtn = pwrBtn;

    auto* center = new QHBoxLayout;
    center->addStretch();
    center->addWidget(pwrBtn);
    center->addStretch();
    detailLayout->addLayout(center);

    auto* telRow = new QHBoxLayout;
    telRow->setSpacing(10);
    auto addTel = [&](const QString& label, const QString& val) {
        auto* card = new QFrame;
        card->setObjectName(QStringLiteral("TelemetryCard"));
        auto* fl = new QVBoxLayout(card);
        fl->addWidget(makeLabel(label, QStringLiteral("Muted")));
        auto* valueLbl = makeLabel(val, QStringLiteral("CardTitle"));
        fl->addWidget(valueLbl);
        telRow->addWidget(card, 1);
        return valueLbl;
    };
    handles.powerLabel = addTel(QStringLiteral("Puissance"), QStringLiteral("%1 W").arg(st.power.watts, 0, 'f', 1));
    handles.voltageLabel = addTel(QStringLiteral("Tension"), QStringLiteral("%1 V").arg(st.power.voltage, 0, 'f', 0));
    handles.currentLabel = addTel(QStringLiteral("Courant"), QStringLiteral("%1 mA").arg(st.power.currentMa));
    detailLayout->addLayout(telRow);

    auto* sparkCard = new QFrame;
    sparkCard->setObjectName(QStringLiteral("BentoCard"));
    auto* sl = new QVBoxLayout(sparkCard);
    sl->addWidget(makeLabel(QStringLiteral("Consommation en direct"), QStringLiteral("CardTitle")));
    auto* spark = new WattageSparklineWidget;
    spark->setPoints(st.power.historyWatts);
    sl->addWidget(spark);
    sparkCard->setVisible(st.power.historyWatts.size() >= 2);
    handles.sparkCard = sparkCard;
    handles.sparkline = spark;
    detailLayout->addWidget(sparkCard);

    auto* timerCard = new QFrame;
    timerCard->setObjectName(QStringLiteral("BentoCard"));
    auto* tl = new QVBoxLayout(timerCard);
    tl->addWidget(makeLabel(QStringLiteral("Minuterie d'arrêt"), QStringLiteral("CardTitle")));
    auto* tRow = new QHBoxLayout;
    static constexpr std::pair<const char*, int> kPresets[] = {
        {"15 min", 900}, {"30 min", 1800}, {"1 h", 3600}, {"2 h", 7200}, {"Arrêt", 0}
    };
    for (const auto& [label, sec] : kPresets) {
        auto* btn = makePreWarmButton(
            QString::fromUtf8(label), cfg.id, host,
            sec == 0 ? QStringLiteral("DangerBtn") : QString());
        QObject::connect(btn, &QPushButton::clicked, btn, [host, devId = cfg.id, sec]() {
            host->setCountdown(devId, sec);
        });
        tRow->addWidget(btn, 1);
    }
    tl->addLayout(tRow);
    detailLayout->addWidget(timerCard);
}

void buildRollerShutterDetail(QVBoxLayout* detailLayout,
                              const DeviceConfig& cfg,
                              const DeviceRuntimeState& st,
                              DetailHandles& handles,
                              DeviceViewHost* host) {
    auto* canvasCard = new QFrame;
    canvasCard->setObjectName(QStringLiteral("BentoCard"));
    auto* cl = new QVBoxLayout(canvasCard);
    auto* canvas = new ShutterCanvasWidget(shutterCanvasPercent(cfg, st));
    handles.shutterCanvas = canvas;
    cl->addWidget(canvas);

    auto* stLbl = makeLabel(formatShutterDetailStatus(cfg, st),
                            QStringLiteral("ShutterStatus"), Qt::AlignCenter);
    handles.shutterStatusLabel = stLbl;
    cl->addWidget(stLbl);
    detailLayout->addWidget(canvasCard);

    if (cfg.shutterSupportsPosition) {
        auto* slider = new PreWarmSlider(Qt::Horizontal);
        slider->setRange(0, 100);
        slider->setValue(st.shutterPosition);
        handles.shutterSlider = slider;
        QObject::connect(slider, &PreWarmSlider::hovered, slider, [host, devId = cfg.id]() {
            host->preWarmHover(devId);
        });
        QObject::connect(slider, &QSlider::sliderPressed, slider, [host, devId = cfg.id]() {
            host->preWarmActive(devId);
        });
        QObject::connect(slider, &QSlider::sliderMoved, slider, [canvas, stLbl](int val) {
            canvas->setOpenPercent(val, false);
            setTextIfChanged(stLbl, QStringLiteral("%1 % ouvert").arg(val));
        });
        QObject::connect(slider, &QSlider::sliderReleased, slider, [host, devId = cfg.id, slider]() {
            host->setShutterPosition(devId, slider->value());
        });
        detailLayout->addWidget(slider);
    }

    const ShutterDockRefs refs = buildShutterDock(
        detailLayout, cfg.id, st.shutterMoving, 10, kDetailShutterBtnMinH, host);
    handles.openBtn = refs.openBtn;
    handles.stopBtn = refs.stopBtn;
    handles.closeBtn = refs.closeBtn;

    detailLayout->addWidget(makeLabel(
        QStringLiteral("Raccourcis clavier : ↑ Monter • Espace Pause • ↓ Descendre • Échap Retour"),
        QStringLiteral("Muted"), Qt::AlignCenter));
}

void buildMultiChannelDetail(QVBoxLayout* detailLayout,
                             const DeviceConfig& cfg,
                             const DeviceRuntimeState& st,
                             DetailHandles& handles,
                             DeviceViewHost* host) {
    auto* masterRow = new QHBoxLayout;
    auto* allOn = makePreWarmButton(
        QStringLiteral("Tout allumer"), cfg.id, host, QStringLiteral("PrimaryAmber"));
    QObject::connect(allOn, &QPushButton::pressed, allOn, [host, devId = cfg.id, allOn]() {
        host->triggerToggleAllChannels(devId, true, allOn);
    });
    auto* allOff = makePreWarmButton(QStringLiteral("Tout éteindre"), cfg.id, host);
    QObject::connect(allOff, &QPushButton::pressed, allOff, [host, devId = cfg.id, allOff]() {
        host->triggerToggleAllChannels(devId, false, allOff);
    });
    masterRow->addWidget(allOn, 1);
    masterRow->addWidget(allOff, 1);
    detailLayout->addLayout(masterRow);

    handles.channelBtns.reserve(cfg.channels.size());
    for (const auto& ch : cfg.channels) {
        const bool isOn = st.channelStates.value(ch.dpId, false);
        auto* rowCard = new QFrame;
        rowCard->setObjectName(QStringLiteral("BentoCard"));
        rowCard->setProperty("active", isOn);

        auto* rl = new QHBoxLayout(rowCard);
        rl->addWidget(makeLabel(QStringLiteral("%1 (DP %2)").arg(ch.name).arg(ch.dpId),
                                QStringLiteral("CardTitle")), 1);
        auto* btn = makePreWarmButton(
            isOn ? QStringLiteral("Allumé") : QStringLiteral("Éteint"),
            cfg.id, host, isOn ? QStringLiteral("PrimaryAmber") : QString());
        QObject::connect(btn, &QPushButton::pressed, btn, [host, devId = cfg.id, dp = ch.dpId, btn]() {
            host->triggerToggleChannel(devId, dp, btn);
        });
        rl->addWidget(btn);
        detailLayout->addWidget(rowCard);
        handles.channelBtns.append(DetailChannelHandle{ch.dpId, rowCard, btn});
    }
}

} // namespace

void buildHomeView(QVBoxLayout* homeLayout,
                   const DeviceManager* manager,
                   const QStringList& rooms,
                   const QString& selectedRoom,
                   QHash<QString, CardHandles>& cardHandles,
                   DeviceViewHost* host) {
    const auto& devs = manager->devices();
    if (devs.isEmpty()) {
        buildEmptyHomeState(homeLayout, host);
        return;
    }

    buildRoomChips(homeLayout, rooms, selectedRoom, host);

    auto* grid = new QGridLayout;
    grid->setSpacing(12);
    int row = 0;
    int col = 0;
    cardHandles.reserve(devs.size());

    for (const auto& cfg : devs) {
        if (!selectedRoom.isEmpty() && cfg.room != selectedRoom) continue;
        const bool fullWidth = (cfg.type == DeviceType::PowerStrip || cfg.type == DeviceType::RollerShutter);
        if (fullWidth && col != 0) {
            ++row;
            col = 0;
        }

        CardHandles handles = buildDeviceCard(cfg, manager->stateFor(cfg.id), host);
        if (fullWidth) {
            grid->addWidget(handles.card, row, 0, 1, kGridColumns);
            ++row;
            col = 0;
        } else {
            grid->addWidget(handles.card, row, col);
            if (++col >= kGridColumns) {
                col = 0;
                ++row;
            }
        }
        cardHandles.insert(cfg.id, handles);
    }

    homeLayout->addLayout(grid);
    homeLayout->addStretch();
}

void updateHomeCard(const DeviceConfig& cfg,
                    const DeviceRuntimeState& st,
                    const CardHandles& handles) {
    const bool anyOn = st.isAnyOn();
    setBoolPropIfChanged(handles.card, "active", anyOn);
    if (handles.iconWidget) handles.iconWidget->setActive(anyOn);
    applyLatencyPill(handles.pillLabel, st);
    setTextIfChanged(handles.subLabel, formatCardSubtitle(cfg, st));

    if (handles.openBtn || handles.closeBtn) {
        applyShutterDirectionStyles(handles.openBtn, handles.closeBtn, st.shutterMoving);
    }
    if (handles.toggleBtn) {
        setTextIfChanged(handles.toggleBtn, anyOn ? QStringLiteral("Allumé") : QStringLiteral("Éteint"));
        setObjectNameIfChanged(handles.toggleBtn, anyOn ? QStringLiteral("PrimaryAmber") : QString());
    }
    for (const auto& [dpId, btn] : handles.channelBtns) {
        const bool chOn = st.channelStates.value(dpId, false);
        setObjectNameIfChanged(btn, chOn ? QStringLiteral("PrimaryAmber") : QString());
    }
}

void buildDetailView(QVBoxLayout* detailLayout,
                     const DeviceConfig& cfg,
                     const DeviceRuntimeState& st,
                     const QString& signature,
                     DetailHandles& handles,
                     DeviceViewHost* host) {
    handles.deviceId = cfg.id;
    handles.signature = signature;

    buildDetailTopBar(detailLayout, cfg, st, handles, host);

    auto* errLbl = makeLabel(st.errorMessage, QStringLiteral("PillOffline"));
    errLbl->setVisible(st.connectionState == ConnectionState::Offline && !st.errorMessage.isEmpty());
    detailLayout->addWidget(errLbl);
    handles.errorLabel = errLbl;

    if (cfg.type == DeviceType::SmartPlug) {
        buildSmartPlugDetail(detailLayout, cfg, st, handles, host);
    } else if (cfg.type == DeviceType::RollerShutter) {
        buildRollerShutterDetail(detailLayout, cfg, st, handles, host);
    } else {
        buildMultiChannelDetail(detailLayout, cfg, st, handles, host);
    }

    const QString footerText = formatDetailFooter(cfg, st);
    auto* footer = makeLabel(footerText, QStringLiteral("Muted"));
    footer->setVisible(!footerText.isEmpty());
    detailLayout->addWidget(footer);
    handles.footerLabel = footer;
    detailLayout->addStretch();
}

void updateDetailView(const DeviceConfig& cfg,
                      const DeviceRuntimeState& st,
                      const DetailHandles& handles) {
    applyLatencyPill(handles.pillLabel, st);
    if (handles.errorLabel) {
        setTextIfChanged(handles.errorLabel, st.errorMessage);
        setVisibleIfChanged(handles.errorLabel,
                            st.connectionState == ConnectionState::Offline && !st.errorMessage.isEmpty());
    }
    if (handles.toggleBtn) {
        const bool isOn = st.isAnyOn();
        setTextIfChanged(handles.toggleBtn, isOn ? QStringLiteral("ALLUMÉ") : QStringLiteral("ÉTEINT"));
        setBoolPropIfChanged(handles.toggleBtn, "on", isOn);
    }
    if (handles.powerLabel) {
        setTextIfChanged(handles.powerLabel, QStringLiteral("%1 W").arg(st.power.watts, 0, 'f', 1));
    }
    if (handles.voltageLabel) {
        setTextIfChanged(handles.voltageLabel, QStringLiteral("%1 V").arg(st.power.voltage, 0, 'f', 0));
    }
    if (handles.currentLabel) {
        setTextIfChanged(handles.currentLabel, QStringLiteral("%1 mA").arg(st.power.currentMa));
    }

    if (handles.sparkline) {
        handles.sparkline->setPoints(st.power.historyWatts);
        setVisibleIfChanged(handles.sparkCard, st.power.historyWatts.size() >= 2);
    }

    const bool draggingSlider = (handles.shutterSlider && handles.shutterSlider->isSliderDown());
    if (!draggingSlider) {
        if (handles.shutterCanvas) {
            handles.shutterCanvas->setOpenPercent(shutterCanvasPercent(cfg, st));
        }
        setTextIfChanged(handles.shutterStatusLabel, formatShutterDetailStatus(cfg, st));
        if (handles.shutterSlider && handles.shutterSlider->value() != st.shutterPosition) {
            handles.shutterSlider->setValue(st.shutterPosition);
        }
    }

    if (handles.openBtn || handles.closeBtn) {
        applyShutterDirectionStyles(handles.openBtn, handles.closeBtn, st.shutterMoving);
    }
    for (const auto& item : handles.channelBtns) {
        const bool chOn = st.channelStates.value(item.dpId, false);
        setBoolPropIfChanged(item.rowCard, "active", chOn);
        setTextIfChanged(item.btn, chOn ? QStringLiteral("Allumé") : QStringLiteral("Éteint"));
        setObjectNameIfChanged(item.btn, chOn ? QStringLiteral("PrimaryAmber") : QString());
    }
    if (handles.footerLabel) {
        const QString footerText = formatDetailFooter(cfg, st);
        setTextIfChanged(handles.footerLabel, footerText);
        setVisibleIfChanged(handles.footerLabel, !footerText.isEmpty());
    }
}

} // namespace VoltUi
