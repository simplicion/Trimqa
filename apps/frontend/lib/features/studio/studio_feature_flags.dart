/// Central V1 launch feature flags for Trimqa Studio.
///
/// Keeping heavy / experimental NLE tools behind flags (instead of deleting code)
/// ships a fast, rock-solid, Kalakar-lean launch editor while preserving all
/// advanced modules for V1.2+ activation.
class StudioFeatureFlags {
  StudioFeatureFlags._();

  /// AI 2D Motion Graphics video generator — shown with a `Coming Soon` badge for V1.0.
  static bool ai2dVideo = false;

  /// On-device multi-track Timeline Editor (`/studio/session`) — Coming Soon.
  static bool timelineEditor = false;

  /// Heavy NLE clip & dock tools (Color Wheels/Curves, Doodles, Glitch FX, Chroma/Cutout,
  /// Masking, Slip, Replace, Audio FX, Stickers, Cards, AI Director, Stabilise, Freeze).
  static bool advancedEditor = false;

  /// Server-side human matting (`behindSubject` captions behind subject) — V1.2 Pro Add-On.
  static bool subjectMasking = false;

  /// Auto B-roll stock search/insertion (replaced by clean manual Overlay tool in V1).
  static bool broll = false;

  /// Zoom toolbar button (replaced by direct 2-finger pinch-zoom on the preview in V1).
  static bool zoom = false;

  /// Dedicated Trim toolbar button (replaced by direct timeline left/right edge drag handles & Split).
  static bool trim = false;

  /// In-editor AI suggestion actions (`Edit Like…`, `Cut Retakes`, `AI Director`).
  static bool aiSuggestions = false;

  /// Community caption presets tab (JSON-only `CaptionOverrides` with `@handle` credit).
  static bool communityTemplates = true;

  /// Dual-language secondary caption track via `/translate-captions`.
  static bool secondaryCaptions = true;

  /// Reset flags to production defaults (used in widget/unit tests).
  static void resetDefaults() {
    ai2dVideo = false;
    timelineEditor = false;
    advancedEditor = false;
    subjectMasking = false;
    broll = false;
    zoom = false;
    trim = false;
    aiSuggestions = false;
    communityTemplates = true;
    secondaryCaptions = true;
  }
}
