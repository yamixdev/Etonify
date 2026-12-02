package com.etonify.meow_client

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], manifest = Config.NONE)
class SubscriptionRefreshScheduleTest {
    private val plan = JSONObject().put("token", "a").put("dueAt", 100L)
        .put("intervalMillis", 3_600_000L)

    @Test fun `successful download is checked again without opening app`() {
        val previous = JSONObject().put("token", "a").put("time", 100L)
        assertEquals(3_600_100L, SubscriptionRefreshSchedule.nextDueAt(plan, previous))
    }

    @Test fun `failed download retries with bounded backoff`() {
        val previous = JSONObject().put("token", "a").put("time", 100L)
            .put("failure", "timeout").put("failures", 1)
        assertEquals(900_100L, SubscriptionRefreshSchedule.nextDueAt(plan, previous))
        previous.put("failures", 20)
        assertEquals(21_600_100L, SubscriptionRefreshSchedule.nextDueAt(plan, previous))
    }

    @Test fun `changed source ignores previous attempt but respects new due time`() {
        val previous = JSONObject().put("token", "old").put("time", Long.MAX_VALUE)
        assertEquals(100L, SubscriptionRefreshSchedule.nextDueAt(plan, previous))
    }

    @Test fun `completion schedules the next deadline and backs off when nothing could be saved`() {
        assertEquals(10_000_000L, SubscriptionRefreshSchedule.eligibleAt(10_000_000L, 500L, true))
        assertEquals(900_500L, SubscriptionRefreshSchedule.eligibleAt(100L, 500L, true))
        assertEquals(500L, SubscriptionRefreshSchedule.eligibleAt(100L, 500L, false))
    }

    @Test fun `acknowledged result preserves the interval without retaining its body`() {
        val previous = JSONObject().put("token", "a").put("time", 200L).put("acknowledged", true)
        val failure = JSONObject().put("token", "a").put("time", 300L).put("failure", "dns")
        assertEquals(3_600_200L, SubscriptionRefreshSchedule.nextDueAt(plan, previous))
        SubscriptionRefreshSchedule.retainPendingSuccess(failure, previous)
        assertFalse(failure.has("pendingSuccess"))
    }

    @Test fun `failed refresh keeps unapplied success without nesting history`() {
        val success = JSONObject().put("token", "a").put("time", 100L).put("body", "valid")
        val failure = JSONObject().put("token", "a").put("time", 200L).put("failure", "dns")
        SubscriptionRefreshSchedule.retainPendingSuccess(failure, success)
        assertEquals("valid", failure.getJSONObject("pendingSuccess").getString("body"))
        val next = JSONObject().put("token", "a").put("time", 300L).put("failure", "dns")
        SubscriptionRefreshSchedule.retainPendingSuccess(next, failure)
        assertEquals(100L, next.getJSONObject("pendingSuccess").getLong("time"))
        assertFalse(next.getJSONObject("pendingSuccess").has("pendingSuccess"))
        val changed = JSONObject().put("token", "b").put("failure", "dns")
        SubscriptionRefreshSchedule.retainPendingSuccess(changed, success)
        assertFalse(changed.has("pendingSuccess"))
    }
}
