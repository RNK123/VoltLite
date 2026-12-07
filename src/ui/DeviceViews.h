#pragma once

#include "model/DeviceModels.h"
#include <QHash>
#include <QList>
#include <QPair>
#include <QString>
#include <QStringList>
#include <optional>

class ClickableCardFrame;
class DeviceIconWidget;
class DeviceManager;
class FastActionButton;
class PreWarmSlider;
class QFrame;
class QLabel;
class QVBoxLayout;
class ShutterCanvasWidget;
class WattageSparklineWidget;

namespace VoltUi {

struct CardHandles {
    ClickableCardFrame* card = nullptr;
    DeviceIconWidget* iconWidget = nullptr;
    QLabel* subLabel = nullptr;
    QLabel* pillLabel = nullptr;
    FastActionButton* toggleBtn = nullptr;
    FastActionButton* openBtn = nullptr;
    FastActionButton* stopBtn = nullptr;
    FastActionButton* closeBtn = nullptr;
    QList<QPair<int, FastActionButton*>> channelBtns;
};

struct DetailChannelHandle {
    int dpId = 1;
    QFrame* rowCard = nullptr;
    FastActionButton* btn = nullptr;
};

struct DetailHandles {
    QString deviceId;
    QString signature;
    QLabel* pillLabel = nullptr;
    QLabel* errorLabel = nullptr;
    QLabel* powerLabel = nullptr;
    QLabel* voltageLabel = nullptr;
    QLabel* currentLabel = nullptr;
    QFrame* sparkCard = nullptr;
    WattageSparklineWidget* sparkline = nullptr;
    ShutterCanvasWidget* shutterCanvas = nullptr;
    QLabel* shutterStatusLabel = nullptr;
    PreWarmSlider* shutterSlider = nullptr;
    FastActionButton* openBtn = nullptr;
    FastActionButton* stopBtn = nullptr;
    FastActionButton* closeBtn = nullptr;
    FastActionButton* toggleBtn = nullptr;
    QList<DetailChannelHandle> channelBtns;
    QLabel* footerLabel = nullptr;
};

struct DeviceViewHost {
    virtual ~DeviceViewHost() = default;
    virtual void openAddDialog(const std::optional<DeviceConfig>& existing) = 0;
    virtual void openDeviceDetail(const QString& deviceId) = 0;
    virtual void closeDeviceDetail() = 0;
    virtual void selectRoom(const QString& room) = 0;
    virtual void refreshDevice(const QString& deviceId) = 0;
    virtual void editDevice(const QString& deviceId) = 0;
    virtual void confirmDeleteDevice(const QString& deviceId, const QString& name) = 0;
    virtual void preWarmHover(const QString& deviceId) = 0;
    virtual void preWarmActive(const QString& deviceId) = 0;
    virtual void triggerShutter(const QString& deviceId, const QString& cmd, FastActionButton* sourceBtn) = 0;
    virtual void triggerToggleChannel(const QString& deviceId, int dpId, FastActionButton* sourceBtn) = 0;
    virtual void triggerToggleAllChannels(const QString& deviceId, bool turnOn, FastActionButton* sourceBtn) = 0;
    virtual void setCountdown(const QString& deviceId, int seconds) = 0;
    virtual void setShutterPosition(const QString& deviceId, int percent) = 0;
};

void buildHomeView(QVBoxLayout* homeLayout,
                   const DeviceManager* manager,
                   const QStringList& rooms,
                   const QString& selectedRoom,
                   QHash<QString, CardHandles>& cardHandles,
                   DeviceViewHost* host);

void updateHomeCard(const DeviceConfig& cfg,
                    const DeviceRuntimeState& st,
                    const CardHandles& handles);

void buildDetailView(QVBoxLayout* detailLayout,
                     const DeviceConfig& cfg,
                     const DeviceRuntimeState& st,
                     const QString& signature,
                     DetailHandles& handles,
                     DeviceViewHost* host);

void updateDetailView(const DeviceConfig& cfg,
                      const DeviceRuntimeState& st,
                      const DetailHandles& handles);

} // namespace VoltUi
