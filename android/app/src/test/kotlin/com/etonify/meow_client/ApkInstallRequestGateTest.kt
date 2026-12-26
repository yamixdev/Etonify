package com.etonify.meow_client

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ApkInstallRequestGateTest {
    @Test
    fun requestCannotBeginUntilResumed() {
        val gate = ApkInstallRequestGate<Any>()
        val request = Any()
        try {
            gate.begin(request)
            fail("A stopped activity must reject installation requests.")
        } catch (_: IllegalStateException) {
            assertFalse(gate.isCurrent(request))
        }
    }

    @Test
    fun pauseCancelsRequestBeforeVerificationOrVpnStopCompletes() {
        val gate = ApkInstallRequestGate<Any>()
        val request = Any()
        gate.resume()
        gate.begin(request)
        assertTrue(gate.isCurrent(request))

        assertSame(request, gate.pause())
        assertFalse(gate.isResumed)
        assertFalse(gate.isCurrent(request))
        assertFalse(gate.finish(request))
        assertNull(gate.pause())

        gate.resume()
        assertFalse(gate.isCurrent(request))
        assertFalse(gate.finish(request))
    }

    @Test
    fun staleCompletionCannotConsumeExplicitRetry() {
        val gate = ApkInstallRequestGate<Any>()
        val old = Any()
        val retry = Any()
        gate.resume()
        gate.begin(old)
        gate.pause()
        gate.resume()
        gate.begin(retry)

        assertFalse(gate.finish(old))
        assertTrue(gate.isCurrent(retry))
        assertTrue(gate.finish(retry))
        assertFalse(gate.finish(retry))
    }

    @Test
    fun duplicateRequestsAndEngineCleanupDoNotLoseCurrentRequest() {
        val gate = ApkInstallRequestGate<Any>()
        val first = Any()
        val second = Any()
        gate.resume()
        gate.begin(first)
        try {
            gate.begin(second)
            fail("Only one installer request may be pending.")
        } catch (_: IllegalStateException) {
            assertTrue(gate.isCurrent(first))
            assertFalse(gate.isCurrent(second))
        }

        assertSame(first, gate.cancel())
        assertFalse(gate.finish(first))
        assertNull(gate.cancel())
        gate.begin(second)
        assertTrue(gate.finish(second))
    }
}
