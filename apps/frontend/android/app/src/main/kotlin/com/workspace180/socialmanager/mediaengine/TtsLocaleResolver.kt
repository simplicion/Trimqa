package com.workspace180.socialmanager.mediaengine

/**
 * Pure Kotlin locale fallback resolver for on-device Android TextToSpeech.
 * Ensures Romanized / code-mixed "-lish" scripts (e.g. hi-Latn Hinglish, te-Latn Tenglish)
 * and missing regional voices degrade gracefully to en-IN / base language / en-US / default
 * rather than aborting export with TTS_LANGUAGE_UNAVAILABLE.
 */
object TtsLocaleResolver {
    fun resolveCandidates(languageTag: String?): List<String> {
        val raw = languageTag?.trim().orEmpty()
        if (raw.isEmpty()) return listOf("en-IN", "en-US", "default")

        val lower = raw.lowercase()
        val out = LinkedHashSet<String>()

        val isRomanMix = lower.endsWith("-latn") ||
            lower in setOf("hinglish", "tenglish", "tanglish", "marathilish", "manglish", "kanglish", "benglish", "gujlish", "punglish", "urdish")

        if (isRomanMix) {
            // Roman-letter Indian/English mixes sound best with en-IN first, then en-US, then base language.
            out.add("en-IN")
            out.add("en-US")
            val base = when (lower) {
                "hinglish" -> "hi-IN"
                "tenglish" -> "te-IN"
                "tanglish" -> "ta-IN"
                "marathilish" -> "mr-IN"
                "manglish" -> "ml-IN"
                "kanglish" -> "kn-IN"
                "benglish" -> "bn-IN"
                "gujlish" -> "gu-IN"
                "punglish" -> "pa-IN"
                "urdish" -> "ur-IN"
                else -> raw.substringBefore("-").lowercase() + "-IN"
            }
            out.add(base)
            out.add("default")
            return out.toList()
        }

        out.add(raw)
        if (!raw.contains("-") && lower in setOf("hi", "mr", "te", "ta", "kn", "ml", "bn", "gu", "pa", "or", "as", "ur", "ne")) {
            out.add("$lower-IN")
        }
        val primary = raw.substringBefore("-")
        if (primary != raw && primary.isNotBlank()) out.add(primary)
        out.add("en-IN")
        out.add("en-US")
        out.add("default")
        return out.toList()
    }
}
