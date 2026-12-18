#pragma once

#include <QByteArray>
#include <cstdint>
#include <limits>

namespace TuyaCrypto {

QByteArray udpBroadcastKey();

inline constexpr int aesEcbEncryptedSize(int plainLen) {
    constexpr int kMaxPlain = std::numeric_limits<int>::max() - 16;
    return (plainLen >= 0 && plainLen <= kMaxPlain) ? ((plainLen / 16) + 1) * 16 : 0;
}

inline constexpr int base64EncodedSize(int rawLen) {
    constexpr int kMaxRaw = (std::numeric_limits<int>::max() / 4) * 3 - 2;
    return (rawLen > 0 && rawLen <= kMaxRaw) ? ((rawLen + 2) / 3) * 4 : 0;
}

int aesEcbEncryptInto(const char* data, int len, const QByteArray& key, char* out, int outCapacity);
QByteArray aesEcbEncrypt(const char* data, int len, const QByteArray& key);
QByteArray aesEcbEncrypt(const QByteArray& data, const QByteArray& key);

QByteArray aesEcbDecrypt(const char* data, int len, const QByteArray& key, bool* ok = nullptr);
QByteArray aesEcbDecrypt(const QByteArray& data, const QByteArray& key, bool* ok = nullptr);

QByteArray aesGcmEncrypt(const QByteArray& plaintext, const QByteArray& key, const QByteArray& iv, const QByteArray& aad = {});
QByteArray aesGcmDecrypt(const QByteArray& cipherWithTag, const QByteArray& key, const QByteArray& iv, const QByteArray& aad = {}, bool* ok = nullptr);

uint32_t crc32(const char* data, int len);
inline uint32_t crc32(const QByteArray& data) { return crc32(data.constData(), static_cast<int>(data.size())); }

bool hmacSha256Into(const char* data, int len, const QByteArray& key, unsigned char out[32]);
QByteArray hmacSha256(const char* data, int len, const QByteArray& key);
QByteArray hmacSha256(const QByteArray& data, const QByteArray& key);

bool constantTimeEquals(const void* a, const void* b, int len);
void tuyaV31SignatureHex(const char* b64, int b64Len, const char* key, int keyLen, char outHex16[16]);
int base64EncodeInto(const char* data, int len, char* out);
void fillRandomNonce16(QByteArray& out);
QByteArray deriveV34SessionKey(const QByteArray& localNonce, const QByteArray& remoteNonce, const QByteArray& baseKey);

QByteArray md5(const char* data, int len);
QByteArray md5(const QByteArray& data);
QByteArray sha256(const char* data, int len);
QByteArray sha256(const QByteArray& data);

} // namespace TuyaCrypto
