package com.etonify.meow_client

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.ByteArrayOutputStream
import java.util.Base64
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], manifest = Config.NONE)
class SubscriptionRefreshResultFormatTest {
    private val key = SecretKeySpec(ByteArray(32) { it.toByte() }, "AES")

    @Test fun `reading metadata does not consume any payload bytes`() {
        val body = ByteArray(150_000) { (it % 231).toByte() }
        val encoded = SubscriptionRefreshResultFormat.encode(record(), body)
        val bytes = ByteArrayOutputStream().apply { encoded.write(this, key) }.toByteArray()
        assertEquals(encoded.size, bytes.size.toLong())
        val input = bytes.inputStream()
        val summary = SubscriptionRefreshResultFormat.read(input, key, includeBody = false)
        assertEquals(123L, summary.metadata.getLong("time"))
        assertNull(summary.body)
        assertEquals(body.size + 12 + 16, input.available())
        val full = SubscriptionRefreshResultFormat.read(bytes.inputStream(), key, includeBody = true)
        assertArrayEquals(body, full.body)
        assertFalse(full.metadata.has("_bodyLength"))
    }

    @Test fun `legacy failure can still carry an earlier successful download`() {
        val body = byteArrayOf(11, -22, 33)
        val success = record().put("body", Base64.getEncoder().encodeToString(body))
        val original = record().put("time", 456L).put("failure", "dns").put("pendingSuccess", success)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key) }
        val oldFile = cipher.iv + cipher.doFinal(original.toString().toByteArray(Charsets.UTF_8))
        val decoded = SubscriptionRefreshResultFormat.read(oldFile.inputStream(), key, includeBody = true)
        assertEquals(456L, decoded.metadata.getLong("time"))
        val pending = decoded.metadata.getJSONObject("pendingSuccess")
        assertEquals(123L, pending.getLong("time"))
        assertFalse(pending.has("body"))
        assertArrayEquals(body, decoded.body)
        val newFile = write(decoded.metadata, decoded.body)
        val restored = SubscriptionRefreshResultFormat.read(newFile.inputStream(), key, includeBody = true)
        assertEquals(456L, restored.metadata.getLong("time"))
        assertArrayEquals(body, restored.body)
    }

    @Test fun `payload belongs to the authenticated header it was written with`() {
        val body = byteArrayOf(1, 2, 3)
        val first = write(record(), body)
        val second = write(record(), body)
        val bodyLengthOnDisk = body.size + 12 + 16
        val mixed = first.copyOfRange(0, first.size - bodyLengthOnDisk) +
            second.copyOfRange(second.size - bodyLengthOnDisk, second.size)
        assertThrows(AEADBadTagException::class.java) {
            SubscriptionRefreshResultFormat.read(mixed.inputStream(), key, includeBody = true)
        }
    }

    @Test fun `failure without an earlier success stores no payload`() {
        val bytes = write(record().put("failure", "offline"), null)
        val decoded = SubscriptionRefreshResultFormat.read(bytes.inputStream(), key, includeBody = true)
        assertEquals("offline", decoded.metadata.getString("failure"))
        assertNull(decoded.body)
    }

    private fun record() = JSONObject().put("id", "fixture").put("token", "t").put("time", 123L)

    private fun write(metadata: JSONObject, body: ByteArray?) =
        ByteArrayOutputStream().apply { SubscriptionRefreshResultFormat.encode(metadata, body).write(this, key) }
            .toByteArray()
}
