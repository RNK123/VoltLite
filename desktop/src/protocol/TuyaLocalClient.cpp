#include "protocol/TuyaLocalClient.h"
#include "protocol/TuyaCrypto.h"
#include "protocol/TuyaPacket.h"
#include "util/LanNetUtil.h"

#include <QDateTime>
#include <QNetworkProxy>
#include <QRandomGenerator>

#ifdef Q_OS_LINUX
#include <netinet/in.h>
#include <netinet/ip.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#endif

namespace {

constexpr int kDefaultPollIntervalMs = 8000;
constexpr int kBurstTimeoutMs = 1200;
constexpr int kControlWarmMs = 3500;
constexpr int kMinPreWarmMs = 200;
constexpr int kMaxPreWarmMs = 8000;
constexpr int kTcpUserTimeoutMs = 1500;
constexpr int kMaxReadBufferBytes = 65536;
constexpr int kReadBufferShrinkBytes = 4096;
constexpr int kTuyaKeyLength = 16;
constexpr int kMaxPendingSeqs = 32;
constexpr int kMaxLocalLatencyMs = 999;
constexpr int kMaxControlRetries = 3;
constexpr int kMaxQueryRetries = 2;
constexpr int kOfflineFailureThreshold = 3;

int computeRetryJitterMs(int attempt) {
    auto* rng = QRandomGenerator::global();
    if (attempt == 1) return 15 + static_cast<int>(rng->bounded(25));
    if (attempt == 2) return 35 + static_cast<int>(rng->bounded(35));
    return 80 + static_cast<int>(rng->bounded(70));
}

bool readIntDp(const QMap<int, QJsonValue>& dps, int dpId, int& out) {
    const auto it = dps.constFind(dpId);
    if (it == dps.constEnd() || !it.value().isDouble()) return false;
    out = it.value().toInt();
    return true;
}

} // namespace

TuyaLocalClient::TuyaLocalClient(const DeviceConfig& config, QObject* parent, quint16 port)
    : QObject(parent), m_port(port) {
    updateConfig(config);

    m_baseKey = config.localKey.toUtf8().left(kTuyaKeyLength);
    if (m_baseKey.size() < kTuyaKeyLength) {
        m_baseKey.append(kTuyaKeyLength - m_baseKey.size(), '\0');
    }
    m_sessionKey = m_baseKey;

    for (const auto& ch : config.channels) {
        m_state.channelStates.insert(ch.dpId, false);
    }

    // Bypass system proxy factories and pre-configure TCP_NODELAY + IPTOS_LOWDELAY (0x10).
    // Avoid DSCP EF (0xb8) / SO_PRIORITY=6: WMM AC_VO regressed tail latency on ESP8266.
    m_socket.setProxy(QNetworkProxy::NoProxy);
    m_socket.setSocketOption(QAbstractSocket::LowDelayOption, 1);
    m_socket.setSocketOption(QAbstractSocket::TypeOfServiceOption, LanNetUtil::kLowDelayTos);

    m_pollTimer.setInterval(kDefaultPollIntervalMs);
    m_pollTimer.setTimerType(Qt::CoarseTimer);
    m_burstTimeoutTimer.setSingleShot(true);
    m_closeGraceTimer.setSingleShot(true);
    m_closeGraceTimer.setTimerType(Qt::CoarseTimer);
    m_retryTimer.setSingleShot(true);

    wireSignals();
}

TuyaLocalClient::~TuyaLocalClient() {
    disconnectDevice();
    m_baseKey.fill('\0');
    m_sessionKey.fill('\0');
    m_localNonce.fill('\0');
}

void TuyaLocalClient::wireSignals() {
    connect(&m_socket, &QTcpSocket::connected, this, &TuyaLocalClient::startHandshake);
    connect(&m_socket, &QTcpSocket::readyRead, this, &TuyaLocalClient::onReadyRead);
    connect(&m_socket, &QTcpSocket::disconnected, this, [this]() {
        if (isWarmIdleUnencumbered()) {
            finishBurstSuccess();
        } else if (m_burstRunning) {
            onBurstError(QStringLiteral("Connexion interrompue"), /*isConnectionReset=*/true);
        }
    });
    connect(&m_socket, &QTcpSocket::errorOccurred, this, [this](QAbstractSocket::SocketError err) {
        if (isWarmIdleUnencumbered()) {
            finishBurstSuccess();
        } else if (m_burstRunning) {
            const bool isReset = (err == QAbstractSocket::RemoteHostClosedError ||
                                  err == QAbstractSocket::ConnectionRefusedError);
            onBurstError(m_socket.errorString(), isReset);
        }
    });
    connect(&m_burstTimeoutTimer, &QTimer::timeout, this, [this]() {
        if (m_burstRunning && (!m_warmIdle || m_controlInFlight)) {
            onBurstError(QStringLiteral("Délai dépassé"), /*isConnectionReset=*/false);
        }
    });
    connect(&m_closeGraceTimer, &QTimer::timeout, this, [this]() {
        if (m_burstRunning && isWarmIdleUnencumbered()) finishBurstSuccess();
    });
    connect(&m_retryTimer, &QTimer::timeout, this, &TuyaLocalClient::startBurst);
    connect(&m_pollTimer, &QTimer::timeout, this, [this]() {
        if (!m_active || m_pollingPaused) return;
        if (!m_burstRunning) startBurst();
        else if (m_warmIdle && isSocketReadyForFrames()) sendQuery(true);
    });
}

bool TuyaLocalClient::isSocketReadyForFrames() const {
    return m_burstRunning && !m_v34Negotiating && m_socket.state() == QAbstractSocket::ConnectedState;
}

bool TuyaLocalClient::isWarmIdleUnencumbered() const {
    return m_warmIdle && !m_controlInFlight && m_pendingDps.isEmpty();
}

void TuyaLocalClient::applyConnectedSocketOptions() {
    m_socket.setSocketOption(QAbstractSocket::LowDelayOption, 1);
#ifdef Q_OS_LINUX
    const qintptr fd = m_socket.socketDescriptor();
    if (fd != -1) {
        const int s = static_cast<int>(fd);
        const int one = 1;
        ::setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        ::setsockopt(s, IPPROTO_TCP, TCP_QUICKACK, &one, sizeof(one));
        const int tos = IPTOS_LOWDELAY;
        ::setsockopt(s, IPPROTO_IP, IP_TOS, &tos, sizeof(tos));
#ifdef TCP_USER_TIMEOUT
        const unsigned int timeoutMs = kTcpUserTimeoutMs;
        ::setsockopt(s, IPPROTO_TCP, TCP_USER_TIMEOUT, &timeoutMs, sizeof(timeoutMs));
#endif
    }
#else
    m_socket.setSocketOption(QAbstractSocket::TypeOfServiceOption, LanNetUtil::kLowDelayTos);
#endif
}

void TuyaLocalClient::rearmQuickAck() {
#ifdef Q_OS_LINUX
    const qintptr fd = m_socket.socketDescriptor();
    if (fd != -1) {
        const int one = 1;
        ::setsockopt(static_cast<int>(fd), IPPROTO_TCP, TCP_QUICKACK, &one, sizeof(one));
    }
#endif
}

void TuyaLocalClient::closeSocketQuietly() {
    // Abort sends RST to free the lwIP single-client slot immediately without FIN-WAIT-2.
    LanNetUtil::abortSocketQuietly(&m_socket);
    if (m_readBuffer.capacity() > kReadBufferShrinkBytes) {
        m_readBuffer.clear();
        m_readBuffer.squeeze();
    } else {
        m_readBuffer.clear();
    }
}

void TuyaLocalClient::resetBurstState() {
    m_burstTimeoutTimer.stop();
    m_closeGraceTimer.stop();
    m_burstRunning = false;
    m_warmIdle = false;
    m_controlInFlight = false;
    m_releaseAfterControl = false;
    m_preWarmOnly = false;
    m_keepWarmAfterBurst = false;
    m_v34Negotiating = false;
    m_pendingSeqs.clear();
}

void TuyaLocalClient::updateConfig(const DeviceConfig& config) {
    m_config = config;
    m_deviceIdUtf8 = config.deviceId.toUtf8();
    m_v31QueryPayload = (config.protocolVersion == TuyaProtocolVersion::V3_1)
                            ? TuyaPacket::buildV31QueryJsonUtf8(m_deviceIdUtf8)
                            : QByteArray{};
    m_hostAddr.setAddress(config.ip.trimmed());
}

void TuyaLocalClient::connectDevice() {
    m_active = true;
    m_consecutiveFailures = 0;
    m_burstRetryCount = 0;
    if (m_pollingPaused) return;

    m_pollTimer.start();
    if (!m_everConnected) {
        m_state.connectionState = ConnectionState::Connecting;
        m_state.errorMessage.clear();
        emit stateChanged(m_state);
    }
    startBurst();
}

void TuyaLocalClient::setPollingPaused(bool paused) {
    if (m_pollingPaused == paused) return;
    m_pollingPaused = paused;
    if (paused) {
        m_pollTimer.stop();
        m_keepWarmAfterBurst = false;
        if (m_pendingDps.isEmpty()) m_retryTimer.stop();
        if (m_burstRunning) {
            if (m_controlInFlight || !m_pendingDps.isEmpty()) {
                m_releaseAfterControl = true;
                m_closeGraceTimer.stop();
            } else {
                finishBurstSuccess();
            }
        }
    } else if (m_active) {
        m_releaseAfterControl = false;
        m_consecutiveFailures = 0;
        m_pollTimer.start();
        refresh();
    }
}

void TuyaLocalClient::disconnectDevice() {
    m_active = false;
    m_pollTimer.stop();
    m_retryTimer.stop();
    resetBurstState();
    m_pendingDps.clear();
    m_inFlightControlDps.clear();
    closeSocketQuietly();
}

void TuyaLocalClient::preWarm(int durationMs) {
    if (!m_active || m_pollingPaused) return;
    const int clamped = qBound(kMinPreWarmMs, durationMs, kMaxPreWarmMs);
    m_releaseAfterControl = false;
    m_keepWarmAfterBurst = true;

    if (isSocketReadyForFrames() && (m_verified || m_warmIdle)) {
        const int rem = m_closeGraceTimer.isActive() ? m_closeGraceTimer.remainingTime() : 0;
        if (clamped > rem) m_closeGraceTimer.start(clamped);
        return;
    }
    if (m_burstRunning) {
        if (clamped > m_warmDurationMs) m_warmDurationMs = clamped;
        return;
    }
    m_preWarmOnly = true;
    m_warmDurationMs = clamped;
    startBurst();
}

void TuyaLocalClient::releaseWarmSocket() {
    m_keepWarmAfterBurst = false;
    if (!m_burstRunning) {
        if (m_preWarmOnly && m_pendingDps.isEmpty()) m_retryTimer.stop();
        return;
    }
    if (m_controlInFlight || !m_pendingDps.isEmpty()) {
        m_releaseAfterControl = true;
        m_closeGraceTimer.stop();
        return;
    }
    if (m_warmIdle || m_preWarmOnly) {
        finishBurstSuccess();
    }
}

void TuyaLocalClient::refresh() {
    if (!m_active || m_pollingPaused) return;
    m_preWarmOnly = false;
    if (isSocketReadyForFrames() && (m_verified || m_warmIdle)) {
        sendQuery(true);
    } else if (!m_burstRunning) {
        startBurst();
    }
}

void TuyaLocalClient::setDps(const QMap<int, QJsonValue>& dps) {
    if (dps.isEmpty()) return;
    m_preWarmOnly = false;
    m_releaseAfterControl = m_pollingPaused;

    for (auto it = dps.constBegin(); it != dps.constEnd(); ++it) {
        m_pendingDps.insert(it.key(), it.value());
    }

    // Write packet (or initiate TCP SYN) BEFORE synchronous optimistic UI signal emission.
    if (isSocketReadyForFrames()) {
        sendControlPending(true);
    } else {
        if (!m_active) {
            m_active = true;
            if (!m_pollingPaused) m_pollTimer.start();
        }
        startBurst();
    }

    applyDps(dps, -1);
}

void TuyaLocalClient::startBurst() {
    if (!m_active || m_burstRunning) return;
    m_retryTimer.stop();
    m_closeGraceTimer.stop();
    m_burstRunning = true;
    m_warmIdle = false;
    m_verified = false;
    m_v34Negotiating = false;
    m_sentControlInBurst = false;
    m_controlInFlight = false;
    m_lastControlSeq = -1;
    m_pendingSeqs.clear();
    m_inFlightControlDps.clear();
    m_sessionKey = m_baseKey;
    closeSocketQuietly();

    m_burstTimeoutTimer.start(kBurstTimeoutMs);
    if (!m_hostAddr.isNull()) m_socket.connectToHost(m_hostAddr, m_port);
    else m_socket.connectToHost(m_config.ip, m_port);
}

void TuyaLocalClient::startHandshake() {
    applyConnectedSocketOptions();

    // lwIP backlog on Tuya accepts a 2nd client before RSTing it; do NOT mark m_verified yet.
    if (m_config.protocolVersion == TuyaProtocolVersion::V3_4) {
        m_v34Negotiating = true;
        TuyaCrypto::fillRandomNonce16(m_localNonce);
        sendFrame(TuyaPacket::CMD_SESS_KEY_NEG_START, m_localNonce, true);
        return;
    }
    dispatchPostHandshake();
}

void TuyaLocalClient::dispatchPostHandshake() {
    if (!m_pendingDps.isEmpty()) sendControlPending(true);
    else if (m_preWarmOnly) enterWarmIdle(m_warmDurationMs);
    else sendQuery(true);
}

void TuyaLocalClient::enterWarmIdle(int durationMs) {
    m_warmIdle = true;
    m_burstTimeoutTimer.stop();
    m_closeGraceTimer.start(qBound(kMinPreWarmMs, durationMs, kMaxPreWarmMs));
}

void TuyaLocalClient::sendQuery(bool flushNow) {
    if (m_socket.state() != QAbstractSocket::ConnectedState) return;
    if (m_config.protocolVersion == TuyaProtocolVersion::V3_1) {
        sendFrame(TuyaPacket::CMD_DP_QUERY, m_v31QueryPayload, flushNow);
        return;
    }
    const int cmd = (m_config.protocolVersion == TuyaProtocolVersion::V3_4)
                        ? TuyaPacket::CMD_DP_QUERY_NEW
                        : TuyaPacket::CMD_DP_QUERY;
    sendFrame(cmd, TuyaPacket::buildQueryJsonUtf8(m_deviceIdUtf8, QDateTime::currentSecsSinceEpoch()), flushNow);
}

void TuyaLocalClient::sendControlPending(bool flushNow) {
    if (m_pendingDps.isEmpty() || m_socket.state() != QAbstractSocket::ConnectedState) return;
    QMap<int, QJsonValue> toSend;
    toSend.swap(m_pendingDps);
    // Retain unacked DPs so unverified lwIP RST contention never drops a user press.
    for (auto it = toSend.constBegin(); it != toSend.constEnd(); ++it) {
        m_inFlightControlDps.insert(it.key(), it.value());
    }
    m_sentControlInBurst = true;
    m_controlInFlight = true;
    m_warmIdle = false;
    m_closeGraceTimer.stop();
    m_burstTimeoutTimer.start(kBurstTimeoutMs);

    const bool isV34 = (m_config.protocolVersion == TuyaProtocolVersion::V3_4);
    const int cmd = isV34 ? TuyaPacket::CMD_CONTROL_NEW : TuyaPacket::CMD_CONTROL;
    const QByteArray json = TuyaPacket::buildControlJsonUtf8(
        m_deviceIdUtf8, toSend, QDateTime::currentSecsSinceEpoch(), isV34);
    m_lastControlSeq = sendFrame(cmd, json, flushNow);
}

int TuyaLocalClient::sendFrame(int cmd, const QByteArray& payload, bool flushNow) {
    if (m_socket.state() != QAbstractSocket::ConnectedState) return -1;
    const int seq = m_seqNo++;
    QByteArray frame;
    switch (m_config.protocolVersion) {
        case TuyaProtocolVersion::V3_1: frame = TuyaPacket::encodeV31(seq, cmd, payload, m_sessionKey); break;
        case TuyaProtocolVersion::V3_3: frame = TuyaPacket::encodeV33(seq, cmd, payload, m_sessionKey); break;
        case TuyaProtocolVersion::V3_4: frame = TuyaPacket::encodeV34(seq, cmd, payload, m_sessionKey); break;
    }
    if (m_pendingSeqs.size() > kMaxPendingSeqs) m_pendingSeqs.clear();
    QElapsedTimer t;
    t.start();
    m_pendingSeqs.insert(seq, t);
    m_socket.write(frame);
    if (flushNow) m_socket.flush();
    return seq;
}

void TuyaLocalClient::onReadyRead() {
    if (m_readBuffer.isEmpty()) m_readBuffer = m_socket.readAll();
    else m_readBuffer.append(m_socket.readAll());
    rearmQuickAck();

    while (auto frameOpt = TuyaPacket::extractCompleteFrame(m_readBuffer)) {
        if (m_v34Negotiating && handleV34NegResponse(*frameOpt)) continue;

        const auto dec = TuyaPacket::decode(*frameOpt, m_sessionKey, m_config.protocolVersion);
        if (!dec) continue;
        if (!processDecodedFrame(*dec)) return;
        if (!advanceBurstAfterFrame()) return;
    }
    if (m_readBuffer.size() > kMaxReadBufferBytes) m_readBuffer.clear();
}

bool TuyaLocalClient::handleV34NegResponse(const QByteArray& frame) {
    const auto dec = TuyaPacket::decode(frame, m_baseKey, TuyaProtocolVersion::V3_4);
    if (!dec || dec->cmd != TuyaPacket::CMD_SESS_KEY_NEG_RESP || dec->rawPayload.size() < kTuyaKeyLength) {
        return false;
    }
    const QByteArray rNonce = dec->rawPayload.left(kTuyaKeyLength);
    const QByteArray finishPayload = TuyaCrypto::hmacSha256(rNonce, m_baseKey);
    const bool pipelineNext = !m_pendingDps.isEmpty() || !m_preWarmOnly;
    sendFrame(TuyaPacket::CMD_SESS_KEY_NEG_FINISH, finishPayload, !pipelineNext);

    m_sessionKey = TuyaCrypto::deriveV34SessionKey(m_localNonce, rNonce, m_baseKey);
    m_v34Negotiating = false;
    m_verified = true;
    dispatchPostHandshake();
    return true;
}

int TuyaLocalClient::consumePendingRtt(int seqNo) {
    const auto seqIt = m_pendingSeqs.find(seqNo);
    if (seqIt == m_pendingSeqs.end()) return -1;
    const int rtt = qBound(1, static_cast<int>(seqIt.value().elapsed()), kMaxLocalLatencyMs);
    m_pendingSeqs.erase(seqIt);
    return rtt;
}

bool TuyaLocalClient::processDecodedFrame(const DecodedPacket& dec) {
    const int rtt = consumePendingRtt(dec.seqNo);

    if (m_controlInFlight &&
        (dec.seqNo == m_lastControlSeq ||
         (dec.seqNo == 0 && dec.cmd == TuyaPacket::CMD_STATUS && m_socket.bytesToWrite() == 0))) {
        m_controlInFlight = false;
        m_inFlightControlDps.clear();
    }

    QString respDevId;
    QMap<int, QJsonValue> dps;
    const bool hasJson = (dec.returnCode == 0 && !dec.rawPayload.isEmpty() &&
                          TuyaPacket::parsePayloadJson(dec.rawPayload, respDevId, dps));
    if (hasJson && !respDevId.isEmpty() && respDevId != m_config.deviceId) {
        emit wrongIpOrKey();
        onBurstError(QStringLiteral("IP appartient à un autre appareil"), /*isConnectionReset=*/false);
        return false;
    }

    const bool stateFlip = (m_state.connectionState != ConnectionState::Connected || !m_state.errorMessage.isEmpty());
    m_verified = true;
    m_everConnected = true;
    m_consecutiveFailures = 0;
    m_burstRetryCount = 0;
    m_state.connectionState = ConnectionState::Connected;
    m_state.errorMessage.clear();

    if (hasJson && !dps.isEmpty()) {
        applyDps(dps, rtt);
    } else if (stateFlip || (rtt >= 0 && rtt != m_state.latencyMs)) {
        if (rtt >= 0) m_state.latencyMs = rtt;
        emit stateChanged(m_state);
    }
    return true;
}

bool TuyaLocalClient::advanceBurstAfterFrame() {
    if (!m_pendingDps.isEmpty()) {
        sendControlPending(true);
        return true;
    }
    if ((m_releaseAfterControl || m_pollingPaused) && !m_controlInFlight) {
        finishBurstSuccess();
        return false;
    }
    if (m_sentControlInBurst) {
        if (!m_controlInFlight) enterWarmIdle(kControlWarmMs);
        return true;
    }
    if (m_preWarmOnly || m_keepWarmAfterBurst) {
        enterWarmIdle(m_warmDurationMs);
        return true;
    }
    finishBurstSuccess();
    return false;
}

void TuyaLocalClient::applyDps(const QMap<int, QJsonValue>& dps, int rttMs) {
    for (auto it = dps.constBegin(); it != dps.constEnd(); ++it) {
        m_state.dps.insert(it.key(), it.value());
    }
    for (const auto& ch : m_config.channels) {
        const auto it = dps.constFind(ch.dpId);
        if (it != dps.constEnd() && it.value().isBool()) {
            m_state.channelStates.insert(ch.dpId, it.value().toBool());
        }
    }
    int rawVal = 0;
    if (readIntDp(dps, m_config.powerDp, rawVal)) m_state.power.recordWatts(rawVal / 10.0);
    if (readIntDp(dps, m_config.voltageDp, rawVal)) m_state.power.voltage = rawVal / 10.0;
    if (readIntDp(dps, m_config.currentDp, rawVal)) m_state.power.currentMa = rawVal;
    if (readIntDp(dps, m_config.countdownDp, rawVal)) m_state.countdownSeconds.insert(1, rawVal);

    if (readIntDp(dps, m_config.shutterCurrentPosDp, rawVal) ||
        readIntDp(dps, m_config.shutterPositionDp, rawVal)) {
        m_state.shutterPosition = qBound(0, rawVal, 100);
    }
    if (const auto it = dps.constFind(m_config.shutterControlDp); it != dps.constEnd()) {
        m_state.shutterMoving = m_config.resolveShutterDirection(it.value().toString(), m_state.shutterMoving);
    }
    if (rttMs >= 0) m_state.latencyMs = rttMs;
    emit stateChanged(m_state);
}

void TuyaLocalClient::finishBurstSuccess() {
    resetBurstState();
    m_inFlightControlDps.clear();
    closeSocketQuietly();
}

bool TuyaLocalClient::restoreContendedControlDps(const QMap<int, QJsonValue>& unacked,
                                                 bool isReset, bool wasVerified, bool wasInFlight) {
    // Tuya lwIP backlog accepts a 2nd concurrent TCP client then immediately sends RST (ECONNRESET)
    // before any app frame. Only restore on unverified reset (never on timeout or verified socket).
    if (!isReset || wasVerified || !wasInFlight || unacked.isEmpty()) return false;
    for (auto it = unacked.constBegin(); it != unacked.constEnd(); ++it) {
        if (!m_pendingDps.contains(it.key())) {
            m_pendingDps.insert(it.key(), it.value());
        }
    }
    return true;
}

void TuyaLocalClient::onBurstError(const QString& reason, bool isConnectionReset) {
    const bool wasPreWarmOnly = m_preWarmOnly;
    const bool hadSentControl = m_sentControlInBurst;
    const bool wasVerified = m_verified;
    const bool wasControlInFlight = m_controlInFlight;
    QMap<int, QJsonValue> unackedDps;
    unackedDps.swap(m_inFlightControlDps);

    resetBurstState();
    closeSocketQuietly();

    const bool restored = restoreContendedControlDps(unackedDps, isConnectionReset, wasVerified, wasControlInFlight);
    if ((wasPreWarmOnly || (hadSentControl && wasVerified)) && m_pendingDps.isEmpty()) {
        return;
    }
    if (!m_active || (m_pollingPaused && m_pendingDps.isEmpty())) {
        m_pendingDps.clear();
        return;
    }

    const int maxRetries = m_pendingDps.isEmpty() ? kMaxQueryRetries : kMaxControlRetries;
    if ((!hadSentControl || restored) && m_burstRetryCount < maxRetries) {
        m_retryTimer.start(computeRetryJitterMs(++m_burstRetryCount));
        return;
    }

    // Clear expired pending commands so a stale shutter move never fires on a later poll tick.
    m_pendingDps.clear();
    m_burstRetryCount = 0;
    if (++m_consecutiveFailures >= kOfflineFailureThreshold) {
        if (m_consecutiveFailures == kOfflineFailureThreshold) emit wrongIpOrKey();
        if (m_state.connectionState != ConnectionState::Offline || m_state.errorMessage != reason) {
            m_state.connectionState = ConnectionState::Offline;
            m_state.errorMessage = reason;
            emit stateChanged(m_state);
        }
    }
}
