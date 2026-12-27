package com.etonify.meow_client.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RuntimeRecoveryLogTest {
    @Test
    fun initialResetMarksOnlyItsPairedBatch() {
        val tracker = RuntimeLogReplayTracker()
        tracker.onClearLogs()
        assertTrue(tracker.consumeBatch())
        assertFalse(tracker.consumeBatch())
        tracker.onClearLogs()
        assertFalse(tracker.consumeBatch())
    }

    @Test
    fun emptyOrFilteredReplayStillConsumesItsMarker() {
        val tracker = RuntimeLogReplayTracker()
        tracker.onClearLogs()
        // The producer consumes provenance before checking iterator contents,
        // visibility or presence of an event sink, even when it emits nothing.
        assertTrue(tracker.consumeBatch())
        assertFalse(tracker.consumeBatch())
    }

    @Test
    fun unmarkedFirstBatchAndLaterLiveResetRemainLive() {
        val tracker = RuntimeLogReplayTracker()
        assertFalse(tracker.consumeBatch())
        tracker.onClearLogs()
        assertFalse(tracker.consumeBatch())
        val reconnect = RuntimeLogReplayTracker()
        reconnect.onClearLogs()
        assertTrue(reconnect.consumeBatch())
    }

    @Test
    fun backgroundFilterKeepsMessagesUsedByFlutterRecovery() {
        assertTrue(isRuntimeRecoveryLog("WARN: No Available Network Interface"))
        assertTrue(isRuntimeRecoveryLog("INFO: no usable network interface"))
        assertTrue(isRuntimeRecoveryLog("default interface changed error=no_interface"))
        assertTrue(isRuntimeRecoveryLog("dial wlan0 (17): network is unreachable"))
        assertTrue(isRuntimeRecoveryLog("dial rmnet_data0 (30): no route to host"))
        assertFalse(isRuntimeRecoveryLog("dial wlan0 (17): connection refused"))
        assertFalse(isRuntimeRecoveryLog("DEBUG: DNS exchange completed"))
    }
    @Test
    fun liveBatchMaintainsItsSinkAndRuntimeContext() {
        val registry = RuntimeEventSinkRegistry<String>()
        registry.register("current")
        val event = RuntimeLogDeliveryContext(requireNotNull(registry.capture()), 3L, 7L)
        assertEquals(RuntimeLogDeliveryContext.Delivery("current", false), event.resolve(registry, 7L) { it == 3L })
    }

    @Test
    fun staleRuntimeOrCommandEpochIsJournalOnlyOnSameSink() {
        val registry = RuntimeEventSinkRegistry<String>()
        registry.register("current")
        val event = RuntimeLogDeliveryContext(requireNotNull(registry.capture()), 3L, 7L)
        assertEquals(RuntimeLogDeliveryContext.Delivery("current", true), event.resolve(registry, 8L) { it == 3L })
        assertEquals(RuntimeLogDeliveryContext.Delivery("current", true), event.resolve(registry, 7L) { it == 4L })
    }

    @Test
    fun replacedSinkCannotReceiveOldQueuedLogsEvenWithIdenticalValue() {
        val registry = RuntimeEventSinkRegistry<String>()
        val registration = registry.register("current")
        val event = RuntimeLogDeliveryContext(requireNotNull(registry.capture()), 3L, 7L)
        assertTrue(registry.clear(registration))
        assertNull(event.resolve(registry, 7L) { true })
        registry.register("current")
        assertNull(event.resolve(registry, 7L) { true })
    }
}