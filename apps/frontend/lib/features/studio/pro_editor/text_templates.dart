/// Brand look applied on top of a text template.
class BrandLook {
  BrandLook({this.font, String? primaryColor, String? accentColor})
      : primaryColor = hex6(primaryColor),
        accentColor = hex6(accentColor);

  const BrandLook._none()
      : font = null,
        primaryColor = null,
        accentColor = null;

  final String? font;
  final String? primaryColor;
  final String? accentColor;

  static const none = BrandLook._none();

  static String? hex6(String? v) {
    var h = v?.trim().replaceFirst('#', '') ?? '';
    if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
    if ((h.length != 6 && h.length != 8) || int.tryParse(h, radix: 16) == null) {
      return null;
    }
    return '#${h.substring(0, 6).toUpperCase()}';
  }
}

/// Ready-made animated text template built from caption-style fields shared across
/// live preview, `pro_video_editor` layer export, and the AI Director.
class TextTemplate {
  const TextTemplate({
    required this.id,
    required this.name,
    required this.sample,
    required this.positionY,
    required this.defaultSeconds,
    required this.build,
  });

  final String id;
  final String name;
  final String sample;
  final double positionY;
  final int defaultSeconds;
  final Map<String, dynamic> Function(BrandLook brand) build;

  Map<String, dynamic> style([BrandLook brand = BrandLook.none]) => build(brand);

  static Map<String, dynamic> _base(String preset, double y, BrandLook b) => {
        'preset': preset,
        'fontFamily': b.font != null && b.font!.isNotEmpty ? b.font : 'Inter',
        'fontSizePx': 72.0,
        'fontWeight': 800,
        'textColor': '#FFFFFF',
        'highlightColor': b.accentColor ?? '#EA580C',
        'strokeColor': '#000000',
        'strokeWidthPx': 4,
        'shadow': true,
        'glow': false,
        'uppercase': false,
        'positionX': 0.5,
        'positionY': y,
        'alignment': 'center',
      };

  static final all = <TextTemplate>[
    TextTemplate(
      id: 'bold_title',
      name: 'Bold Hook',
      sample: 'THE ONE MISTAKE',
      positionY: 0.22,
      defaultSeconds: 3,
      build: (b) => {
        ..._base('TPL_BOLD_TITLE', 0.22, b),
        'fontFamily': b.font ?? 'Anton',
        'fontSizePx': 90.0,
        'fontWeight': 900,
        'uppercase': true,
        'enter': {'type': 'pop', 'durationMs': 360},
        'exit': {'type': 'fade', 'durationMs': 280},
      },
    ),
    TextTemplate(
      id: 'lower_third',
      name: 'Lower Third',
      sample: 'Jane Doe · Founder',
      positionY: 0.80,
      defaultSeconds: 4,
      build: (b) => {
        ..._base('TPL_LOWER_THIRD', 0.80, b),
        'fontSizePx': 44.0,
        'fontWeight': 700,
        'strokeWidthPx': 0,
        'shadow': false,
        'background': {
          'color': '${b.primaryColor ?? '#121214'}EB',
          'paddingPx': 18,
          'radiusPx': 12,
        },
        'enter': {'type': 'slide_up', 'durationMs': 380},
        'exit': {'type': 'slide_down', 'durationMs': 300},
      },
    ),
    TextTemplate(
      id: 'subscribe_cta',
      name: 'Orange Pill CTA',
      sample: 'Watch till the end →',
      positionY: 0.84,
      defaultSeconds: 3,
      build: (b) => {
        ..._base('TPL_CTA', 0.84, b),
        'fontSizePx': 50.0,
        'fontWeight': 800,
        'textColor': '#FFFFFF',
        'strokeWidthPx': 0,
        'shadow': false,
        'background': {
          'color': b.accentColor ?? '#EA580C',
          'paddingPx': 20,
          'radiusPx': 28,
        },
        'enter': {'type': 'pop', 'durationMs': 320},
        'loop': {'type': 'pulse', 'periodMs': 1100},
      },
    ),
    TextTemplate(
      id: 'clean_editorial',
      name: 'White Editorial',
      sample: '3 Simple Rules',
      positionY: 0.28,
      defaultSeconds: 4,
      build: (b) => {
        ..._base('TPL_WHITE_PILL', 0.28, b),
        'fontFamily': b.font ?? 'Plus Jakarta Sans',
        'fontSizePx': 58.0,
        'fontWeight': 800,
        'textColor': '#111111',
        'strokeWidthPx': 0,
        'shadow': false,
        'background': {
          'color': '#FFFFFFF2',
          'paddingPx': 20,
          'radiusPx': 14,
        },
        'enter': {'type': 'slide_up', 'durationMs': 350},
      },
    ),
    TextTemplate(
      id: 'quote',
      name: 'Minimal Quote',
      sample: '“Consistency compounds.”',
      positionY: 0.45,
      defaultSeconds: 4,
      build: (b) => {
        ..._base('TPL_QUOTE', 0.45, b),
        'fontFamily': b.font ?? 'Playfair Display',
        'fontSizePx': 62.0,
        'fontWeight': 600,
        'strokeWidthPx': 0,
        'shadow': true,
        'enter': {'type': 'typewriter', 'durationMs': 1100},
      },
    ),
    TextTemplate(
      id: 'big_number',
      name: 'Big Stat',
      sample: '3.4X ROI',
      positionY: 0.38,
      defaultSeconds: 3,
      build: (b) => {
        ..._base('TPL_BIG_NUMBER', 0.38, b),
        'fontFamily': b.font ?? 'Bebas Neue',
        'fontSizePx': 140.0,
        'fontWeight': 900,
        'textColor': b.accentColor ?? '#EA580C',
        'strokeColor': '#FFFFFF',
        'strokeWidthPx': 6,
        'enter': {'type': 'zoom', 'durationMs': 350},
        'loop': {'type': 'float', 'periodMs': 1600},
      },
    ),
  ];

  static TextTemplate? byId(String id) =>
      all.where((t) => t.id == id).firstOrNull;
}
