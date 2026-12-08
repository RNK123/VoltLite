#include "protocol/TuyaCrypto.h"

#include <QRandomGenerator>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/params.h>
#include <algorithm>
#include <array>
#include <cstring>

namespace TuyaCrypto {

namespace {

constexpr std::array<uint32_t, 256> makeCrc32Table() {
    std::array<uint32_t, 256> table{};
    for (uint32_t i = 0; i < 256; ++i) {
        uint32_t c = i;
        for (int k = 0; k < 8; ++k) {
            c = (c & 1U) ? (0xEDB88320U ^ (c >> 1)) : (c >> 1);
        }
        table[i] = c;
    }
    return table;
}

constexpr auto kCrc32Table = makeCrc32Table();
constexpr char kHexLower[16] = {'0', '1', '2', '3', '4', '5', '6', '7',
                                '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'};

inline void copyKey16(const QByteArray& key, unsigned char out[16]) {
    const int n = static_cast<int>(std::min<qsizetype>(key.size(), 16));
    if (n > 0) std::memcpy(out, key.constData(), static_cast<size_t>(n));
    if (n < 16) std::memset(out + n, 0, static_cast<size_t>(16 - n));
}

struct EcbCtx {
    EVP_CIPHER_CTX* ctx = nullptr;
    unsigned char cachedKey[16]{};
    bool encrypt = true;
    bool hasKey = false;

    explicit EcbCtx(bool isEncrypt) : encrypt(isEncrypt) {}
    ~EcbCtx() {
        if (ctx) EVP_CIPHER_CTX_free(ctx);
        OPENSSL_cleanse(cachedKey, sizeof(cachedKey));
    }

    void invalidate() {
        hasKey = false;
        OPENSSL_cleanse(cachedKey, sizeof(cachedKey));
        if (ctx) EVP_CIPHER_CTX_reset(ctx);
    }

    bool prepare(const unsigned char k[16]) {
        if (!ctx) {
            ctx = EVP_CIPHER_CTX_new();
            if (!ctx) return false;
        }
        if (!hasKey || std::memcmp(cachedKey, k, 16) != 0) {
            const int ok = encrypt
                ? EVP_EncryptInit_ex(ctx, EVP_aes_128_ecb(), nullptr, k, nullptr)
                : EVP_DecryptInit_ex(ctx, EVP_aes_128_ecb(), nullptr, k, nullptr);
            if (ok != 1) {
                invalidate();
                return false;
            }
            std::memcpy(cachedKey, k, 16);
            hasKey = true;
        } else {
            const int ok = encrypt
                ? EVP_EncryptInit_ex(ctx, nullptr, nullptr, nullptr, nullptr)
                : EVP_DecryptInit_ex(ctx, nullptr, nullptr, nullptr, nullptr);
            if (ok != 1) {
                invalidate();
                return false;
            }
        }
        return true;
    }
};

struct GcmCtx {
    EVP_CIPHER_CTX* ctx = nullptr;
    bool encrypt = true;
    bool initialized = false;
    int lastIvLen = -1;

    explicit GcmCtx(bool isEncrypt) : encrypt(isEncrypt) {}
    ~GcmCtx() {
        if (ctx) EVP_CIPHER_CTX_free(ctx);
    }

    void invalidate() {
        initialized = false;
        lastIvLen = -1;
        if (ctx) EVP_CIPHER_CTX_reset(ctx);
    }

    bool prepare(const unsigned char k[16], const unsigned char* iv, int ivLen) {
        if (ivLen <= 0) return false;
        if (!ctx) {
            ctx = EVP_CIPHER_CTX_new();
            if (!ctx) return false;
        }
        if (!initialized) {
            const int ok = encrypt
                ? EVP_EncryptInit_ex(ctx, EVP_aes_128_gcm(), nullptr, nullptr, nullptr)
                : EVP_DecryptInit_ex(ctx, EVP_aes_128_gcm(), nullptr, nullptr, nullptr);
            if (ok != 1) {
                invalidate();
                return false;
            }
            initialized = true;
        }
        if (lastIvLen != ivLen) {
            if (EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, ivLen, nullptr) != 1) {
                invalidate();
                return false;
            }
            lastIvLen = ivLen;
        }
        const int ok = encrypt
            ? EVP_EncryptInit_ex(ctx, nullptr, nullptr, k, iv)
            : EVP_DecryptInit_ex(ctx, nullptr, nullptr, k, iv);
        if (ok != 1) {
            invalidate();
            return false;
        }
        return true;
    }
};

struct MdCtx {
    EVP_MD_CTX* ctx = nullptr;
    ~MdCtx() {
        if (ctx) EVP_MD_CTX_free(ctx);
    }
    EVP_MD_CTX* get() {
        if (!ctx) ctx = EVP_MD_CTX_new();
        return ctx;
    }
};

struct HmacSha256Ctx {
    EVP_MAC* mac = nullptr;
    EVP_MAC_CTX* ctx = nullptr;

    ~HmacSha256Ctx() {
        if (ctx) EVP_MAC_CTX_free(ctx);
        if (mac) EVP_MAC_free(mac);
    }

    bool compute(const char* data, int len, const char* key, int keyLen, unsigned char out[32]) {
        if (len < 0 || keyLen < 0) return false;
        if (!ctx) {
            mac = EVP_MAC_fetch(nullptr, "HMAC", nullptr);
            if (!mac) return false;
            ctx = EVP_MAC_CTX_new(mac);
            if (!ctx) return false;
            char digestName[] = "SHA256";
            OSSL_PARAM params[] = {
                OSSL_PARAM_construct_utf8_string("digest", digestName, 0),
                OSSL_PARAM_construct_end()
            };
            if (EVP_MAC_CTX_set_params(ctx, params) != 1) {
                EVP_MAC_CTX_free(ctx);
                ctx = nullptr;
                return false;
            }
        }
        static const unsigned char kEmpty = 0;
        const unsigned char* keyPtr = (keyLen > 0) ? reinterpret_cast<const unsigned char*>(key) : &kEmpty;
        if (EVP_MAC_init(ctx, keyPtr, static_cast<size_t>(keyLen), nullptr) != 1) {
            return false;
        }
        if (len > 0 && EVP_MAC_update(ctx, reinterpret_cast<const unsigned char*>(data),
                                      static_cast<size_t>(len)) != 1) {
            return false;
        }
        size_t outLen = 0;
        return EVP_MAC_final(ctx, out, &outLen, 32) == 1 && outLen == 32;
    }
};

QByteArray digestWith(const EVP_MD* md, const char* data, int len) {
    if (len < 0) return {};
    thread_local MdCtx mdCtx;
    EVP_MD_CTX* ctx = mdCtx.get();
    if (!ctx) return {};

    QByteArray out(EVP_MD_size(md), Qt::Uninitialized);
    unsigned int outLen = 0;
    if (EVP_DigestInit_ex(ctx, md, nullptr) != 1) return {};
    if (len > 0 && EVP_DigestUpdate(ctx, data, static_cast<size_t>(len)) != 1) return {};
    if (EVP_DigestFinal_ex(ctx, reinterpret_cast<unsigned char*>(out.data()), &outLen) != 1) return {};
    out.resize(static_cast<qsizetype>(outLen));
    return out;
}

} // namespace

QByteArray udpBroadcastKey() {
    static const QByteArray key = md5(QByteArrayLiteral("yGAdlopoPVldABfn"));
    return key;
}

int aesEcbEncryptInto(const char* data, int len, const QByteArray& key, char* out, int outCapacity) {
    const int needed = aesEcbEncryptedSize(len);
    if (len < 0 || needed <= 0 || !out || outCapacity < needed || (len > 0 && !data)) return -1;
    unsigned char k[16];
    copyKey16(key, k);

    thread_local EcbCtx encCtx(true);
    if (!encCtx.prepare(k)) {
        OPENSSL_cleanse(k, sizeof(k));
        return -1;
    }
    OPENSSL_cleanse(k, sizeof(k));

    int len1 = 0;
    int len2 = 0;
    auto* dst = reinterpret_cast<unsigned char*>(out);
    if (len > 0 && EVP_EncryptUpdate(encCtx.ctx, dst, &len1,
                                     reinterpret_cast<const unsigned char*>(data), len) != 1) {
        encCtx.invalidate();
        return -1;
    }
    if (EVP_EncryptFinal_ex(encCtx.ctx, dst + len1, &len2) != 1) {
        encCtx.invalidate();
        return -1;
    }
    return len1 + len2;
}

QByteArray aesEcbEncrypt(const char* data, int len, const QByteArray& key) {
    if (len < 0) return {};
    const int cap = aesEcbEncryptedSize(len);
    QByteArray out(cap, Qt::Uninitialized);
    const int written = aesEcbEncryptInto(data, len, key, out.data(), cap);
    if (written < 0) return {};
    out.resize(written);
    return out;
}

QByteArray aesEcbEncrypt(const QByteArray& data, const QByteArray& key) {
    return aesEcbEncrypt(data.constData(), static_cast<int>(data.size()), key);
}

QByteArray aesEcbDecrypt(const char* data, int len, const QByteArray& key, bool* ok) {
    if (ok) *ok = false;
    constexpr int kMaxCipher = std::numeric_limits<int>::max() - 16;
    if (!data || len <= 0 || len > kMaxCipher || (len % 16) != 0) return {};

    unsigned char k[16];
    copyKey16(key, k);

    thread_local EcbCtx decCtx(false);
    if (!decCtx.prepare(k)) {
        OPENSSL_cleanse(k, sizeof(k));
        return {};
    }
    OPENSSL_cleanse(k, sizeof(k));

    QByteArray out(len + 16, Qt::Uninitialized);
    int len1 = 0;
    int len2 = 0;
    auto* dst = reinterpret_cast<unsigned char*>(out.data());
    const int uOk = EVP_DecryptUpdate(decCtx.ctx, dst, &len1,
                                      reinterpret_cast<const unsigned char*>(data), len);
    const int fOk = (uOk == 1) ? EVP_DecryptFinal_ex(decCtx.ctx, dst + len1, &len2) : 0;
    if (uOk != 1 || fOk != 1) {
        decCtx.invalidate();
        return {};
    }
    if (ok) *ok = true;
    out.resize(len1 + len2);
    return out;
}

QByteArray aesEcbDecrypt(const QByteArray& data, const QByteArray& key, bool* ok) {
    return aesEcbDecrypt(data.constData(), static_cast<int>(data.size()), key, ok);
}

QByteArray aesGcmEncrypt(const QByteArray& plaintext, const QByteArray& key, const QByteArray& iv, const QByteArray& aad) {
    unsigned char k[16];
    copyKey16(key, k);

    thread_local GcmCtx encCtx(true);
    const bool prepOk = encCtx.prepare(k, reinterpret_cast<const unsigned char*>(iv.constData()),
                                       static_cast<int>(iv.size()));
    OPENSSL_cleanse(k, sizeof(k));
    if (!prepOk) return {};

    int len = 0;
    if (!aad.isEmpty() && EVP_EncryptUpdate(encCtx.ctx, nullptr, &len,
                                            reinterpret_cast<const unsigned char*>(aad.constData()),
                                            static_cast<int>(aad.size())) != 1) {
        encCtx.invalidate();
        return {};
    }

    QByteArray out(plaintext.size() + 16, Qt::Uninitialized);
    int len1 = 0;
    int len2 = 0;
    auto* dst = reinterpret_cast<unsigned char*>(out.data());
    if (!plaintext.isEmpty() && EVP_EncryptUpdate(encCtx.ctx, dst, &len1,
                                                  reinterpret_cast<const unsigned char*>(plaintext.constData()),
                                                  static_cast<int>(plaintext.size())) != 1) {
        encCtx.invalidate();
        return {};
    }
    if (EVP_EncryptFinal_ex(encCtx.ctx, dst + len1, &len2) != 1) {
        encCtx.invalidate();
        return {};
    }
    if (EVP_CIPHER_CTX_ctrl(encCtx.ctx, EVP_CTRL_GCM_GET_TAG, 16, dst + len1 + len2) != 1) {
        encCtx.invalidate();
        return {};
    }
    out.resize(len1 + len2 + 16);
    return out;
}

QByteArray aesGcmDecrypt(const QByteArray& cipherWithTag, const QByteArray& key, const QByteArray& iv, const QByteArray& aad, bool* ok) {
    if (ok) *ok = false;
    if (cipherWithTag.size() < 16) return {};

    unsigned char k[16];
    copyKey16(key, k);

    thread_local GcmCtx decCtx(false);
    const bool prepOk = decCtx.prepare(k, reinterpret_cast<const unsigned char*>(iv.constData()),
                                       static_cast<int>(iv.size()));
    OPENSSL_cleanse(k, sizeof(k));
    if (!prepOk) return {};

    const int ctLen = static_cast<int>(cipherWithTag.size() - 16);
    const unsigned char* tagPtr = reinterpret_cast<const unsigned char*>(cipherWithTag.constData() + ctLen);

    int len = 0;
    if (!aad.isEmpty() && EVP_DecryptUpdate(decCtx.ctx, nullptr, &len,
                                            reinterpret_cast<const unsigned char*>(aad.constData()),
                                            static_cast<int>(aad.size())) != 1) {
        decCtx.invalidate();
        return {};
    }

    QByteArray out(ctLen + 16, Qt::Uninitialized);
    int len1 = 0;
    int len2 = 0;
    auto* dst = reinterpret_cast<unsigned char*>(out.data());
    if (ctLen > 0 && EVP_DecryptUpdate(decCtx.ctx, dst, &len1,
                                       reinterpret_cast<const unsigned char*>(cipherWithTag.constData()),
                                       ctLen) != 1) {
        decCtx.invalidate();
        return {};
    }
    if (EVP_CIPHER_CTX_ctrl(decCtx.ctx, EVP_CTRL_GCM_SET_TAG, 16, const_cast<unsigned char*>(tagPtr)) != 1) {
        decCtx.invalidate();
        return {};
    }
    if (EVP_DecryptFinal_ex(decCtx.ctx, dst + len1, &len2) != 1) {
        decCtx.invalidate();
        return {};
    }
    if (ok) *ok = true;
    out.resize(len1 + len2);
    return out;
}

uint32_t crc32(const char* data, int len) {
    uint32_t crc = 0xFFFFFFFFU;
    for (int i = 0; i < len; ++i) {
        crc = kCrc32Table[(crc ^ static_cast<uint8_t>(data[i])) & 0xFFU] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFFU;
}

bool hmacSha256Into(const char* data, int len, const QByteArray& key, unsigned char out[32]) {
    thread_local HmacSha256Ctx hmacCtx;
    return hmacCtx.compute(data, len, key.constData(), static_cast<int>(key.size()), out);
}

QByteArray hmacSha256(const char* data, int len, const QByteArray& key) {
    QByteArray out(32, Qt::Uninitialized);
    if (!hmacSha256Into(data, len, key, reinterpret_cast<unsigned char*>(out.data()))) {
        return {};
    }
    return out;
}

QByteArray hmacSha256(const QByteArray& data, const QByteArray& key) {
    return hmacSha256(data.constData(), static_cast<int>(data.size()), key);
}

bool constantTimeEquals(const void* a, const void* b, int len) {
    if (len < 0) return false;
    return CRYPTO_memcmp(a, b, static_cast<size_t>(len)) == 0;
}

void tuyaV31SignatureHex(const char* b64, int b64Len, const char* key, int keyLen, char outHex16[16]) {
    thread_local MdCtx mdCtx;
    EVP_MD_CTX* ctx = mdCtx.get();
    unsigned char digest[16]{};
    unsigned int outLen = 0;
    const int kLen = std::min(std::max(keyLen, 0), 16);
    if (ctx &&
        EVP_DigestInit_ex(ctx, EVP_md5(), nullptr) == 1 &&
        EVP_DigestUpdate(ctx, "data=", 5) == 1 &&
        (b64Len <= 0 || EVP_DigestUpdate(ctx, b64, static_cast<size_t>(b64Len)) == 1) &&
        EVP_DigestUpdate(ctx, "||lpv=3.1||", 11) == 1 &&
        (kLen <= 0 || EVP_DigestUpdate(ctx, key, static_cast<size_t>(kLen)) == 1)) {
        EVP_DigestFinal_ex(ctx, digest, &outLen);
    }
    // Hex chars [8..23] correspond to raw MD5 digest bytes [4..11].
    for (int i = 0; i < 8; ++i) {
        const uint8_t b = digest[4 + i];
        outHex16[i * 2] = kHexLower[b >> 4];
        outHex16[i * 2 + 1] = kHexLower[b & 0x0FU];
    }
}

int base64EncodeInto(const char* data, int len, char* out) {
    if (len <= 0) return 0;
    return EVP_EncodeBlock(reinterpret_cast<unsigned char*>(out),
                           reinterpret_cast<const unsigned char*>(data), len);
}

void fillRandomNonce16(QByteArray& out) {
    out.resize(16);
    quint32 words[4];
    QRandomGenerator::global()->fillRange(words);
    std::memcpy(out.data(), words, 16);
}

QByteArray deriveV34SessionKey(const QByteArray& localNonce, const QByteArray& remoteNonce, const QByteArray& baseKey) {
    if (localNonce.size() < 16 || remoteNonce.size() < 16) return {};
    char xored[16];
    for (int i = 0; i < 16; ++i) {
        xored[i] = localNonce[i] ^ remoteNonce[i];
    }
    QByteArray key = aesEcbEncrypt(xored, 16, baseKey).left(16);
    OPENSSL_cleanse(xored, sizeof(xored));
    return key;
}

QByteArray md5(const char* data, int len) { return digestWith(EVP_md5(), data, len); }
QByteArray md5(const QByteArray& data) { return digestWith(EVP_md5(), data.constData(), static_cast<int>(data.size())); }
QByteArray sha256(const char* data, int len) { return digestWith(EVP_sha256(), data, len); }
QByteArray sha256(const QByteArray& data) { return digestWith(EVP_sha256(), data.constData(), static_cast<int>(data.size())); }

} // namespace TuyaCrypto
