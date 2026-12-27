package com.etonify.meow_client.singbox

/**
 * One scheduled drain per active delivery lease. Publishing while a drain is
 * in progress cannot strand the latest sample; invalidation makes old producers
 * and posted callbacks harmless when the runtime or Flutter sink changes.
 */
internal class LatestStatusEventQueue<T : Any> {
    data class Snapshot<T>(val payload: T?, val lastEmitted: T?)

    private var generation = 0L
    private var scheduled = false
    private var latest: T? = null
    private var lastEmitted: T? = null

    @Synchronized fun generation(): Long = generation

    @Synchronized fun isCurrent(lease: Long): Boolean = lease == generation

    @Synchronized
    fun invalidate() {
        generation++
        scheduled = false
        latest = null
        lastEmitted = null
    }

    @Synchronized
    fun offer(lease: Long, payload: T): Boolean {
        if (lease != generation) return false
        latest = payload
        if (scheduled) return false
        scheduled = true
        return true
    }

    @Synchronized
    fun snapshot(lease: Long): Snapshot<T>? =
        if (lease == generation && scheduled) Snapshot(latest, lastEmitted) else null

    @Synchronized
    fun finish(lease: Long, observed: T?, emitted: Boolean): Boolean {
        if (lease != generation || !scheduled) return false
        if (emitted) lastEmitted = observed
        scheduled = latest != null && latest != observed
        return scheduled
    }
}
