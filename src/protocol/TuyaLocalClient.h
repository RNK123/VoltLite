#pragma once

#include "model/DeviceModels.h"
#include <QElapsedTimer>
#include <QHash>
#include <QHostAddress>
#include <QObject>
#include <QTcpSocket>
#include <QTimer>

struct DecodedPacket;

class TuyaLocalClient : public QObject {
    Q_OBJECT
public:
    explicit TuyaLocalClient(const DeviceConfig& config, QObject* parent = nullptr, quint16 port = 6668);
    ~TuyaLocalClient() override;

    void connectDevice();
    void disconnectDevice();
    void setPollingPaused(bool paused);
    void updateConfig(const DeviceConfig& config);
    void preWarm(int durationMs = 3500);
    void releaseWarmSocket();
    void refresh();
    void setDps(const QMap<int, QJsonValue>& dps);

    const DeviceRuntimeState& state() const { return m_state; }
    bool isActive() const { return m_active; }
    bool hasActiveSocket() const { return m_socket.state() != QAbstractSocket::UnconnectedState; }
    bool isSocketConnected() const { return m_socket.state() == QAbstractSocket::ConnectedState; }

signals:
    void stateChanged(const DeviceRuntimeState& state);
    void wrongIpOrKey();

private:
    void wireSignals();
    void startBurst();
    void startHandshake();
    void dispatchPostHandshake();
    void applyConnectedSocketOptions();
    void rearmQuickAck();
    void enterWarmIdle(int durationMs);
    void sendQuery(bool flushNow = true);
    void sendControlPending(bool flushNow = true);
    int sendFrame(int cmd, const QByteArray& payload, bool flushNow = true);
    void onReadyRead();
    bool handleV34NegResponse(const QByteArray& frame);
    bool processDecodedFrame(const DecodedPacket& dec);
    bool advanceBurstAfterFrame();
    int consumePendingRtt(int seqNo);
    void applyDps(const QMap<int, QJsonValue>& dps, int rttMs);
    void resetBurstState();
    void closeSocketQuietly();
    void finishBurstSuccess();
    void onBurstError(const QString& reason, bool isConnectionReset);
    bool restoreContendedControlDps(const QMap<int, QJsonValue>& unacked,
                                    bool isReset, bool wasVerified, bool wasInFlight);
    bool isSocketReadyForFrames() const;
    bool isWarmIdleUnencumbered() const;

    DeviceConfig m_config;
    DeviceRuntimeState m_state;
    QHostAddress m_hostAddr;
    QByteArray m_deviceIdUtf8;
    QByteArray m_v31QueryPayload;
    QByteArray m_baseKey;
    QByteArray m_sessionKey;
    QByteArray m_localNonce;
    QByteArray m_readBuffer;

    QTcpSocket m_socket;
    QTimer m_pollTimer;
    QTimer m_burstTimeoutTimer;
    QTimer m_closeGraceTimer;
    QTimer m_retryTimer;

    QHash<int, QElapsedTimer> m_pendingSeqs;
    QMap<int, QJsonValue> m_pendingDps;
    QMap<int, QJsonValue> m_inFlightControlDps;

    int m_seqNo = 1;
    int m_lastControlSeq = -1;
    int m_warmDurationMs = 3500;
    int m_burstRetryCount = 0;
    int m_consecutiveFailures = 0;
    quint16 m_port = 6668;

    bool m_active = false;
    bool m_pollingPaused = false;
    bool m_burstRunning = false;
    bool m_everConnected = false;
    bool m_sentControlInBurst = false;
    bool m_controlInFlight = false;
    bool m_releaseAfterControl = false;
    bool m_warmIdle = false;
    bool m_preWarmOnly = false;
    bool m_keepWarmAfterBurst = false;
    bool m_v34Negotiating = false;
    bool m_verified = false;
};
