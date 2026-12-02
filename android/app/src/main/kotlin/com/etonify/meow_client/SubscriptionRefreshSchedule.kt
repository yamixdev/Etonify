package com.etonify.meow_client

import org.json.JSONObject

internal object SubscriptionRefreshSchedule {
    fun retainPendingSuccess(result: JSONObject, previous: JSONObject?) {
        if (!result.has("failure") || previous == null ||
            previous.optString("token") != result.getString("token") ||
            previous.optBoolean("acknowledged")) return
        val success = if (previous.has("failure")) previous.optJSONObject("pendingSuccess") else previous
        if (success != null) result.put("pendingSuccess", success)
    }

    fun nextDueAt(plan: JSONObject, previous: JSONObject?): Long {
        val dueAt = plan.getLong("dueAt")
        if (previous == null || previous.optString("token") != plan.getString("token")) return dueAt
        val delay = if (previous.has("failure")) {
            when (previous.optInt("failures", 1)) {
                1 -> 15L
                2 -> 60L
                3 -> 180L
                else -> 360L
            } * 60_000L
        } else {
            plan.optLong("intervalMillis", 3_600_000L).coerceAtLeast(900_000L)
        }
        return maxOf(dueAt, previous.optLong("time") + delay)
    }

    fun eligibleAt(dueAt: Long, now: Long, afterRun: Boolean): Long =
        if (afterRun && dueAt <= now) now + 15 * 60 * 1000L else maxOf(dueAt, now)
}
