#pragma once

#include "model/DeviceModels.h"
#include <QString>
#include <Qt>

class QAbstractButton;
class QIcon;
class QLabel;
class QLayout;
class QPixmap;
class QWidget;

namespace VoltUi {

inline constexpr int kPreWarmMs = 3500;
inline constexpr int kBackgroundPreWarmMs = 1500;
inline constexpr int kButtonFlashMs = 170;
inline constexpr int kTrayHideReleaseDelayMs = 150;
inline constexpr int kHeaderIconPx = 38;
inline constexpr int kGridColumns = 2;
inline constexpr int kPowerCirclePx = 128;
inline constexpr int kDetailShutterBtnMinH = 52;
inline constexpr int kMaxFooterDps = 4;

const QPixmap& cachedBoltPixmap();
const QIcon& cachedBoltIcon();

void clearLayout(QLayout* layout);
void repolish(QWidget* w);

void setObjectNameIfChanged(QWidget* w, const QString& name);
void setBoolPropIfChanged(QWidget* w, const char* prop, bool value);
void setStringPropIfChanged(QWidget* w, const char* prop, const QString& value);
void setTextIfChanged(QLabel* lbl, const QString& text);
void setTextIfChanged(QAbstractButton* btn, const QString& text);
void setToolTipIfChanged(QWidget* w, const QString& tip);
void setVisibleIfChanged(QWidget* w, bool visible);

QLabel* makeLabel(const QString& text,
                  const QString& objectName = {},
                  Qt::Alignment align = Qt::AlignLeft | Qt::AlignVCenter,
                  bool wordWrap = false);

void applyShutterDirectionStyles(QWidget* openBtn, QWidget* closeBtn, ShutterDirection dir);
void applyLatencyPill(QLabel* pill, const DeviceRuntimeState& st);
QLabel* makeLatencyPill(const DeviceRuntimeState& st);

int primaryChannelDp(const DeviceConfig& cfg);
void appendDeviceSignature(QString& out, const DeviceConfig& cfg);
QString formatCardSubtitle(const DeviceConfig& cfg, const DeviceRuntimeState& st);
QString formatShutterDetailStatus(const DeviceConfig& cfg, const DeviceRuntimeState& st);
int shutterCanvasPercent(const DeviceConfig& cfg, const DeviceRuntimeState& st);
QString formatDetailFooter(const DeviceConfig& cfg, const DeviceRuntimeState& st);

} // namespace VoltUi
