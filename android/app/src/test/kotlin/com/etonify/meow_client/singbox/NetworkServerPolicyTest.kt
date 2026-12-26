package com.etonify.meow_client.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.json.JSONObject
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], manifest = Config.NONE)
class NetworkServerPolicyTest {
    private val wifi = ServerNetworkSnapshot(ServerNetwork.WIFI, 4, 101)
    private val mobile = ServerNetworkSnapshot(ServerNetwork.MOBILE, 5, 102)
    private val configured = mapOf(ServerNetwork.WIFI to "wifi", ServerNetwork.MOBILE to "mobile")
    private val policy = NetworkServerPolicy(
        enabled = true,
        remember = true,
        configured = configured,
        remembered = mapOf(ServerNetwork.WIFI to "last-wifi", ServerNetwork.MOBILE to "last-mobile"),
    )

    @Test fun `each network uses its own available remembered server`() {
        val tags = configured.values.toSet() + setOf("last-wifi", "last-mobile")
        assertEquals("last-wifi", policy.target(wifi.network, tags))
        assertEquals("last-mobile", policy.target(mobile.network, tags))
        assertEquals("wifi", policy.copy(remember = false).target(wifi.network, tags))
        assertEquals("mobile", policy.target(mobile.network, tags - "last-mobile"))
        assertNull(policy.target(mobile.network, tags - setOf("last-mobile", "mobile")))
        assertNull(policy.target(null, tags))
        assertNull(policy.copy(enabled = false).target(wifi.network, tags))
    }

    @Test fun `manual selection only belongs to the network where it started`() {
        assertTrue(policy.remembers(wifi, wifi))
        assertFalse(policy.remembers(wifi, mobile))
        assertFalse(policy.remembers(wifi, wifi.copy(generation = 6)))
        assertFalse(policy.remembers(wifi, null))
        assertFalse(policy.copy(remember = false).remembers(wifi, wifi))
        assertFalse(policy.copy(enabled = false).remembers(wifi, wifi))
    }

    @Test fun `old balancer tags resolve independently for wifi and mobile`() {
        val migrated = policy.resolveAliases(mapOf(
            "last-wifi" to "provider-wifi",
            "mobile" to "provider-mobile",
        ))
        val tags = setOf("provider-wifi", "provider-mobile")
        assertEquals("provider-wifi", migrated.target(ServerNetwork.WIFI, tags))
        assertEquals("provider-mobile", migrated.target(ServerNetwork.MOBILE, tags))
        assertNull(migrated.target(ServerNetwork.WIFI, tags - "provider-wifi"))
    }

    @Test fun `profile aliases only resolve to selectable tags and stay out of core config`() {
        val json = """{
            "etonify_profile_id":"subscription",
            "etonify_profile_selection_aliases":{
                "legacy":"provider", "unavailable":"missing", "provider":"server",
                "blocked":"etonify-xray-reject"
            },
            "outbounds":[{"type":"selector","tag":"select",
                "outbounds":["provider","server","etonify-xray-reject"],
                "default":"etonify-xray-reject"}]
        }"""
        val config = JSONObject(json)
        val profile = NetworkServerProfile.removeFrom(config)!!
        assertEquals(setOf("provider", "server"), profile.selectableTags)
        assertEquals(mapOf("legacy" to "provider"), profile.selectionAliases)
        assertFalse(config.has(NetworkServerProfile.ALIASES_CONFIG_KEY))
        assertFalse(JSONObject(NetworkServerProfile.coreConfig(json)).has(NetworkServerProfile.ALIASES_CONFIG_KEY))
    }

    @Test fun `cold start selects for current wifi instead of the previous mobile default`() {
        val tags = setOf("wifi", "mobile", "last-wifi", "last-mobile")
        assertEquals("last-wifi", policy.startTarget(wifi, tags, mobile, "mobile"))
        assertEquals("last-mobile", policy.startTarget(mobile, tags, wifi, "wifi"))
        assertEquals("last-mobile", policy.startTarget(mobile, tags))
        assertEquals("last-wifi", policy.startTarget(wifi, tags))
    }

    @Test fun `a different wifi retries the configured server after an unavailable target`() {
        val next = wifi.copy(generation = 6, networkHandle = 103)
        val configuredOnly = policy.copy(remember = false)
        assertNull(configuredOnly.target(wifi.network, setOf("mobile")))
        assertFalse(next.canReuseSelection(wifi, manual = false))
        assertFalse(next.canReuseSelection(mobile, manual = false))
        assertEquals("wifi", configuredOnly.startTarget(next, configured.values.toSet(), wifi, "mobile"))
        assertTrue(next.canReuseSelection(next, manual = false))
        assertFalse(next.copy(generation = 7).canReuseSelection(next, manual = false))
        assertEquals("last-wifi", policy.startTarget(next, setOf("wifi", "last-wifi"), wifi, "mobile"))
    }

    @Test fun `reload preserves a manual choice only on the same wifi`() {
        val tags = setOf("wifi", "manual")
        val updated = wifi.copy(generation = 6)
        val other = updated.copy(networkHandle = 103)
        assertTrue(updated.canReuseSelection(wifi, manual = true))
        assertFalse(other.canReuseSelection(wifi, manual = true))
        assertEquals("manual", policy.startTarget(updated, tags, wifi, "manual"))
        assertEquals("wifi", policy.startTarget(other, tags, wifi, "manual"))
        assertEquals("wifi", policy.startTarget(wifi, tags, mobile, "manual"))
        assertNull(policy.copy(enabled = false).startTarget(wifi, tags, wifi, "manual"))
    }
}
