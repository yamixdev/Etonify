package com.etonify.meow_client.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DefaultNetworkSelectionTest {
    @Test
    fun `cellular fallback only blocks the wifi whose probe failed`() {
        val wifi = candidate("wifi-A", validated = true, hasInterface = true, score = 130, transport = ServerNetwork.WIFI)
        val cell = candidate("cell", validated = true, hasInterface = true, score = 110, transport = ServerNetwork.MOBILE)
        val next = wifi.copy(value = "wifi-B")
        fun choose(replacement: DefaultNetworkCandidate<String>) = selectDefaultNetworkCandidate(
            candidates = listOf(wifi, cell, replacement),
            current = "cell",
            wifiExceptionsEnabled = true,
            wifiFailover = "wifi-A" to "cell",
        )?.value

        assertEquals("cell", choose(next.copy(isValidated = false)))
        assertEquals("cell", choose(next.copy(hasUsableInterface = false)))
        assertEquals("cell", choose(next.copy(isCaptivePortal = true)))
        assertEquals("cell", choose(next.copy(isHeadUnit = true)))
        assertEquals("wifi-B", choose(next))
    }

    @Test
    fun `validated network wins`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("cell", active = true, score = 40),
                candidate("wifi", validated = true, hasInterface = true, score = 130),
            ),
            current = "cell",
        )

        assertEquals("wifi", selected?.value)
    }

    @Test
    fun `retains current physical interface behind active VPN`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("cell", hasInterface = true, score = 10),
            ),
            current = "cell",
        )

        assertEquals("cell", selected?.value)
    }

    @Test
    fun `keeps the current transport while both interfaces are unvalidated`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("wifi", hasInterface = true, score = 30),
                candidate("cell", hasInterface = true, score = 10),
            ),
            current = "wifi",
        )

        assertEquals("wifi", selected?.value)
    }

    @Test
    fun `validated wifi wins when cellular remains connected behind the vpn`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("cell", validated = true, hasInterface = true, score = 110),
                candidate("wifi", validated = true, hasInterface = true, score = 130),
            ),
            current = "cell",
        )

        assertEquals("wifi", selected?.value)
    }

    @Test
    fun `validated cellular takes over when wifi loses validation`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("wifi", hasInterface = true, score = 30),
                candidate("cell", validated = true, hasInterface = true, score = 110),
            ),
            current = "wifi",
        )

        assertEquals("cell", selected?.value)
    }

    @Test
    fun `uses connected physical fallback when current network was lost`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("cell", hasInterface = true, score = 10),
                candidate("wifi", hasInterface = true, score = 30),
            ),
            current = null,
        )

        assertEquals("wifi", selected?.value)
    }

    @Test
    fun `active validated network wins over another validated transport`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("wifi", validated = true, hasInterface = true, score = 130),
                candidate("cell", active = true, validated = true, hasInterface = true, score = 150),
            ),
            current = "wifi",
        )

        assertEquals("cell", selected?.value)
    }

    @Test
    fun `validated LTE wins over active wifi with no internet`() {
        val selected = selectDefaultNetworkCandidate(
            listOf(
                candidate("wifi", active = true, hasInterface = true, score = 70),
                candidate("cell", validated = true, hasInterface = true, score = 110),
            ),
            current = "wifi",
        )
        assertEquals("cell", selected?.value)
    }

    @Test
    fun `wifi exception keeps a usable cellular connection during validation`() {
        val candidates = listOf(
            candidate("car", active = true, hasInterface = true, score = 70, transport = ServerNetwork.WIFI),
            candidate("cell", hasInterface = true, score = 10, transport = ServerNetwork.MOBILE),
        )

        assertEquals("car", selectDefaultNetworkCandidate(candidates, "cell")?.value)
        assertEquals(
            "cell",
            selectDefaultNetworkCandidate(candidates, "cell", wifiExceptionsEnabled = true)?.value,
        )
    }

    @Test
    fun `wifi exception still selects validated wifi`() {
        val selected = selectDefaultNetworkCandidate(
            listOf(
                candidate("wifi", active = true, validated = true, hasInterface = true, score = 170, transport = ServerNetwork.WIFI),
                candidate("cell", validated = true, hasInterface = true, score = 110, transport = ServerNetwork.MOBILE),
            ),
            current = "cell",
            wifiExceptionsEnabled = true,
        )
        assertEquals("wifi", selected?.value)
    }

    @Test
    fun `wifi exception skips a car head unit even when wifi is validated`() {
        val headUnit = candidate(
            "car", active = true, validated = true, hasInterface = true, score = 170,
            transport = ServerNetwork.WIFI, headUnit = true,
        )
        val cellular = candidate("cell", hasInterface = true, score = 10, transport = ServerNetwork.MOBILE)

        assertEquals("car", selectDefaultNetworkCandidate(listOf(headUnit, cellular), "cell")?.value)
        assertEquals(
            "cell",
            selectDefaultNetworkCandidate(listOf(headUnit, cellular), "cell", wifiExceptionsEnabled = true)?.value,
        )
        assertEquals(
            "car",
            selectDefaultNetworkCandidate(listOf(headUnit), null, wifiExceptionsEnabled = true)?.value,
        )
    }

    @Test
    fun `wifi exception preserves wifi when cellular cannot be used`() {
        val selected = selectDefaultNetworkCandidate(
            listOf(
                candidate("wifi", hasInterface = true, score = 30, transport = ServerNetwork.WIFI),
                candidate("stale-cell", validated = true, score = 110, transport = ServerNetwork.MOBILE),
                candidate("portal-cell", hasInterface = true, score = 10, captivePortal = true, transport = ServerNetwork.MOBILE),
            ),
            current = null,
            wifiExceptionsEnabled = true,
        )
        assertEquals("wifi", selected?.value)
    }

    @Test
    fun `captive wifi does not displace the only plausible mobile network`() {
        val selected = selectDefaultNetworkCandidate(
            listOf(
                candidate("wifi", active = true, hasInterface = true, score = 70, captivePortal = true),
                candidate("cell", hasInterface = true, score = 10),
            ),
            current = "wifi",
        )
        assertEquals("cell", selected?.value)
    }

    @Test
    fun `validated candidate without an interface is rejected`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(
                candidate("stale", validated = true, score = 200),
                candidate("cell", hasInterface = true, score = 40),
            ),
            current = "stale",
        )

        assertEquals("cell", selected?.value)
    }

    @Test
    fun `rejects candidates without a usable interface`() {
        val selected = selectDefaultNetworkCandidate(
            candidates = listOf(candidate("stale", score = 30)),
            current = "stale",
        )

        assertNull(selected)
    }

    private fun candidate(
        value: String,
        active: Boolean = false,
        validated: Boolean = false,
        hasInterface: Boolean = false,
        score: Int,
        captivePortal: Boolean = false,
        transport: ServerNetwork? = null,
        headUnit: Boolean = false,
    ) = DefaultNetworkCandidate(
        value = value,
        isActive = active,
        isValidated = validated,
        hasUsableInterface = hasInterface,
        score = score,
        isCaptivePortal = captivePortal,
        transport = transport,
        isHeadUnit = headUnit,
    )
}
