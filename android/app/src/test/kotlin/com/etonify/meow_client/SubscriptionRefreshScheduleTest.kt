package com.etonify.meow_client

import org.json.JSONObject
import org.json.JSONArray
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

    @Test fun `quota defers only the oversized replacement and preserves its staged data`() {
        val large = JSONObject(plan.toString()).put("id", "large")
        val small = JSONObject(plan.toString()).put("id", "small")
        val mib = 1024L * 1024
        val staged = mutableMapOf("large" to 2 * mib)
        var savedPlan = 0
        for ((item, bytes) in listOf(large to 7 * mib, small to 100 * 1024L)) {
            val id = item.getString("id")
            SubscriptionRefreshSchedule.stageWithinQuota(
                item, 60 * mib, staged[id] ?: 0L, bytes, 500L,
                savePlan = { savedPlan++ }, stage = { staged[id] = bytes },
            )
        }
        assertEquals(2 * mib, staged["large"])
        assertEquals(100 * 1024L, staged["small"])
        assertEquals(1, savedPlan)
        val deferred = SubscriptionRefreshSchedule.nextDueAt(large, null)
        assertTrue(deferred > 500L)
        assertEquals(100L, SubscriptionRefreshSchedule.nextDueAt(small, null))
        val original = JSONArray().put(large)
        fun nextPlan(token: String, now: Long): Long {
            val fresh = JSONObject(plan.toString()).put("id", "large").put("token", token)
            SubscriptionRefreshSchedule.inheritQuotaDelays(original, JSONArray().put(fresh), now)
            return SubscriptionRefreshSchedule.nextDueAt(fresh, null)
        }
        assertEquals(deferred, nextPlan("a", 600L))
        assertEquals(100L, nextPlan("b", 600L))
        assertEquals(100L, nextPlan("a", deferred))
    }

    @Test fun `a replacement may exactly fill the staging budget`() {
        val mib = 1024L * 1024
        var saved = false
        SubscriptionRefreshSchedule.stageWithinQuota(plan, 60 * mib, 2 * mib, 6 * mib, 500L,
            savePlan = { fail("unexpected deferral") }, stage = { saved = true })
        assertTrue(saved)
    }

    @Test fun `persisted quota deadline survives a fresh worker without a staged result`() {
        val restored = JSONObject("""{"id":"large","token":"a","dueAt":100,"quotaRetryAt":3600500}""")
        assertEquals(3600500L, SubscriptionRefreshSchedule.nextDueAt(restored, null))
    }

    @Test fun `an obsolete malformed deferral cannot prevent replacing the plan`() {
        val old = JSONArray().put("broken").put(JSONObject().put("quotaRetryAt", 500L))
        val fresh = JSONObject(plan.toString()).put("id", "active")
        SubscriptionRefreshSchedule.inheritQuotaDelays(old, JSONArray().put(fresh), 200L)
        assertEquals(100L, SubscriptionRefreshSchedule.nextDueAt(fresh, null))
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
