package com.voltlite.app.protocol

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.zip.CRC32
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

object TuyaCrypto {

    private const val UDP_KEY_SEED = "yGAdlopoPVldABfn"
    private const val AES_ALGORITHM = "AES"
    private const val AES_ECB_TRANSFORM = "AES/ECB/PKCS5Padding"
    private const val AES_GCM_TRANSFORM = "AES/GCM/NoPadding"
    private const val HMAC_SHA256_ALGORITHM = "HmacSHA256"
    private const val GCM_TAG_BITS = 128
    private const val MD5_DIGEST_LEN = 16
    private const val V31_SIG_START_BYTE = 4
    private const val V31_SIG_END_BYTE = 12

    internal val HEX_CHARS = "0123456789abcdef".toCharArray()
    private val HEX_BYTES = "0123456789abcdef".toByteArray(Charsets.US_ASCII)
    internal val secureRandom = SecureRandom()

    private abstract class CachedKeyState(private val algorithm: String) {
        private var lastKeySpec: SecretKeySpec? = null
        private var lastKeyBytes: ByteArray? = null

        protected abstract fun initWithKey(spec: SecretKeySpec)
        protected abstract fun compute(data: ByteArray, offset: Int, length: Int): ByteArray

        fun run(data: ByteArray, offset: Int, length: Int, keySpec: SecretKeySpec): ByteArray {
            if (lastKeySpec !== keySpec) {
                initWithKey(keySpec)
                lastKeySpec = keySpec
                lastKeyBytes = null
            }
            return runSafe(data, offset, length)
        }

        fun run(data: ByteArray, offset: Int, length: Int, key: ByteArray): ByteArray {
            val cached = lastKeyBytes
            if (cached == null || !cached.contentEquals(key)) {
                val spec = SecretKeySpec(key, algorithm)
                initWithKey(spec)
                lastKeySpec = spec
                lastKeyBytes = key.copyOf()
            }
            return runSafe(data, offset, length)
        }

        private fun runSafe(data: ByteArray, offset: Int, length: Int): ByteArray = try {
            compute(data, offset, length)
        } catch (e: Exception) {
            lastKeySpec = null
            lastKeyBytes = null
            throw e
        }
    }

    private class AesEcbState(private val mode: Int) : CachedKeyState(AES_ALGORITHM) {
        private val cipher: Cipher = Cipher.getInstance(AES_ECB_TRANSFORM)

        override fun initWithKey(spec: SecretKeySpec) = cipher.init(mode, spec)

        override fun compute(data: ByteArray, offset: Int, length: Int): ByteArray =
            cipher.doFinal(data, offset, length)
    }

    private class HmacSha256State : CachedKeyState(HMAC_SHA256_ALGORITHM) {
        private val mac: Mac = Mac.getInstance(HMAC_SHA256_ALGORITHM)

        override fun initWithKey(spec: SecretKeySpec) = mac.init(spec)

        override fun compute(data: ByteArray, offset: Int, length: Int): ByteArray {
            mac.update(data, offset, length)
            return mac.doFinal()
        }
    }

    private val aesEncryptTL = ThreadLocal.withInitial { AesEcbState(Cipher.ENCRYPT_MODE) }
    private val aesDecryptTL = ThreadLocal.withInitial { AesEcbState(Cipher.DECRYPT_MODE) }
    private val aesGcmTL = ThreadLocal.withInitial { Cipher.getInstance(AES_GCM_TRANSFORM) }
    private val hmacSha256TL = ThreadLocal.withInitial { HmacSha256State() }
    private val md5TL = ThreadLocal.withInitial { MessageDigest.getInstance("MD5") }
    private val md5BufTL = ThreadLocal.withInitial { ByteArray(MD5_DIGEST_LEN) }
    private val sha256TL = ThreadLocal.withInitial { MessageDigest.getInstance("SHA-256") }
    private val crc32TL = ThreadLocal.withInitial { CRC32() }

    val UDP_BROADCAST_KEY: ByteArray by lazy {
        md5(UDP_KEY_SEED.toByteArray(Charsets.UTF_8))
    }

    internal val UDP_BROADCAST_KEY_SPEC: SecretKeySpec by lazy {
        createAesKey(UDP_BROADCAST_KEY)
    }

    fun createAesKey(key: ByteArray): SecretKeySpec = SecretKeySpec(key, AES_ALGORITHM)

    fun createHmacKey(key: ByteArray): SecretKeySpec = SecretKeySpec(key, HMAC_SHA256_ALGORITHM)

    fun aesEcbEncrypt(data: ByteArray, key: ByteArray): ByteArray =
        aesEncryptTL.get()!!.run(data, 0, data.size, key)

    fun aesEcbEncrypt(data: ByteArray, offset: Int, length: Int, keySpec: SecretKeySpec): ByteArray =
        aesEncryptTL.get()!!.run(data, offset, length, keySpec)

    fun aesEcbEncrypt(data: ByteArray, keySpec: SecretKeySpec): ByteArray =
        aesEncryptTL.get()!!.run(data, 0, data.size, keySpec)

    fun aesEcbDecrypt(data: ByteArray, key: ByteArray): ByteArray =
        aesDecryptTL.get()!!.run(data, 0, data.size, key)

    fun aesEcbDecrypt(data: ByteArray, offset: Int, length: Int, key: ByteArray): ByteArray =
        aesDecryptTL.get()!!.run(data, offset, length, key)

    fun aesEcbDecrypt(data: ByteArray, offset: Int, length: Int, keySpec: SecretKeySpec): ByteArray =
        aesDecryptTL.get()!!.run(data, offset, length, keySpec)

    fun aesEcbDecrypt(data: ByteArray, keySpec: SecretKeySpec): ByteArray =
        aesDecryptTL.get()!!.run(data, 0, data.size, keySpec)

    fun aesGcmEncrypt(
        plain: ByteArray,
        key: ByteArray,
        iv: ByteArray,
        aad: ByteArray? = null
    ): ByteArray {
        val cipher = aesGcmTL.get()!!
        cipher.init(Cipher.ENCRYPT_MODE, createAesKey(key), GCMParameterSpec(GCM_TAG_BITS, iv))
        if (aad != null && aad.isNotEmpty()) cipher.updateAAD(aad)
        return cipher.doFinal(plain)
    }

    fun aesGcmDecrypt(
        cipherAndTag: ByteArray,
        offset: Int,
        length: Int,
        keySpec: SecretKeySpec,
        iv: ByteArray,
        ivOffset: Int = 0,
        ivLength: Int = iv.size,
        aad: ByteArray? = null,
        aadOffset: Int = 0,
        aadLength: Int = aad?.size ?: 0
    ): ByteArray {
        val cipher = aesGcmTL.get()!!
        cipher.init(Cipher.DECRYPT_MODE, keySpec, GCMParameterSpec(GCM_TAG_BITS, iv, ivOffset, ivLength))
        if (aad != null && aadLength > 0) cipher.updateAAD(aad, aadOffset, aadLength)
        return cipher.doFinal(cipherAndTag, offset, length)
    }

    fun crc32(data: ByteArray, offset: Int = 0, length: Int = data.size): Int {
        val crc = crc32TL.get()!!
        crc.reset()
        crc.update(data, offset, length)
        return crc.value.toInt()
    }

    fun hmacSha256(data: ByteArray, key: ByteArray): ByteArray =
        hmacSha256TL.get()!!.run(data, 0, data.size, key)

    fun hmacSha256(data: ByteArray, offset: Int, length: Int, key: ByteArray): ByteArray =
        hmacSha256TL.get()!!.run(data, offset, length, key)

    fun hmacSha256(data: ByteArray, offset: Int, length: Int, keySpec: SecretKeySpec): ByteArray =
        hmacSha256TL.get()!!.run(data, offset, length, keySpec)

    fun sha256Hex(data: ByteArray): String = sha256TL.get()!!.run {
        reset()
        digest(data).toHexString()
    }

    fun md5(input: ByteArray): ByteArray = md5TL.get()!!.run {
        reset()
        digest(input)
    }

    /**
     * Computes MD5 over the concatenation of four slices and writes digest bytes 4..11
     * (matching hex substring 8..24) as 16 lowercase ASCII hex bytes into [dest].
     */
    internal fun writeV31Md5SignatureHex(
        part1: ByteArray,
        part2: ByteArray,
        part3: ByteArray,
        part4: ByteArray,
        dest: ByteArray,
        destOffset: Int
    ) {
        val md = md5TL.get()!!
        md.reset()
        md.update(part1)
        md.update(part2)
        md.update(part3)
        md.update(part4)
        val out = md5BufTL.get()!!
        md.digest(out, 0, MD5_DIGEST_LEN)
        var pos = destOffset
        for (i in V31_SIG_START_BYTE until V31_SIG_END_BYTE) {
            val v = out[i].toInt() and 0xFF
            dest[pos++] = HEX_BYTES[v ushr 4]
            dest[pos++] = HEX_BYTES[v and 0x0F]
        }
    }

    internal fun constantTimeEquals(
        a: ByteArray,
        aOffset: Int,
        b: ByteArray,
        bOffset: Int,
        length: Int
    ): Boolean {
        var diff = 0
        for (i in 0 until length) {
            diff = diff or ((a[aOffset + i].toInt() xor b[bOffset + i].toInt()) and 0xFF)
        }
        return diff == 0
    }

    fun ByteArray.toHexString(): String {
        val out = CharArray(size * 2)
        for (i in indices) {
            val v = this[i].toInt() and 0xFF
            out[i * 2] = HEX_CHARS[v ushr 4]
            out[i * 2 + 1] = HEX_CHARS[v and 0x0F]
        }
        return String(out)
    }
}
