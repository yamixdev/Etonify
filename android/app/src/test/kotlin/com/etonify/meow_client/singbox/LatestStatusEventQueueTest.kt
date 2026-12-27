package com.etonify.meow_client.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LatestStatusEventQueueTest {
    @Test
    fun `producer during drain retains trailing sample without another offer`() {
        val queue = LatestStatusEventQueue<String>()
        val generation = queue.generation()
        assertTrue(queue.offer(generation, "first"))
        val first = queue.snapshot(generation)!!
        assertEquals("first", first.payload)
        assertFalse(queue.offer(generation, "latest"))

        assertTrue(queue.finish(generation, first.payload, emitted = true))
        val latest = queue.snapshot(generation)!!
        assertEquals("latest", latest.payload)
        assertFalse(queue.finish(generation, latest.payload, emitted = true))
        assertNull(queue.snapshot(generation))
    }

    @Test
    fun `producer during duplicate decision retains changed sample`() {
        val queue = LatestStatusEventQueue<String>()
        val generation = queue.generation()
        assertTrue(queue.offer(generation, "same"))
        assertFalse(queue.finish(generation, queue.snapshot(generation)!!.payload, emitted = true))
        assertTrue(queue.offer(generation, "same"))
        val duplicate = queue.snapshot(generation)!!
        assertEquals(duplicate.payload, duplicate.lastEmitted)
        assertFalse(queue.offer(generation, "changed"))
        assertTrue(queue.finish(generation, duplicate.payload, emitted = false))
        assertEquals("changed", queue.snapshot(generation)!!.payload)
    }

    @Test
    fun `lifecycle invalidation isolates queued old drain and old producer from fresh lease`() {
        val queue = LatestStatusEventQueue<String>()
        val old = queue.generation()
        assertTrue(queue.offer(old, "old"))
        val inFlight = queue.snapshot(old)!!
        queue.invalidate()
        val fresh = queue.generation()
        assertFalse(queue.isCurrent(old))
        assertNull(queue.snapshot(old))
        assertFalse(queue.offer(old, "late"))
        assertTrue(queue.offer(fresh, "fresh"))
        assertFalse(queue.finish(old, inFlight.payload, emitted = true))
        assertEquals("fresh", queue.snapshot(fresh)!!.payload)
        assertTrue(queue.isCurrent(fresh))
    }

    @Test
    fun `equal concurrent samples need no extra drain and new lease resets dedup`() {
        val queue = LatestStatusEventQueue<String>()
        val generation = queue.generation()
        assertTrue(queue.offer(generation, "same"))
        val first = queue.snapshot(generation)!!
        assertFalse(queue.offer(generation, "same"))
        assertFalse(queue.finish(generation, first.payload, emitted = true))
        queue.invalidate()
        val fresh = queue.generation()
        assertTrue(queue.offer(fresh, "same"))
        assertNull(queue.snapshot(fresh)!!.lastEmitted)
    }
}
