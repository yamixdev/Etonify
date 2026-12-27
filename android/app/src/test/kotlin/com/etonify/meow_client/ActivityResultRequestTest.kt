package com.etonify.meow_client

import org.junit.Assert.*
import org.junit.Test

class ActivityResultRequestTest {
    @Test
    fun `detached caller is cancelled once and old launcher result cannot claim a new request`() {
        val gate = ActivityResultRequest<Any>()
        val old = Any()
        val replacement = Any()
        assertTrue(gate.begin(old))
        assertFalse(gate.begin(replacement))
        assertSame(old, gate.cancelCaller())
        assertNull(gate.cancelCaller())
        assertFalse(gate.begin(replacement))
        assertNull(gate.complete())
        assertTrue(gate.begin(replacement))
        assertSame(replacement, gate.complete())
        assertNull(gate.complete())
    }

    @Test
    fun `launcher failure releases reservation for retry`() {
        val gate = ActivityResultRequest<Any>()
        val first = Any()
        val second = Any()
        assertTrue(gate.begin(first))
        assertSame(first, gate.complete())
        assertTrue(gate.begin(second))
        assertSame(second, gate.complete())
    }
}
