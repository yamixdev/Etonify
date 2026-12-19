package com.etonify.meow_client.singbox

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class NativeTunStackMigrationTest {
    @Test fun cachedLegacyStacksUseNativeTunAndKeepNatSettings() {
        for (stack in listOf("gvisor", "mixed")) {
            val inbound = JSONObject()
                .put("type", "tun")
                .put("stack", stack)
                .put("udp_mapping", "address_dependent")
                .put("udp_timeout", "300s")

            assertTrue(migrateNativeTunStack(inbound))
            assertFalse(inbound.has("stack"))
            assertEquals("address_dependent", inbound.getString("udp_mapping"))
            assertEquals("300s", inbound.getString("udp_timeout"))
            assertFalse(migrateNativeTunStack(inbound))
        }
    }

    @Test fun cachedSystemConfigUsesDefaultStackWithoutChangingRoutes() {
        val inbound = JSONObject("""{"type":"tun","stack":"system","mtu":1400,"include_package":["example.app"],"auto_route":true}""")
        assertTrue(migrateNativeTunStack(inbound))
        assertFalse(inbound.has("stack"))
        assertEquals(1400, inbound.getInt("mtu"))
        assertEquals("example.app", inbound.getJSONArray("include_package").getString(0))
        assertTrue(inbound.getBoolean("auto_route"))
        assertFalse(migrateNativeTunStack(inbound))
    }

    @Test fun otherInboundFieldsAreNotInterpretedAsTunStack() {
        val inbound = JSONObject("""{"type":"mixed","stack":"system"}""")
        assertFalse(migrateNativeTunStack(inbound))
        assertEquals("system", inbound.getString("stack"))
    }
}
