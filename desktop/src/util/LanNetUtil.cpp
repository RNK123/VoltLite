#include "util/LanNetUtil.h"

#include <QFile>
#include <QNetworkInterface>

namespace LanNetUtil {

namespace {
constexpr quint32 kMask16 = 0xFFFF0000U;
constexpr quint32 kMask12 = 0xFFF00000U;
constexpr quint32 kMask8 = 0xFF000000U;
constexpr quint32 kNet192_168 = 0xC0A80000U;
constexpr quint32 kNet172_16 = 0xAC100000U;
constexpr quint32 kNet10 = 0x0A000000U;
constexpr int kSubnetHostFirst = 1;
constexpr int kSubnetHostLast = 254;
constexpr int kSubnetHostCount = kSubnetHostLast - kSubnetHostFirst + 1;
} // namespace

bool isPrivateLanIp(const QString& ip) {
    const QStringView view = QStringView(ip).trimmed();
    if (view.isEmpty()) return false;
    QHostAddress addr;
    if (!addr.setAddress(view.size() == ip.size() ? ip : view.toString())) return false;
    bool ok = false;
    const quint32 v4 = addr.toIPv4Address(&ok);
    if (!ok) return false;
    return (v4 & kMask16) == kNet192_168 ||
           (v4 & kMask8) == kNet10 ||
           (v4 & kMask12) == kNet172_16;
}

LocalNetInfo collectLocalNetworkInfo() {
    LocalNetInfo info;
    info.broadcasts.append(QHostAddress::Broadcast);
    bool haveWifiIp = false;

    const auto interfaces = QNetworkInterface::allInterfaces();
    for (const auto& iface : interfaces) {
        const auto flags = iface.flags();
        const bool upNonLoop = (flags & QNetworkInterface::IsUp) &&
                               !(flags & QNetworkInterface::IsLoopBack);
        const QString name = iface.name();
        const bool isWifi = name.startsWith(QLatin1StringView("wlan")) ||
                            name.startsWith(QLatin1StringView("wl"));

        for (const auto& entry : iface.addressEntries()) {
            if (entry.ip().protocol() != QAbstractSocket::IPv4Protocol) continue;
            const QString ip = entry.ip().toString();
            info.ownIps.insert(ip);
            if (!upNonLoop) continue;

            if (!entry.broadcast().isNull() && !info.broadcasts.contains(entry.broadcast())) {
                info.broadcasts.append(entry.broadcast());
            }
            const qsizetype lastDot = ip.lastIndexOf('.');
            if (lastDot > 0) {
                const QString prefix = ip.left(lastDot + 1);
                if (!info.subnets.contains(prefix)) info.subnets.append(prefix);
            }
            if (isPrivateLanIp(ip) && (!haveWifiIp && (isWifi || info.preferredLocalIp.isEmpty()))) {
                info.preferredLocalIp = ip;
                if (isWifi) haveWifiIp = true;
            }
        }
    }
    return info;
}

QStringList readArpLanIps(const QSet<QString>& excludeIps, const QString& prefixFilter) {
    QStringList ips;
    QFile f(QStringLiteral("/proc/net/arp"));
    if (!f.open(QIODevice::ReadOnly)) return ips;

    const QList<QByteArray> lines = f.readAll().split('\n');
    for (qsizetype i = 1; i < lines.size(); ++i) {
        const QList<QByteArray> cols = lines[i].simplified().split(' ');
        if (cols.size() < 4 || cols[3] == "00:00:00:00:00:00") continue;
        const QString ip = QString::fromLatin1(cols[0]);
        if (ip.isEmpty() || excludeIps.contains(ip)) continue;
        if (!prefixFilter.isEmpty() && !ip.startsWith(prefixFilter)) continue;
        if (!ips.contains(ip)) ips.append(ip);
    }
    return ips;
}

QStringList buildSubnetScanQueue(const QStringList& subnets, const QSet<QString>& ownIps,
                                 const QString& arpPrefixFilter) {
    QStringList queue = readArpLanIps(ownIps, arpPrefixFilter);
    const qsizetype estimated = queue.size() + subnets.size() * kSubnetHostCount;
    queue.reserve(estimated);

    QSet<QString> seen;
    seen.reserve(estimated + ownIps.size());
    for (const QString& ip : ownIps) seen.insert(ip);
    for (const QString& ip : queue) seen.insert(ip);

    for (const QString& prefix : subnets) {
        for (int host = kSubnetHostFirst; host <= kSubnetHostLast; ++host) {
            const QString target = prefix + QString::number(host);
            if (!seen.contains(target)) {
                queue.append(target);
                seen.insert(target);
            }
        }
    }
    return queue;
}

} // namespace LanNetUtil
