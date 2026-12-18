#include "protocol/LanWakePinger.h"
#include "util/LanNetUtil.h"

#include <QTimer>
#include <QUdpSocket>
#include <QVariant>

#ifdef Q_OS_LINUX
#include <arpa/inet.h>
#include <cerrno>
#include <netinet/in.h>
#include <netinet/ip.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

namespace {
// Tuned from live ESP8266 measurements on 192.168.1.12 (no TCP :6668 lock).
constexpr int kKeepAliveIntervalMs = 250; // Keeps cold TCP connect at ~8 ms vs 222 ms DTIM sleep
constexpr int kWakeBurstIntervalMs = 45;  // 3-pkt wake burst cuts cold click 138 ms -> ~15 ms
constexpr int kWakeBurstCount = 3;

#ifdef Q_OS_LINUX
constexpr uint8_t kIcmpEchoType = 8;
constexpr int kIcmpPacketBytes = 8;
constexpr int kIcmpRcvBufBytes = 4096;
constexpr int kMaxIcmpDrainReads = 16;
constexpr int kIcmpDrainBufBytes = 64;

void buildIcmpEchoRequest(uint16_t seq, uint8_t pkt[kIcmpPacketBytes]) {
    for (int i = 0; i < kIcmpPacketBytes; ++i) pkt[i] = 0;
    pkt[0] = kIcmpEchoType;
    pkt[6] = static_cast<uint8_t>((seq >> 8) & 0xFFU);
    pkt[7] = static_cast<uint8_t>(seq & 0xFFU);
    uint32_t sum = (static_cast<uint32_t>(kIcmpEchoType) << 8) + seq;
    sum = (sum & 0xFFFFU) + (sum >> 16);
    sum += (sum >> 16);
    const uint16_t csum = static_cast<uint16_t>(~sum);
    pkt[2] = static_cast<uint8_t>((csum >> 8) & 0xFFU);
    pkt[3] = static_cast<uint8_t>(csum & 0xFFU);
}
#endif
} // namespace

LanWakePinger::LanWakePinger(QObject* parent) : QObject(parent) {}

LanWakePinger::~LanWakePinger() {
    closeIcmpSocket();
}

void LanWakePinger::setTargets(QList<QHostAddress> targets) {
    m_targets = std::move(targets);
    if (m_targets.isEmpty()) stopWakeBurst();
    updateKeepAliveTimer();
}

void LanWakePinger::setKeepAliveEnabled(bool enabled) {
    if (m_keepAliveEnabled == enabled) return;
    m_keepAliveEnabled = enabled;
    updateKeepAliveTimer();
}

void LanWakePinger::setActive(bool active) {
    if (m_active == active) return;
    m_active = active;
    if (!m_active) stopWakeBurst();
    updateKeepAliveTimer();
}

void LanWakePinger::stopAll() {
    m_active = false;
    stopWakeBurst();
    if (m_keepAliveTimer) m_keepAliveTimer->stop();
}

void LanWakePinger::stopWakeBurst() {
    m_wakeBurstRemaining = 0;
    if (m_wakeBurstTimer) m_wakeBurstTimer->stop();
}

void LanWakePinger::triggerWakeBurst() {
    if (!m_active || m_targets.isEmpty()) return;
    if (m_wakeBurstTimer && m_wakeBurstTimer->isActive()) return;

    sendPings();
    m_wakeBurstRemaining = kWakeBurstCount - 1;
    if (!m_wakeBurstTimer) {
        m_wakeBurstTimer = new QTimer(this);
        m_wakeBurstTimer->setInterval(kWakeBurstIntervalMs);
        connect(m_wakeBurstTimer, &QTimer::timeout, this, [this]() {
            if (!m_active || m_wakeBurstRemaining <= 0) {
                stopWakeBurst();
                return;
            }
            sendPings();
            if (--m_wakeBurstRemaining <= 0) m_wakeBurstTimer->stop();
        });
    }
    m_wakeBurstTimer->start();
}

void LanWakePinger::updateKeepAliveTimer() {
    const bool shouldRun = m_keepAliveEnabled && m_active && !m_targets.isEmpty();
    if (shouldRun) {
        if (!m_keepAliveTimer) {
            m_keepAliveTimer = new QTimer(this);
            m_keepAliveTimer->setInterval(kKeepAliveIntervalMs);
            m_keepAliveTimer->setTimerType(Qt::CoarseTimer);
            connect(m_keepAliveTimer, &QTimer::timeout, this, &LanWakePinger::sendPings);
        }
        if (!m_keepAliveTimer->isActive()) m_keepAliveTimer->start();
    } else if (m_keepAliveTimer) {
        m_keepAliveTimer->stop();
    }
}

void LanWakePinger::sendPings() {
    if (m_targets.isEmpty()) return;
    if (!trySendIcmpEcho()) {
        sendUdpFallback();
    }
}

bool LanWakePinger::trySendIcmpEcho() {
#ifdef Q_OS_LINUX
    if (m_icmpUnavailable) return false;
    if (m_icmpFd < 0) {
        const int fd = ::socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, IPPROTO_ICMP);
        if (fd < 0) {
            m_icmpUnavailable = true;
            return false;
        }
        const int tos = IPTOS_LOWDELAY;
        ::setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, sizeof(tos));
        const int rcvBuf = kIcmpRcvBufBytes;
        ::setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));
        m_icmpFd = fd;
    }

    // Drain prior echo replies non-blockingly so the kernel receive buffer stays empty.
    char drain[kIcmpDrainBufBytes];
    for (int i = 0; i < kMaxIcmpDrainReads && ::recv(m_icmpFd, drain, sizeof(drain), MSG_DONTWAIT) > 0; ++i) {}

    uint8_t pkt[kIcmpPacketBytes];
    buildIcmpEchoRequest(m_icmpSeq++, pkt);

    for (const QHostAddress& addr : m_targets) {
        sockaddr_in dst{};
        dst.sin_family = AF_INET;
        dst.sin_addr.s_addr = htonl(addr.toIPv4Address());
        if (::sendto(m_icmpFd, pkt, sizeof(pkt), MSG_DONTWAIT,
                     reinterpret_cast<const sockaddr*>(&dst), sizeof(dst)) < 0 &&
            (errno == EACCES || errno == EPERM)) {
            m_icmpUnavailable = true;
            closeIcmpSocket();
            return false;
        }
    }
    return true;
#else
    return false;
#endif
}

void LanWakePinger::sendUdpFallback() {
    if (!m_udpSocket) {
        m_udpSocket = new QUdpSocket(this);
        m_udpSocket->setSocketOption(QAbstractSocket::TypeOfServiceOption, LanNetUtil::kLowDelayTos);
    }
    static const QByteArray kUdpPing(1, '\0');
    for (const QHostAddress& addr : m_targets) {
        m_udpSocket->writeDatagram(kUdpPing, addr, LanNetUtil::kTuyaTcpPort);
    }
}

void LanWakePinger::closeIcmpSocket() {
#ifdef Q_OS_LINUX
    if (m_icmpFd >= 0) {
        ::close(m_icmpFd);
        m_icmpFd = -1;
    }
#endif
}
