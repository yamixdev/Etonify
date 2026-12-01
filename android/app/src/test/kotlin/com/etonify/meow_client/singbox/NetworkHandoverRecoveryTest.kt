package com.etonify.meow_client.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkHandoverRecoveryTest {
    private val wifi = NetworkRecoveryContext(1L, 4L, 0L, 2L, 10L, 0L)

    @Test fun `handover owns one probe and at most one inconclusive retry`() {
        val recovery = NetworkHandoverRecovery()
        assertFalse(recovery.takeProbe(wifi, wifi, retry = true))
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false))
        assertFalse(recovery.takeProbe(wifi, wifi, retry = false))
        assertTrue(recovery.takeProbe(wifi, wifi, retry = true))
        assertFalse(recovery.takeProbe(wifi, wifi, retry = true))
        assertFalse(recovery.takeProbe(wifi, wifi, retry = false))
    }

    @Test fun `stale handover cannot retry and the replacement has its own probe budget`() {
        val recovery = NetworkHandoverRecovery()
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false))
        for (newContext in listOf(
            wifi.copy(runtime = 2L), wifi.copy(network = 5L), wifi.copy(externalStop = 1L),
            wifi.copy(selection = 3L), wifi.copy(startToken = 11L), wifi.copy(cancellation = 1L),
        )) {
            assertFalse(recovery.takeProbe(wifi, newContext, retry = true))
        }
        val mobile = wifi.copy(network = 5L)
        assertTrue(recovery.takeProbe(mobile, mobile, retry = false))
        assertTrue(recovery.takeProbe(mobile, mobile, retry = true))
    }

    @Test fun `physical generation resets transports once even if interface remains unchanged`() {
        val recovery = NetworkHandoverRecovery()
        var resets = 0
        assertTrue(recovery.resetIfChanged(wifi, wifi) { resets++ })
        repeat(5) { assertFalse(recovery.resetIfChanged(wifi, wifi) { resets++ }) }
        val reconnected = wifi.copy(network = 5L)
        assertTrue(recovery.resetIfChanged(reconnected, reconnected) { resets++ })
        assertEquals(2, resets)
    }

    @Test fun `failed reset is retryable without pretending transports were repaired`() {
        val recovery = NetworkHandoverRecovery()
        runCatching { recovery.resetIfChanged(wifi, wifi) { error("reset failed") } }
        var resets = 0
        assertTrue(recovery.resetIfChanged(wifi, wifi) { resets++ })
        assertEquals(1, resets)
    }

    @Test fun `stale runtime network selection stop or pending start cannot reset or probe`() {
        val newerContexts = listOf(
            wifi.copy(runtime = 2L), wifi.copy(network = 5L), wifi.copy(externalStop = 1L),
            wifi.copy(selection = 3L), wifi.copy(startToken = 11L), wifi.copy(cancellation = 1L),
        )
        for (current in newerContexts) {
            val recovery = NetworkHandoverRecovery()
            var resets = 0
            assertFalse(recovery.resetIfChanged(wifi, current) { resets++ })
            assertFalse(recovery.takeProbe(wifi, current, retry = false))
            assertEquals(0, resets)
        }
    }

    @Test fun `same interface can be checked again after another long idle period`() {
        val recovery = NetworkHandoverRecovery()
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false))
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false, wakeAt = 30_000L))
        assertFalse(recovery.takeProbe(wifi, wifi, retry = false, wakeAt = 30_000L))
        assertFalse(recovery.takeProbe(wifi, wifi, retry = false, wakeAt = 30_300L))
        assertTrue(recovery.takeProbe(wifi, wifi, retry = true, wakeAt = 30_000L))
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false, wakeAt = 90_000L))
        assertFalse(recovery.takeProbe(wifi, wifi.copy(selection = 3L), retry = true, wakeAt = 90_000L))
    }

    @Test fun `a confirmed wake failure can reset the same interface once before retry`() {
        val recovery = NetworkHandoverRecovery()
        val wake = 30_000L
        var resets = 0
        fun reset(
            current: NetworkRecoveryContext = wifi,
            wakeAt: Long? = wake,
            retry: Boolean = false,
            outcome: NetworkHandoverProbeOutcome = NetworkHandoverProbeOutcome.UNHEALTHY,
        ) = recovery.resetAfterWakeFailure(wifi, current, wakeAt, retry, outcome) { resets++ }

        assertTrue(recovery.resetIfChanged(wifi, wifi) {})
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false, wakeAt = wake))
        assertFalse(reset(wakeAt = null))
        assertFalse(reset(outcome = NetworkHandoverProbeOutcome.INCONCLUSIVE))
        assertFalse(reset(outcome = NetworkHandoverProbeOutcome.HEALTHY))
        assertFalse(reset(current = wifi.copy(selection = 3L)))
        assertFalse(reset(current = wifi.copy(externalStop = 1L)))
        assertFalse(reset(retry = true))
        assertTrue(reset())
        assertFalse(reset())
        assertTrue(recovery.takeProbe(wifi, wifi, retry = false, wakeAt = 90_000L))
        assertFalse(reset())
        assertTrue(reset(wakeAt = 90_000L))
        assertEquals(2, resets)
    }

    @Test fun `stopped or unidentified runtime never attempts recovery`() {
        val recovery = NetworkHandoverRecovery()
        for (invalid in listOf(wifi.copy(runtime = 0L), wifi.copy(network = 0L))) {
            assertFalse(recovery.resetIfChanged(invalid, invalid) { error("must not reset") })
            assertFalse(recovery.takeProbe(invalid, invalid, retry = false))
        }
    }
}
