package com.etonify.meow_client

import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Metadata and payload are authenticated independently and committed in one AtomicFile. */
internal object SubscriptionRefreshResultFormat {
    const val MAX_BODY = 16 * 1024 * 1024
    private const val MAX_METADATA = 2 * 1024 * 1024
    private const val IV_BYTES = 12
    private const val TAG_BYTES = 16
    private val magic = "ETONSRF1".toByteArray(Charsets.US_ASCII)

    data class Result(val metadata: JSONObject, val body: ByteArray? = null) {
        fun metadataFor(id: String): JSONObject? = metadata.takeIf {
            val time = it.opt("time")
            it.opt("id") == id && it.opt("token") is String && (time is Long || time is Int)
        }
    }

    // Only classify a bad *body* after its header was successfully authenticated.
    // A missing/unavailable keystore or transient I/O error is not corruption.
    class CorruptPayload(cause: Exception) : IOException("Invalid staged subscription body", cause)

    class Encoded(private val metadata: ByteArray, private val body: ByteArray?) {
        val size: Long
            get() = (magic.size + Int.SIZE_BYTES + IV_BYTES + metadata.size + TAG_BYTES).toLong() +
                if (body == null) 0 else IV_BYTES + body.size + TAG_BYTES

        fun write(output: OutputStream, key: SecretKey) {
            val stream = DataOutputStream(output)
            val headerCipher = encrypt(key)
            val headerIv = headerCipher.iv
            stream.write(magic)
            stream.writeInt(metadata.size + TAG_BYTES)
            stream.write(headerIv)
            stream.write(headerCipher.doFinal(metadata))
            if (body != null) {
                val bodyCipher = encrypt(key)
                bodyCipher.updateAAD(headerIv)
                stream.write(bodyCipher.iv)
                for (offset in body.indices step 64 * 1024) {
                    bodyCipher.update(body, offset, minOf(64 * 1024, body.size - offset))
                        ?.let(stream::write)
                }
                stream.write(bodyCipher.doFinal())
            }
        }
    }

    fun encode(metadata: JSONObject, body: ByteArray?): Encoded {
        require(body == null || body.size <= MAX_BODY)
        // The size is authenticated together with the rest of the header.
        val header = JSONObject(metadata.toString()).put("_bodyLength", body?.size ?: -1)
            .toString().toByteArray(Charsets.UTF_8)
        require(header.size <= MAX_METADATA)
        return Encoded(header, body)
    }

    fun read(input: InputStream, key: SecretKey, includeBody: Boolean): Result {
        val stream = DataInputStream(input)
        val prefix = stream.readExactly(magic.size)
        if (!prefix.contentEquals(magic)) {
            // Older versions used a single encrypted JSON object.
            val iv = prefix + stream.readExactly(IV_BYTES - prefix.size)
            val metadata = JSONObject(decrypt(key, iv).doFinal(stream.readBytes()).toString(Charsets.UTF_8))
            val success = metadata.optJSONObject("pendingSuccess") ?: metadata
            val body = success.remove("body") as? String
            val decoded = if (includeBody && body != null) {
                try { Base64.getDecoder().decode(body) }
                catch (error: IllegalArgumentException) { throw CorruptPayload(error) }
            } else null
            return Result(metadata, decoded)
        }
        val headerLength = stream.readInt()
        require(headerLength in TAG_BYTES..(MAX_METADATA + TAG_BYTES))
        val headerIv = stream.readExactly(IV_BYTES)
        val header = decrypt(key, headerIv).doFinal(stream.readExactly(headerLength))
        val metadata = JSONObject(header.toString(Charsets.UTF_8))
        val length = (metadata.remove("_bodyLength") as Number).toInt()
        require(length in -1..MAX_BODY)
        if (!includeBody || length < 0) return Result(metadata)
        val body = try {
            val bodyCipher = decrypt(key, stream.readExactly(IV_BYTES))
            bodyCipher.updateAAD(headerIv)
            bodyCipher.doFinal(stream.readExactly(length + TAG_BYTES))
        } catch (error: EOFException) {
            throw CorruptPayload(error)
        } catch (error: AEADBadTagException) {
            throw CorruptPayload(error)
        }
        return Result(metadata, body)
    }

    private fun DataInputStream.readExactly(length: Int) = ByteArray(length).also { readFully(it) }

    private fun encrypt(key: SecretKey): Cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(Cipher.ENCRYPT_MODE, key)
    }

    private fun decrypt(key: SecretKey, iv: ByteArray): Cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
    }
}
