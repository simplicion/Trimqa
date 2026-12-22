package com.workspace180.socialmanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShareIntakeHelperTest {
    @Test
    fun `extractFirstUrl pulls clean URLs from noisy share sheet snippets`() {
        assertEquals(
            "https://lnkd.in/d8xYz12",
            ShareIntakeHelper.extractFirstUrl("Check this LinkedIn post: https://lnkd.in/d8xYz12!")
        )
        assertEquals(
            "https://www.instagram.com/reel/C9abc123/",
            ShareIntakeHelper.extractFirstUrl("Watch https://www.instagram.com/reel/C9abc123/, great tips.")
        )
        assertNull(ShareIntakeHelper.extractFirstUrl("Plain text without any URL"))
    }

    @Test
    fun `detectPlatform recognizes YouTube, Instagram, Facebook, and LinkedIn`() {
        assertEquals("youtube", ShareIntakeHelper.detectPlatform("https://youtu.be/dQw4w9WgXcQ", null))
        assertEquals("instagram", ShareIntakeHelper.detectPlatform("https://www.instagram.com/p/abc/", null))
        assertEquals("facebook", ShareIntakeHelper.detectPlatform("https://fb.watch/xyz/", null))
        assertEquals("linkedin", ShareIntakeHelper.detectPlatform(null, "Shared from linkedin.com/posts/founder-1"))
        assertEquals("unknown", ShareIntakeHelper.detectPlatform("https://example.com", "hello"))
    }
}
