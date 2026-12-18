#pragma once

#include <functional>

class DeviceManager;
class QWidget;

namespace VoltDialogs {

void showPrivacyDialog(QWidget* parent,
                       DeviceManager* manager,
                       bool keepAlive,
                       const std::function<void(bool)>& onKeepAliveToggled,
                       const std::function<void()>& onLocalModeChanged);

void showSyncDialog(QWidget* parent, DeviceManager* manager);

} // namespace VoltDialogs
