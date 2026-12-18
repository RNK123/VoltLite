#include "ui/UiHelpers.h"

#include <QAbstractButton>
#include <QColor>
#include <QIcon>
#include <QLabel>
#include <QLayout>
#include <QLayoutItem>
#include <QPainter>
#include <QPixmap>
#include <QPolygonF>
#include <QStringList>
#include <QStyle>
#include <QVariant>
#include <QWidget>

namespace VoltUi {

namespace {

constexpr int kBoltIconPx = 64;
constexpr int kShutterOpenVisualPct = 80;
constexpr int kShutterCloseVisualPct = 20;
constexpr int kShutterIdleVisualPct = 45;

} // namespace

const QPixmap& cachedBoltPixmap() {
    static const QPixmap pm = []() {
        QPixmap out(kBoltIconPx, kBoltIconPx);
        out.fill(Qt::transparent);
        QPainter p(&out);
        p.setRenderHint(QPainter::Antialiasing, true);
        p.setPen(Qt::NoPen);
        p.setBrush(QColor(0x14, 0x1C, 0x2B));
        p.drawEllipse(4, 4, 56, 56);

        QPolygonF bolt;
        bolt << QPointF(35, 13) << QPointF(20, 34) << QPointF(31, 34)
             << QPointF(28, 51) << QPointF(44, 29) << QPointF(33, 29);
        p.setBrush(QColor(0xFF, 0xB0, 0x20));
        p.drawPolygon(bolt);
        return out;
    }();
    return pm;
}

const QIcon& cachedBoltIcon() {
    static const QIcon icon = []() {
        QIcon themed = QIcon::fromTheme(QStringLiteral("voltlite"));
        return themed.isNull() ? QIcon(cachedBoltPixmap()) : themed;
    }();
    return icon;
}

void clearLayout(QLayout* layout) {
    while (QLayoutItem* item = layout->takeAt(0)) {
        if (auto* w = item->widget()) {
            w->hide();
            w->deleteLater();
        }
        if (auto* sub = item->layout()) {
            clearLayout(sub);
        }
        delete item;
    }
}

void repolish(QWidget* w) {
    w->style()->unpolish(w);
    w->style()->polish(w);
}

void setObjectNameIfChanged(QWidget* w, const QString& name) {
    if (!w || w->objectName() == name) return;
    w->setObjectName(name);
    repolish(w);
}

void setBoolPropIfChanged(QWidget* w, const char* prop, bool value) {
    if (!w) return;
    const QVariant cur = w->property(prop);
    if (cur.isValid() && cur.toBool() == value) return;
    w->setProperty(prop, value);
    repolish(w);
}

void setStringPropIfChanged(QWidget* w, const char* prop, const QString& value) {
    if (!w) return;
    const QVariant cur = w->property(prop);
    if (cur.isValid() && cur.toString() == value) return;
    w->setProperty(prop, value);
    repolish(w);
}

void setTextIfChanged(QLabel* lbl, const QString& text) {
    if (lbl && lbl->text() != text) lbl->setText(text);
}

void setTextIfChanged(QAbstractButton* btn, const QString& text) {
    if (btn && btn->text() != text) btn->setText(text);
}

void setToolTipIfChanged(QWidget* w, const QString& tip) {
    if (w && w->toolTip() != tip) w->setToolTip(tip);
}

void setVisibleIfChanged(QWidget* w, bool visible) {
    if (w && w->isVisible() != visible) w->setVisible(visible);
}

QLabel* makeLabel(const QString& text, const QString& objectName, Qt::Alignment align, bool wordWrap) {
    auto* lbl = new QLabel(text);
    if (!objectName.isEmpty()) lbl->setObjectName(objectName);
    lbl->setAlignment(align);
    if (wordWrap) lbl->setWordWrap(true);
    return lbl;
}

void applyShutterDirectionStyles(QWidget* openBtn, QWidget* closeBtn, ShutterDirection dir) {
    setObjectNameIfChanged(openBtn, dir == ShutterDirection::Opening
                               ? QStringLiteral("ShutterActive") : QStringLiteral("ShutterBtn"));
    setObjectNameIfChanged(closeBtn, dir == ShutterDirection::Closing
                               ? QStringLiteral("ShutterActive") : QStringLiteral("ShutterBtn"));
}

void applyLatencyPill(QLabel* pill, const DeviceRuntimeState& st) {
    if (!pill) return;
    QString objName;
    QString text;
    QString tip;

    switch (st.connectionState) {
        case ConnectionState::Connected:
            objName = QStringLiteral("PillLan");
            text = (st.latencyMs >= 0) ? QStringLiteral("LAN %1 ms").arg(st.latencyMs) : QStringLiteral("LAN");
            tip = (st.latencyMs >= 0)
                ? QStringLiteral("Connexion locale LAN (latence : %1 ms)").arg(st.latencyMs)
                : QStringLiteral("Connexion locale LAN");
            break;
        case ConnectionState::Cloud:
            objName = QStringLiteral("PillCloud");
            text = (st.latencyMs >= 0) ? QStringLiteral("CLOUD %1 ms").arg(st.latencyMs) : QStringLiteral("CLOUD");
            tip = QStringLiteral("Connexion via relais Cloud");
            break;
        case ConnectionState::Connecting:
            objName = QStringLiteral("PillConnecting");
            text = QStringLiteral("Connexion…");
            tip = QStringLiteral("Connexion en cours…");
            break;
        case ConnectionState::Offline:
            objName = QStringLiteral("PillOffline");
            text = QStringLiteral("Hors ligne");
            tip = QStringLiteral("Appareil hors ligne");
            break;
    }

    if (!st.errorMessage.isEmpty()) {
        tip = st.errorMessage;
    }
    setObjectNameIfChanged(pill, objName);
    setTextIfChanged(pill, text);
    setToolTipIfChanged(pill, tip);
}

QLabel* makeLatencyPill(const DeviceRuntimeState& st) {
    auto* pill = new QLabel;
    applyLatencyPill(pill, st);
    return pill;
}

int primaryChannelDp(const DeviceConfig& cfg) {
    return cfg.channels.isEmpty() ? 1 : cfg.channels.first().dpId;
}

void appendDeviceSignature(QString& out, const DeviceConfig& cfg) {
    out += cfg.id;
    out += QLatin1Char('\x1f');
    out += cfg.name;
    out += QLatin1Char('\x1f');
    out += cfg.room;
    out += QLatin1Char('\x1f');
    out += QString::number(static_cast<int>(cfg.type));
    out += QLatin1Char('\x1f');
    out += cfg.shutterSupportsPosition ? QLatin1Char('1') : QLatin1Char('0');
    for (const auto& ch : cfg.channels) {
        out += QLatin1Char('\x1c');
        out += QString::number(ch.dpId);
        out += QLatin1Char(':');
        out += ch.name;
    }
}

QString formatCardSubtitle(const DeviceConfig& cfg, const DeviceRuntimeState& st) {
    QString subText = cfg.room;
    if (cfg.type == DeviceType::RollerShutter) {
        if (cfg.shutterSupportsPosition) {
            subText += QStringLiteral(" • Ouvert à %1 %").arg(st.shutterPosition);
        } else {
            const QString dir = (st.shutterMoving == ShutterDirection::Opening) ? QStringLiteral("Ouverture…")
                              : (st.shutterMoving == ShutterDirection::Closing) ? QStringLiteral("Fermeture…")
                                                                                : QStringLiteral("Prêt");
            subText += QStringLiteral(" • ") + dir;
        }
    } else if (cfg.type == DeviceType::SmartPlug) {
        subText += st.isAnyOn()
            ? QStringLiteral(" • %1 W").arg(st.power.watts, 0, 'f', 0)
            : QStringLiteral(" • Veille");
    } else {
        subText += QStringLiteral(" • %1/%2 actifs").arg(st.activeCount()).arg(cfg.channels.size());
    }
    return subText;
}

QString formatShutterDetailStatus(const DeviceConfig& cfg, const DeviceRuntimeState& st) {
    if (cfg.shutterSupportsPosition) {
        return QStringLiteral("%1 % ouvert").arg(st.shutterPosition);
    }
    if (st.shutterMoving == ShutterDirection::Opening) return QStringLiteral("Ouverture en cours…");
    if (st.shutterMoving == ShutterDirection::Closing) return QStringLiteral("Fermeture en cours…");
    return QStringLiteral("À l'arrêt");
}

int shutterCanvasPercent(const DeviceConfig& cfg, const DeviceRuntimeState& st) {
    if (cfg.shutterSupportsPosition) return st.shutterPosition;
    if (st.shutterMoving == ShutterDirection::Opening) return kShutterOpenVisualPct;
    if (st.shutterMoving == ShutterDirection::Closing) return kShutterCloseVisualPct;
    return kShutterIdleVisualPct;
}

QString formatDetailFooter(const DeviceConfig& cfg, const DeviceRuntimeState& st) {
    QStringList parts;
    if (!cfg.ip.isEmpty()) {
        parts << QStringLiteral("%1 • v%2").arg(cfg.ip, protocolCode(cfg.protocolVersion));
    }
    for (auto it = st.dps.constBegin(); it != st.dps.constEnd(); ++it) {
        parts << QStringLiteral("DP%1=%2").arg(it.key()).arg(it.value().toVariant().toString());
        if (parts.size() >= kMaxFooterDps) break;
    }
    return parts.join(QStringLiteral(" • "));
}

} // namespace VoltUi
