#pragma once

#include "model/DeviceModels.h"
#include <QObject>
#include <QStringList>
#include <QUdpSocket>
#include <functional>
#include <optional>

namespace TuyaLanDiscovery {

bool isPrivateLanIp(const QString& ip);
QString findLocalWifiIpv4();
std::optional<DiscoveredTuyaDevice> parseUdpFrame(const QByteArray& data, bool encrypted, const QString& fallbackIp);

void probeLanPort6668(QObject* context, std::function<void(QStringList)> callback);
void verifyDeviceAtIp(QObject* context, const QString& ip, const QString& deviceId, const QString& localKey,
                      std::function<void(std::optional<TuyaProtocolVersion>)> callback);

class UdpScanner : public QObject {
    Q_OBJECT
public:
    explicit UdpScanner(QObject* parent = nullptr);
    ~UdpScanner() override;

    void start();
    void stop();
    bool isRunning() const { return m_running; }

signals:
    void deviceDiscovered(const DiscoveredTuyaDevice& device);

private:
    void readSocket(QUdpSocket* sock, bool encrypted);

    QUdpSocket* m_sock6666 = nullptr;
    QUdpSocket* m_sock6667 = nullptr;
    bool m_running = false;
};

} // namespace TuyaLanDiscovery
