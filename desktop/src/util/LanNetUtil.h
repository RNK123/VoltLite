#pragma once

#include <QAbstractSocket>
#include <QHostAddress>
#include <QList>
#include <QSet>
#include <QSignalBlocker>
#include <QString>
#include <QStringList>

namespace LanNetUtil {

constexpr int kLowDelayTos = 0x10;
constexpr quint16 kTuyaTcpPort = 6668;
constexpr int kMaxDatagramBytes = 65536;

struct LocalNetInfo {
    QSet<QString> ownIps;
    QList<QHostAddress> broadcasts;
    QStringList subnets;
    QString preferredLocalIp;
};

bool isPrivateLanIp(const QString& ip);
LocalNetInfo collectLocalNetworkInfo();
QStringList readArpLanIps(const QSet<QString>& excludeIps, const QString& prefixFilter = {});
QStringList buildSubnetScanQueue(const QStringList& subnets, const QSet<QString>& ownIps,
                                 const QString& arpPrefixFilter = {});

inline void abortSocketQuietly(QAbstractSocket* sock) {
    if (sock && sock->state() != QAbstractSocket::UnconnectedState) {
        QSignalBlocker blocker(sock);
        sock->abort();
    }
}

inline void trimAsciiBounds(const char* data, qsizetype& start, qsizetype& end) {
    while (start < end && static_cast<unsigned char>(data[start]) <= ' ') ++start;
    while (end > start && static_cast<unsigned char>(data[end - 1]) <= ' ') --end;
}

} // namespace LanNetUtil
