package com.workspace180.socialmanager.mediaengine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TtsLocaleResolverTest {
    @Test
    fun `hinglish and tenglish prefer en-IN then en-US then Indic base`() {
        assertEquals(listOf("en-IN", "en-US", "hi-IN", "default"), TtsLocaleResolver.resolveCandidates("hi-Latn"))
        assertEquals(listOf("en-IN", "en-US", "te-IN", "default"), TtsLocaleResolver.resolveCandidates("tenglish"))
        assertEquals(listOf("en-IN", "en-US", "mr-IN", "default"), TtsLocaleResolver.resolveCandidates("mr-Latn"))
    }

    @Test
    fun `native Indic codes try exact then regional IN then English fallback`() {
        val hi = TtsLocaleResolver.resolveCandidates("hi")
        assertEquals("hi", hi.first())
        assertTrue(hi.contains("hi-IN"))
        assertTrue(hi.contains("en-IN"))
        assertEquals("default", hi.last())
    }

    @Test
    fun `blank tag defaults cleanly without throwing`() {
        assertEquals(listOf("en-IN", "en-US", "default"), TtsLocaleResolver.resolveCandidates(""))
        assertEquals(listOf("en-IN", "en-US", "default"), TtsLocaleResolver.resolveCandidates(null))
    }
}
