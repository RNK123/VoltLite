#pragma once

#include <QHostAddress>
#include <QList>
#include <QObject>
#include <cstdint>

class QTimer;
class QUdpSocket;

// Port-6668-free ESP8266 wake pinger & focused-only keep-alive.
// Prefers unprivileged Linux SOCK_DGRAM/IPPROTO_ICMP Echo (never locks TCP :6668)
// and falls back automatically to 1-byte UDP :6668 if EACCES/EPERM is returned.
class LanWakePinger : public QObject {
public:
    explicit LanWakePinger(QObject* parent = nullptr);
    ~LanWakePinger() override;

    void setTargets(QList<QHostAddress> targets);
    void setKeepAliveEnabled(bool enabled);
    bool isKeepAliveEnabled() const { return m_keepAliveEnabled; }
    void setActive(bool active);
    void triggerWakeBurst();
    void stopAll();

private:
    void stopWakeBurst();
    void updateKeepAliveTimer();
    void sendPings();
    bool trySendIcmpEcho();
    void sendUdpFallback();
    void closeIcmpSocket();

    QList<QHostAddress> m_targets;
    QTimer* m_keepAliveTimer = nullptr;
    QTimer* m_wakeBurstTimer = nullptr;
    QUdpSocket* m_udpSocket = nullptr;
    int m_icmpFd = -1;
    int m_wakeBurstRemaining = 0;
    uint16_t m_icmpSeq = 1;
    bool m_keepAliveEnabled = false;
    bool m_active = false;
    bool m_icmpUnavailable = false;
};
