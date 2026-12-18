#pragma once

#include "model/DeviceModels.h"
#include <QList>
#include <QObject>
#include <QString>
#include <QStringList>
#include <functional>

struct DiscoveredSyncPhone {
    QString ip;
    quint16 port = 47832;
    int deviceCount = 0;
    QStringList deviceNames;
};

class PhoneSyncClient {
public:
    static constexpr quint16 DEFAULT_SYNC_PORT = 47832;

    static bool parseSyncPayload(const QByteArray& json, QList<DeviceConfig>& outDevices);

    static void discoverPhonesIncremental(
        QObject* context,
        std::function<void(const DiscoveredSyncPhone&)> onFound,
        std::function<void()> onFinished);

    static void discoverPhonesOnLan(
        QObject* context,
        std::function<void(QList<DiscoveredSyncPhone>)> callback);

    static void fetchDevicesFromPhone(
        QObject* context,
        const QString& hostPort,
        std::function<void(bool ok, const QList<DeviceConfig>& devices, const QString& err)> callback);
};
