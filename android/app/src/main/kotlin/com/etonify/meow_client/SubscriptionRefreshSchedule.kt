package com.etonify.meow_client

import org.json.JSONArray
import org.json.JSONObject

internal object SubscriptionRefreshSchedule {
    private const val STAGING_BUDGET = 64L * 1024 * 1024
    private const val QUOTA_RETRY_AT = "quotaRetryAt"
    private const val QUOTA_RETRY_DELAY = 60 * 60_000L

    // Only the scheduling plan changes on a quota miss. An earlier unconsumed
    // result, including one for this same source, remains available to Flutter.
    fun stageWithinQuota(
        profile: JSONObject, used: Long, replaced: Long, incoming: Long, now: Long,
        savePlan: () -> Unit, stage: () -> Unit,
    ) {
        if (used - replaced + incoming <= STAGING_BUDGET) {
            stage()
        } else {
            profile.put(QUOTA_RETRY_AT, now + QUOTA_RETRY_DELAY)
            savePlan()
        }
    }

    fun inheritQuotaDelays(old: JSONArray?, fresh: JSONArray, now: Long) {
        if (old == null) return
        val deferred = mutableMapOf<String, JSONObject>()
        for (i in 0 until old.length()) {
            val prior = old.optJSONObject(i) ?: continue
            val id = prior.opt("id") as? String ?: continue
            if (prior.optLong(QUOTA_RETRY_AT) > now) deferred[id] = prior
        }
        if (deferred.isEmpty()) return
        for (i in 0 until fresh.length()) {
            val profile = fresh.getJSONObject(i)
            val prior = deferred[profile.getString("id")] ?: continue
            if (prior.opt("token") == profile.getString("token")) {
                profile.put(QUOTA_RETRY_AT, prior.getLong(QUOTA_RETRY_AT))
            }
        }
    }

    fun retainPendingSuccess(result: JSONObject, previous: JSONObject?) {
        if (!result.has("failure") || previous == null ||
            previous.optString("token") != result.getString("token") ||
            previous.optBoolean("acknowledged")) return
        val success = if (previous.has("failure")) previous.optJSONObject("pendingSuccess") else previous
        if (success != null) result.put("pendingSuccess", success)
    }

    fun nextDueAt(plan: JSONObject, previous: JSONObject?): Long {
        val dueAt = maxOf(plan.getLong("dueAt"), plan.optLong(QUOTA_RETRY_AT))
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
