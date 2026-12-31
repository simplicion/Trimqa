// GENERATED FILE — DO NOT EDIT MANUALLY.
// Synced via: npx tsx scripts/gen-sandbox-catalogs.ts
// Sources: packages/video-contracts/src/caption-templates.ts & caption-emphasis.ts

export interface SandboxCaptionTemplate {
  id: string;
  name: string;
  description: string;
  bestFor: string[];
  mood: string;
  energy: number;
  editable: string[];
  legacyIds: string[];
  aliases: string[];
  styleV2: any;
  legacyStyle: Record<string, any>;
}

export const CAPTION_FONT_FAMILIES: readonly string[] = [
  "Inter",
  "Anton",
  "Archivo Black",
  "Montserrat",
  "Poppins",
  "Syne",
  "Outfit",
  "Roboto",
  "Bebas Neue",
  "Playfair Display",
  "Space Grotesk",
  "Courier Prime",
  "Baloo 2",
  "Baloo Da 2",
  "Baloo Thambi 2",
  "Baloo Tammudu 2",
  "Baloo Bhai 2",
  "Baloo Paaji 2",
  "Baloo Tamma 2",
  "Baloo Chettan 2",
  "Baloo Bhaina 2",
  "Mukta",
  "Cairo",
  "Kanit",
  "Noto Sans",
  "Noto Sans Devanagari",
  "Noto Sans Bengali",
  "Noto Sans Tamil",
  "Noto Sans Telugu",
  "Noto Sans Gujarati",
  "Noto Sans Gurmukhi",
  "Noto Sans Kannada",
  "Noto Sans Malayalam",
  "Noto Sans Oriya",
  "Noto Sans Arabic",
  "Noto Sans SC",
  "Noto Sans JP",
  "Noto Sans KR",
  "Noto Sans Thai",
  "Noto Serif"
];

export const CAPTION_TEMPLATES_52: readonly SandboxCaptionTemplate[] = [
  {
    "id": "IMPACT_BOLD",
    "name": "Impact Bold",
    "description": "Condensed heavy capitals in yellow with a double black outline; each phrase springs in.",
    "bestFor": [
      "hype",
      "challenge",
      "gaming",
      "reaction",
      "giveaway",
      "high-energy vlog"
    ],
    "mood": "hype",
    "energy": 5,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "MRBEAST_HYPE",
      "STREET_IMPACT",
      "BOLD_CENTER"
    ],
    "aliases": [
      "mrbeast",
      "mr beast",
      "beast",
      "beast style",
      "mrbeast style",
      "high energy",
      "hype",
      "hype punch",
      "impact",
      "street",
      "street impact",
      "urban",
      "heavy impact",
      "youtube hype"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Anton",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 400,
        "sizePx": 72,
        "sizeRangePx": {
          "min": 50,
          "max": 101
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.05,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFE600"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 6,
            "join": "round"
          },
          {
            "color": "#000000",
            "widthPx": 14,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 6,
          "blurPx": 0,
          "color": "#000000CC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1.12,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1.2,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "spring-pop",
          "durationMs": 260,
          "easing": {
            "type": "spring",
            "stiffness": 420,
            "damping": 16
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 500,
            "damping": 20
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "center",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "shorts",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 400,
        "maxDurationMs": 2000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FF3B30",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "IMPACT_BOLD",
      "animation": "word_pop",
      "fontFamily": "Anton",
      "fontWeight": 400,
      "fontSizePx": 72,
      "textColor": "#FFE600",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 6,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.5,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 260
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "stroke2Color": "#000000",
      "stroke2WidthPx": 14,
      "safeZone": "shorts",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Anton",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 400,
          "sizePx": 72,
          "sizeRangePx": {
            "min": 50,
            "max": 101
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.05,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFE600"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 6,
              "join": "round"
            },
            {
              "color": "#000000",
              "widthPx": 14,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 6,
            "blurPx": 0,
            "color": "#000000CC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1.12,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1.2,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "spring-pop",
            "durationMs": 260,
            "easing": {
              "type": "spring",
              "stiffness": 420,
              "damping": 16
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 500,
              "damping": 20
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "center",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "shorts",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 400,
          "maxDurationMs": 2000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FF3B30",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "SPOTLIGHT_WORD",
    "name": "Spotlight Word",
    "description": "Ultra-bold white capitals; the spoken word lights up in an accent colour with a spring.",
    "bestFor": [
      "business",
      "education",
      "talking head",
      "sales",
      "coaching",
      "tips"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "HORMOZI_BOUNCE",
      "ONE_WORD_PUNCH"
    ],
    "aliases": [
      "hormozi",
      "alex hormozi",
      "hormozi style",
      "hormozi viral",
      "punchy bounce",
      "punchy",
      "bounce",
      "viral bounce",
      "spotlight",
      "spotlight word"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Montserrat",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 900,
        "sizePx": 64,
        "sizeRangePx": {
          "min": 45,
          "max": 90
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.08,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 6,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 4,
          "blurPx": 4,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FACC15",
          "scale": 1.18,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1.18,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 160,
          "easing": {
            "type": "back",
            "overshoot": 1.4
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 0,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 380,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 500,
        "maxDurationMs": 2200,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#22C55E",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "SPOTLIGHT_WORD",
      "animation": "word_pop",
      "fontFamily": "Montserrat",
      "fontWeight": 900,
      "fontSizePx": 64,
      "textColor": "#FFFFFF",
      "highlightColor": "#FACC15",
      "strokeColor": "#000000",
      "strokeWidthPx": 6,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 160
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Montserrat",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 900,
          "sizePx": 64,
          "sizeRangePx": {
            "min": 45,
            "max": 90
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.08,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 6,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 4,
            "blurPx": 4,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FACC15",
            "scale": 1.18,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1.18,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 160,
            "easing": {
              "type": "back",
              "overshoot": 1.4
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 0,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 380,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 500,
          "maxDurationMs": 2200,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#22C55E",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "KEYWORD_POP",
    "name": "Keyword Pop",
    "description": "Two to four words; one key word is larger and coloured by its meaning (gain, warning or emphasis).",
    "bestFor": [
      "business",
      "finance",
      "explainer",
      "tips",
      "education",
      "facts"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "VOX_EXPLAINER"
    ],
    "aliases": [
      "keyword",
      "keyword pop",
      "key word",
      "highlighter",
      "highlighter tag",
      "highlight tag",
      "marker",
      "explainer",
      "vox",
      "vox explainer",
      "vox style"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 60,
        "sizeRangePx": {
          "min": 42,
          "max": 84
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 5,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 6,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1.35,
          "opacity": 1,
          "yOffsetPx": -4,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 180,
          "easing": {
            "type": "back",
            "overshoot": 1.7
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 600,
        "maxDurationMs": 2500,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "ai-chosen",
        "colors": {
          "emphasis": "#FACC15",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "KEYWORD_POP",
      "animation": "none",
      "fontFamily": "Poppins",
      "fontWeight": 800,
      "fontSizePx": 60,
      "textColor": "#FFFFFF",
      "highlightColor": "#FACC15",
      "strokeColor": "#000000",
      "strokeWidthPx": 5,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 60,
          "sizeRangePx": {
            "min": 42,
            "max": 84
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 5,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 6,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1.35,
            "opacity": 1,
            "yOffsetPx": -4,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 180,
            "easing": {
              "type": "back",
              "overshoot": 1.7
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 600,
          "maxDurationMs": 2500,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "ai-chosen",
          "colors": {
            "emphasis": "#FACC15",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CINEMA_SUBTITLE",
    "name": "Cinema Subtitle",
    "description": "Elegant sans in white with a soft shadow, one or two lines, gentle fades and reading-speed timing.",
    "bestFor": [
      "storytelling",
      "film",
      "travel",
      "interview",
      "documentary",
      "emotional"
    ],
    "mood": "cinematic",
    "energy": 1,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "motionIntensity"
    ],
    "legacyIds": [
      "CINEMATIC_SUBTITLE",
      "MINIMAL_SUBTITLE"
    ],
    "aliases": [
      "netflix",
      "netflix subtitles",
      "netflix style",
      "netflix captions",
      "cinematic",
      "cinematic captions",
      "cinematic subtitles",
      "cinema",
      "cinema classic",
      "cinema subtitle",
      "movie subtitle",
      "movie subtitles",
      "film subtitle",
      "film subtitles",
      "subtitle style"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Mukta",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 600,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 36,
          "max": 62
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.2,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 2,
          "blurPx": 8,
          "color": "#000000CC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.8,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "line",
        "maxWords": 12,
        "maxCharsPerLine": 42,
        "minDurationMs": 833,
        "maxDurationMs": 7000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 500,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CINEMA_SUBTITLE",
      "animation": "none",
      "fontFamily": "Inter",
      "fontWeight": 600,
      "fontSizePx": 48,
      "textColor": "#FFFFFF",
      "highlightColor": "#F7C204",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.8,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 160
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Mukta",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 600,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 36,
            "max": 62
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.2,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 2,
            "blurPx": 8,
            "color": "#000000CC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.8,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "line",
          "maxWords": 12,
          "maxCharsPerLine": 42,
          "minDurationMs": 833,
          "maxDurationMs": 7000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 500,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "FILM_LOWER_THIRD",
    "name": "Film Lower-Third",
    "description": "Small, widely tracked capitals low in the frame with a slow fade, for a filmic look.",
    "bestFor": [
      "travel",
      "documentary",
      "brand film",
      "storytelling",
      "b-roll heavy"
    ],
    "mood": "cinematic",
    "energy": 1,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "DOCUMENTARY_LOWER"
    ],
    "aliases": [
      "lower third",
      "lower thirds",
      "film look",
      "film lower third",
      "documentary lower",
      "natgeo",
      "nat geo",
      "filmic"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Montserrat",
          "devanagari": "Mukta"
        },
        "weight": 500,
        "sizePx": 38,
        "sizeRangePx": {
          "min": 30,
          "max": 57
        },
        "letterSpacingEm": 0.18,
        "lineHeight": 1.15,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#F5F5F0"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 1,
          "blurPx": 6,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 400,
          "easing": {
            "type": "cubic",
            "mode": "inOut"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 400,
          "easing": {
            "type": "cubic",
            "mode": "inOut"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "custom",
        "x": 0.5,
        "y": 0.8,
        "maxWidthFraction": 0.84,
        "maxLines": 1,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "line",
        "maxWords": 8,
        "maxCharsPerLine": 36,
        "minDurationMs": 1000,
        "maxDurationMs": 5000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "FILM_LOWER_THIRD",
      "animation": "none",
      "fontFamily": "Montserrat",
      "fontWeight": 500,
      "fontSizePx": 38,
      "textColor": "#F5F5F0",
      "highlightColor": "#F7C204",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.8,
      "maxWidthFraction": 0.84,
      "enter": {
        "type": "fade",
        "durationMs": 400
      },
      "exit": {
        "type": "fade",
        "durationMs": 400
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 1,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Montserrat",
            "devanagari": "Mukta"
          },
          "weight": 500,
          "sizePx": 38,
          "sizeRangePx": {
            "min": 30,
            "max": 57
          },
          "letterSpacingEm": 0.18,
          "lineHeight": 1.15,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#F5F5F0"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 1,
            "blurPx": 6,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 400,
            "easing": {
              "type": "cubic",
              "mode": "inOut"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 400,
            "easing": {
              "type": "cubic",
              "mode": "inOut"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "custom",
          "x": 0.5,
          "y": 0.8,
          "maxWidthFraction": 0.84,
          "maxLines": 1,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "line",
          "maxWords": 8,
          "maxCharsPerLine": 36,
          "minDurationMs": 1000,
          "maxDurationMs": 5000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "GLASS_PILL",
    "name": "Glass Pill",
    "description": "A frosted dark pill behind the line; the spoken word sweeps into a soft teal.",
    "bestFor": [
      "education",
      "productivity",
      "lifestyle",
      "aesthetic vlog",
      "talking head"
    ],
    "mood": "clean",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "ALI_ABDAAL_CLEAN",
      "PASTEL_CREATOR"
    ],
    "aliases": [
      "ali abdaal",
      "abdaal",
      "ali abdal",
      "abdal",
      "clean frosted",
      "frosted",
      "glass",
      "glass pill",
      "modern pill",
      "aesthetic",
      "clean pill",
      "pastel",
      "soft pastel",
      "creator pastel",
      "vlog pastel"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 600,
        "sizePx": 50,
        "sizeRangePx": {
          "min": 35,
          "max": 70
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#0F172A",
          "paddingPx": 14,
          "radiusPx": 22,
          "opacity": 0.55
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#5EEAD4",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": "#FFFFFF",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 140,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 140,
          "easing": {
            "type": "linear"
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#5EEAD4",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "GLASS_PILL",
      "animation": "karaoke",
      "fontFamily": "Poppins",
      "fontWeight": 600,
      "fontSizePx": 50,
      "textColor": "#FFFFFF",
      "highlightColor": "#5EEAD4",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#0F172A8C",
        "paddingPx": 14,
        "radiusPx": 22
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 160
      },
      "exit": {
        "type": "fade",
        "durationMs": 140
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.55,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 600,
          "sizePx": 50,
          "sizeRangePx": {
            "min": 35,
            "max": 70
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#0F172A",
            "paddingPx": 14,
            "radiusPx": 22,
            "opacity": 0.55
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#5EEAD4",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": "#FFFFFF",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 140,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 140,
            "easing": {
              "type": "linear"
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#5EEAD4",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "WORD_BOX_SLIDE",
    "name": "Word Box Slide",
    "description": "A rounded colour box slides from word to word under the one being spoken.",
    "bestFor": [
      "tech",
      "startup",
      "explainer",
      "news commentary",
      "talking head"
    ],
    "mood": "techy",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "VARUN_MAYYA_BOX"
    ],
    "aliases": [
      "varun mayya",
      "mayya",
      "word box",
      "box highlight",
      "electric box",
      "tech box",
      "box slide",
      "sliding box"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 2,
          "blurPx": 6,
          "color": "#00000099"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": {
            "color": "#7C3AED",
            "paddingPx": 10,
            "radiusPx": 12
          },
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "box-slide",
          "durationMs": 140,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "WORD_BOX_SLIDE",
      "animation": "word_box",
      "fontFamily": "Inter",
      "fontWeight": 800,
      "fontSizePx": 56,
      "textColor": "#FFFFFF",
      "highlightColor": "#7C3AED",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 150
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 2,
            "blurPx": 6,
            "color": "#00000099"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": {
              "color": "#7C3AED",
              "paddingPx": 10,
              "radiusPx": 12
            },
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "box-slide",
            "durationMs": 140,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "KARAOKE_SWEEP",
    "name": "Karaoke Sweep",
    "description": "Colour fills through each word as it is spoken (right to left for RTL scripts).",
    "bestFor": [
      "music",
      "lyrics",
      "podcast clip",
      "storytelling",
      "kids"
    ],
    "mood": "playful",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "KARAOKE_FROSTED"
    ],
    "aliases": [
      "karaoke",
      "karaoke sweep",
      "frosted karaoke",
      "karaoke pill",
      "frosted pill",
      "sing along",
      "lyrics",
      "lyric captions"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Montserrat",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 5,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FBBF24",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": "#FBBF24",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 120,
          "easing": {
            "type": "linear"
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 5,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "KARAOKE_SWEEP",
      "animation": "karaoke",
      "fontFamily": "Montserrat",
      "fontWeight": 800,
      "fontSizePx": 56,
      "textColor": "#FFFFFF",
      "highlightColor": "#FBBF24",
      "strokeColor": "#000000",
      "strokeWidthPx": 5,
      "shadow": false,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Montserrat",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 5,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FBBF24",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": "#FBBF24",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 120,
            "easing": {
              "type": "linear"
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 5,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "MINIMAL_CLEAN",
    "name": "Minimal Clean",
    "description": "Medium-weight sentence case, no outline, a subtle shadow: quiet and premium.",
    "bestFor": [
      "brand",
      "premium",
      "deep thoughts",
      "productivity",
      "corporate",
      "calm voice-over"
    ],
    "mood": "clean",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "DAN_KOE_MINIMAL"
    ],
    "aliases": [
      "dan koe",
      "dan koe clean",
      "minimal",
      "minimalist",
      "clean minimal",
      "pure minimal",
      "minimal clean"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Mukta",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 500,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 34,
          "max": 67
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 1,
          "blurPx": 4,
          "color": "#00000099"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#CBD5E1",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 5,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "MINIMAL_CLEAN",
      "animation": "none",
      "fontFamily": "Inter",
      "fontWeight": 500,
      "fontSizePx": 48,
      "textColor": "#FFFFFF",
      "highlightColor": "#CBD5E1",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 150
      },
      "exit": {
        "type": "fade",
        "durationMs": 150
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Mukta",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 500,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 34,
            "max": 67
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 1,
            "blurPx": 4,
            "color": "#00000099"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#CBD5E1",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 5,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "LUXE_REVEAL",
    "name": "Luxe Reveal",
    "description": "Refined serif; words reveal with a soft blur and a gentle rise, with a gold accent.",
    "bestFor": [
      "luxury",
      "fashion",
      "real estate",
      "lifestyle",
      "premium brand"
    ],
    "mood": "luxury",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "IMAN_GADZHI_LUXE",
      "GOLDEN_LUXURY"
    ],
    "aliases": [
      "iman gadzhi",
      "gadzhi",
      "luxe",
      "luxury",
      "luxe minimal",
      "gold luxe",
      "quiet luxury",
      "luxe reveal"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Mukta"
        },
        "weight": 400,
        "sizePx": 50,
        "sizeRangePx": {
          "min": 35,
          "max": 70
        },
        "letterSpacingEm": 0.02,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 2,
          "blurPx": 10,
          "color": "#00000099"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0,
          "yOffsetPx": 10,
          "background": null,
          "blurPx": 6
        },
        "active": {
          "color": "#D4AF37",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 220,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "blur-in",
          "staggerMs": 60,
          "durationMs": 320,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "ai-chosen",
        "colors": {
          "emphasis": "#D4AF37",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "LUXE_REVEAL",
      "animation": "word_reveal",
      "fontFamily": "Playfair Display",
      "fontWeight": 400,
      "fontSizePx": 50,
      "textColor": "#FFFFFF",
      "highlightColor": "#D4AF37",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "exit": {
        "type": "fade",
        "durationMs": 220
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Mukta"
          },
          "weight": 400,
          "sizePx": 50,
          "sizeRangePx": {
            "min": 35,
            "max": 70
          },
          "letterSpacingEm": 0.02,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 2,
            "blurPx": 10,
            "color": "#00000099"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0,
            "yOffsetPx": 10,
            "background": null,
            "blurPx": 6
          },
          "active": {
            "color": "#D4AF37",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 220,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "blur-in",
            "staggerMs": 60,
            "durationMs": 320,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "ai-chosen",
          "colors": {
            "emphasis": "#D4AF37",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "NEON_NIGHT",
    "name": "Neon Night",
    "description": "Glowing cyan type with a magenta pulse on the spoken word, steady and flicker-free.",
    "bestFor": [
      "gaming",
      "tech",
      "nightlife",
      "music",
      "edm",
      "fast edits"
    ],
    "mood": "techy",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "CYBER_NEON",
      "NEON_PULSE",
      "NEON_PUNCH"
    ],
    "aliases": [
      "neon",
      "cyber",
      "cyber neon",
      "glow",
      "neon glow",
      "synth neon",
      "neon pulse",
      "synthwave",
      "vaporwave",
      "cyber pulse",
      "glow pulse",
      "cyberpunk",
      "neon night"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Outfit",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 58,
        "sizeRangePx": {
          "min": 41,
          "max": 81
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#E0F2FE"
        },
        "strokes": [
          {
            "color": "#0EA5E9",
            "widthPx": 2,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": {
          "radiusPx": 18,
          "color": "#22D3EE",
          "strength": 0.85
        },
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#F472B6",
          "scale": 1.08,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "blur-in",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 180,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 22
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#F472B6",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "NEON_NIGHT",
      "animation": "word_pop",
      "fontFamily": "Outfit",
      "fontWeight": 800,
      "fontSizePx": 58,
      "textColor": "#E0F2FE",
      "highlightColor": "#F472B6",
      "strokeColor": "#0EA5E9",
      "strokeWidthPx": 2,
      "shadow": false,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "glow": true,
      "enter": {
        "type": "fade",
        "durationMs": 200
      },
      "glowRadiusPx": 18,
      "glowColor": "#22D3EE",
      "glowStrength": 0.85,
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Outfit",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 58,
          "sizeRangePx": {
            "min": 41,
            "max": 81
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#E0F2FE"
          },
          "strokes": [
            {
              "color": "#0EA5E9",
              "widthPx": 2,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": {
            "radiusPx": 18,
            "color": "#22D3EE",
            "strength": 0.85
          },
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#F472B6",
            "scale": 1.08,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "blur-in",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 180,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 22
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#F472B6",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DOCUMENTARY",
    "name": "Documentary",
    "description": "Centred serif with wider tracking and slow fades, for considered narration.",
    "bestFor": [
      "documentary",
      "storytelling",
      "history",
      "editorial",
      "culture",
      "interview"
    ],
    "mood": "cinematic",
    "energy": 1,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "motionIntensity"
    ],
    "legacyIds": [
      "EDITORIAL_SERIF",
      "EDITORIAL_SUBTLE",
      "MINIMAL_SERIF"
    ],
    "aliases": [
      "documentary",
      "documentary style",
      "docu",
      "editorial",
      "serif",
      "editorial serif",
      "vogue",
      "magazine",
      "fashion serif",
      "journalism",
      "bbc"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Mukta",
          "arabic": "Cairo"
        },
        "weight": 600,
        "sizePx": 46,
        "sizeRangePx": {
          "min": 35,
          "max": 64
        },
        "letterSpacingEm": 0.04,
        "lineHeight": 1.25,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 2,
          "blurPx": 8,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 350,
          "easing": {
            "type": "cubic",
            "mode": "inOut"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 350,
          "easing": {
            "type": "cubic",
            "mode": "inOut"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.8,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "line",
        "maxWords": 10,
        "maxCharsPerLine": null,
        "minDurationMs": 1000,
        "maxDurationMs": 6000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DOCUMENTARY",
      "animation": "none",
      "fontFamily": "Playfair Display",
      "fontWeight": 600,
      "fontSizePx": 46,
      "textColor": "#FFFFFF",
      "highlightColor": "#F7C204",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.8,
      "enter": {
        "type": "fade",
        "durationMs": 350
      },
      "exit": {
        "type": "fade",
        "durationMs": 350
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Mukta",
            "arabic": "Cairo"
          },
          "weight": 600,
          "sizePx": 46,
          "sizeRangePx": {
            "min": 35,
            "max": 64
          },
          "letterSpacingEm": 0.04,
          "lineHeight": 1.25,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 2,
            "blurPx": 8,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 350,
            "easing": {
              "type": "cubic",
              "mode": "inOut"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 350,
            "easing": {
              "type": "cubic",
              "mode": "inOut"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.8,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "line",
          "maxWords": 10,
          "maxCharsPerLine": null,
          "minDurationMs": 1000,
          "maxDurationMs": 6000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "TYPEWRITER_STORY",
    "name": "Typewriter Story",
    "description": "Monospaced letters type on in time with the words, on a dark line box.",
    "bestFor": [
      "storytelling",
      "true story",
      "retro",
      "mystery",
      "journal"
    ],
    "mood": "calm",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "NIGHT_RETRO"
    ],
    "aliases": [
      "typewriter",
      "typewriter story",
      "typed",
      "retro",
      "night retro",
      "vintage",
      "arcade",
      "80s",
      "amber retro"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Courier Prime",
          "devanagari": "Mukta"
        },
        "weight": 700,
        "sizePx": 46,
        "sizeRangePx": {
          "min": 32,
          "max": 64
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "line",
          "color": "#000000",
          "paddingPx": 10,
          "radiusPx": 4,
          "opacity": 0.6
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "typewriter",
          "durationMs": 400,
          "easing": {
            "type": "linear"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "start",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 6,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "TYPEWRITER_STORY",
      "animation": "word_reveal",
      "fontFamily": "Courier Prime",
      "fontWeight": 700,
      "fontSizePx": 46,
      "textColor": "#FFFFFF",
      "highlightColor": "#F7C204",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#00000099",
        "paddingPx": 10,
        "radiusPx": 4
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "typewriter",
        "durationMs": 400
      },
      "exit": {
        "type": "fade",
        "durationMs": 150
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "line",
      "backgroundOpacity": 0.6,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Courier Prime",
            "devanagari": "Mukta"
          },
          "weight": 700,
          "sizePx": 46,
          "sizeRangePx": {
            "min": 32,
            "max": 64
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "line",
            "color": "#000000",
            "paddingPx": 10,
            "radiusPx": 4,
            "opacity": 0.6
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "typewriter",
            "durationMs": 400,
            "easing": {
              "type": "linear"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "start",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 6,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "PODCAST_DUO",
    "name": "Podcast Duo",
    "description": "Bold readable captions with a different colour for each speaker.",
    "bestFor": [
      "podcast",
      "interview",
      "conversation",
      "debate",
      "talk show"
    ],
    "mood": "bold",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "RAJ_SHAMANI_BOLD"
    ],
    "aliases": [
      "raj shamani",
      "shamani",
      "podcast",
      "podcast bold",
      "podcast punch",
      "podcast duo",
      "bold talk",
      "two speakers",
      "duo"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Montserrat",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 54,
        "sizeRangePx": {
          "min": 38,
          "max": 76
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 5,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 4,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFD60A",
          "scale": 1.1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FFD60A",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ],
      "speakerColors": [
        "#FFFFFF",
        "#7DD3FC"
      ]
    },
    "legacyStyle": {
      "preset": "PODCAST_DUO",
      "animation": "word_pop",
      "fontFamily": "Montserrat",
      "fontWeight": 800,
      "fontSizePx": 54,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFD60A",
      "strokeColor": "#000000",
      "strokeWidthPx": 5,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 150
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Montserrat",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 54,
          "sizeRangePx": {
            "min": 38,
            "max": 76
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 5,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 4,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFD60A",
            "scale": 1.1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FFD60A",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ],
        "speakerColors": [
          "#FFFFFF",
          "#7DD3FC"
        ]
      }
    }
  },
  {
    "id": "COMIC_PUNCH",
    "name": "Comic Punch",
    "description": "Rounded heavy display letters with a deep outline and a playful bounce on each word.",
    "bestFor": [
      "comedy",
      "kids",
      "pets",
      "food",
      "playful vlog",
      "memes"
    ],
    "mood": "playful",
    "energy": 5,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "comic",
      "comic punch",
      "cartoon",
      "cartoony",
      "playful",
      "meme captions",
      "funny captions"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Baloo 2",
          "devanagari": "Baloo 2"
        },
        "weight": 800,
        "sizePx": 64,
        "sizeRangePx": {
          "min": 45,
          "max": 90
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#1E1B4B",
            "widthPx": 7,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 6,
          "blurPx": 0,
          "color": "#1E1B4B"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FF5A1F",
          "scale": 1.2,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "spring-pop",
          "durationMs": 260,
          "easing": {
            "type": "spring",
            "stiffness": 360,
            "damping": 14
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "bounce",
          "durationMs": 200,
          "easing": {
            "type": "spring",
            "stiffness": 420,
            "damping": 12
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "center",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FF5A1F",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "COMIC_PUNCH",
      "animation": "word_pop",
      "fontFamily": "Baloo 2",
      "fontWeight": 800,
      "fontSizePx": 64,
      "textColor": "#FFFFFF",
      "highlightColor": "#FF5A1F",
      "strokeColor": "#1E1B4B",
      "strokeWidthPx": 7,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.5,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 260
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Baloo 2",
            "devanagari": "Baloo 2"
          },
          "weight": 800,
          "sizePx": 64,
          "sizeRangePx": {
            "min": 45,
            "max": 90
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#1E1B4B",
              "widthPx": 7,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 6,
            "blurPx": 0,
            "color": "#1E1B4B"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FF5A1F",
            "scale": 1.2,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "spring-pop",
            "durationMs": 260,
            "easing": {
              "type": "spring",
              "stiffness": 360,
              "damping": 14
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "bounce",
            "durationMs": 200,
            "easing": {
              "type": "spring",
              "stiffness": 420,
              "damping": 12
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "center",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FF5A1F",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "BOLD_DESI",
    "name": "Bold Desi",
    "description": "Indic-first rounded display type on a dark pill, with a bright box under the spoken word. Hinglish-friendly.",
    "bestFor": [
      "hindi",
      "hinglish",
      "indian creators",
      "regional language",
      "vlog",
      "comedy"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "MUMBAI_BUBBLE"
    ],
    "aliases": [
      "desi",
      "bold desi",
      "desi style",
      "hindi captions",
      "hinglish captions",
      "mumbai",
      "mumbai bubble",
      "desi bubble",
      "bubble",
      "bubble style",
      "vibrant bubble",
      "bollywood"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Baloo 2",
          "devanagari": "Baloo 2",
          "bengali": "Baloo Da 2",
          "tamil": "Baloo Thambi 2",
          "telugu": "Baloo Tammudu 2",
          "gujarati": "Baloo Bhai 2",
          "gurmukhi": "Baloo Paaji 2",
          "kannada": "Baloo Tamma 2",
          "malayalam": "Baloo Chettan 2",
          "odia": "Baloo Bhaina 2"
        },
        "weight": 800,
        "sizePx": 58,
        "sizeRangePx": {
          "min": 41,
          "max": 81
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.3,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#111827",
          "paddingPx": 12,
          "radiusPx": 22,
          "opacity": 0.9
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": {
            "color": "#FF7A00",
            "paddingPx": 8,
            "radiusPx": 14
          },
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 160,
          "easing": {
            "type": "back",
            "overshoot": 1.5
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "box-slide",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FF7A00",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "BOLD_DESI",
      "animation": "word_box",
      "fontFamily": "Baloo 2",
      "fontWeight": 800,
      "fontSizePx": 58,
      "textColor": "#FFFFFF",
      "highlightColor": "#FF7A00",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#111827E6",
        "paddingPx": 12,
        "radiusPx": 22
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 160
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.9,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Baloo 2",
            "devanagari": "Baloo 2",
            "bengali": "Baloo Da 2",
            "tamil": "Baloo Thambi 2",
            "telugu": "Baloo Tammudu 2",
            "gujarati": "Baloo Bhai 2",
            "gurmukhi": "Baloo Paaji 2",
            "kannada": "Baloo Tamma 2",
            "malayalam": "Baloo Chettan 2",
            "odia": "Baloo Bhaina 2"
          },
          "weight": 800,
          "sizePx": 58,
          "sizeRangePx": {
            "min": 41,
            "max": 81
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.3,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#111827",
            "paddingPx": 12,
            "radiusPx": 22,
            "opacity": 0.9
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": {
              "color": "#FF7A00",
              "paddingPx": 8,
              "radiusPx": 14
            },
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 160,
            "easing": {
              "type": "back",
              "overshoot": 1.5
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "box-slide",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FF7A00",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "GRADIENT_EDGE",
    "name": "Gradient Edge",
    "description": "Warm gradient letters with a crisp dark outline that scale down into place.",
    "bestFor": [
      "lifestyle",
      "fitness",
      "travel",
      "product",
      "motivation"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "DYNAMIC_DUO"
    ],
    "aliases": [
      "gradient",
      "gradient edge",
      "dual gradient",
      "dynamic duo",
      "sunset gradient",
      "coral gradient"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Outfit",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 900,
        "sizePx": 62,
        "sizeRangePx": {
          "min": 43,
          "max": 87
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "gradient",
          "top": "#FDE68A",
          "bottom": "#F43F5E"
        },
        "strokes": [
          {
            "color": "#0F172A",
            "widthPx": 4,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 4,
          "blurPx": 6,
          "color": "#00000099"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1.1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "scale-down-in",
          "durationMs": 220,
          "easing": {
            "type": "back",
            "overshoot": 1.2
          }
        },
        "groupExit": {
          "type": "none",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#F43F5E",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "GRADIENT_EDGE",
      "animation": "word_pop",
      "fontFamily": "Outfit",
      "fontWeight": 900,
      "fontSizePx": 62,
      "textColor": "#FDE68A",
      "highlightColor": "#F43F5E",
      "strokeColor": "#0F172A",
      "strokeWidthPx": 4,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 220
      },
      "gradient": {
        "top": "#FDE68A",
        "bottom": "#F43F5E"
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Outfit",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 900,
          "sizePx": 62,
          "sizeRangePx": {
            "min": 43,
            "max": 87
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "gradient",
            "top": "#FDE68A",
            "bottom": "#F43F5E"
          },
          "strokes": [
            {
              "color": "#0F172A",
              "widthPx": 4,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 4,
            "blurPx": 6,
            "color": "#00000099"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1.1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "scale-down-in",
            "durationMs": 220,
            "easing": {
              "type": "back",
              "overshoot": 1.2
            }
          },
          "groupExit": {
            "type": "none",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#F43F5E",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "BREAKING_NEWS",
    "name": "Breaking News",
    "description": "White capitals on a solid colour bar that slides in, for facts and explainers.",
    "bestFor": [
      "news",
      "explainer",
      "facts",
      "announcements",
      "corporate",
      "updates"
    ],
    "mood": "news",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [
      "MONOCHROME_BOLD"
    ],
    "aliases": [
      "breaking news",
      "news bar",
      "news style",
      "news captions",
      "headline bar",
      "monochrome",
      "monochrome bold",
      "swiss",
      "black and white"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Roboto",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 900,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 34,
          "max": 67
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "line",
          "color": "#DC2626",
          "paddingPx": 12,
          "radiusPx": 4,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FDE047",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 5,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "BREAKING_NEWS",
      "animation": "none",
      "fontFamily": "Roboto",
      "fontWeight": 900,
      "fontSizePx": 48,
      "textColor": "#FFFFFF",
      "highlightColor": "#FDE047",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#DC2626FF",
        "paddingPx": 12,
        "radiusPx": 4
      },
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 200
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "line",
      "backgroundOpacity": 1,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Roboto",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 900,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 34,
            "max": 67
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "line",
            "color": "#DC2626",
            "paddingPx": 12,
            "radiusPx": 4,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FDE047",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 5,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "BLACK_GOLD",
    "name": "Black & Gold",
    "description": "Warm champagne-gold active highlights over crisp ivory type on a matte obsidian bar.",
    "bestFor": [
      "luxury",
      "finance",
      "executive",
      "brand",
      "editorial",
      "keynote"
    ],
    "mood": "luxury",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "black gold",
      "black and gold",
      "obsidian gold",
      "champagne gold"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 34,
          "max": 67
        },
        "letterSpacingEm": 0.02,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#F8F5EE"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#0B0B0D",
          "paddingPx": 14,
          "radiusPx": 10,
          "opacity": 0.88
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#D4AF37",
          "scale": 1.05,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 240,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 180,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#E5C158",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "BLACK_GOLD",
      "animation": "karaoke",
      "fontFamily": "Playfair Display",
      "fontWeight": 700,
      "fontSizePx": 48,
      "textColor": "#F8F5EE",
      "highlightColor": "#D4AF37",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#0B0B0DE0",
        "paddingPx": 14,
        "radiusPx": 10
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 240
      },
      "exit": {
        "type": "fade",
        "durationMs": 180
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.88,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 34,
            "max": 67
          },
          "letterSpacingEm": 0.02,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#F8F5EE"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#0B0B0D",
            "paddingPx": 14,
            "radiusPx": 10,
            "opacity": 0.88
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#D4AF37",
            "scale": 1.05,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 240,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 180,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#E5C158",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "IVORY_NAVY",
    "name": "Ivory & Navy",
    "description": "Deep navy ink inside a warm ivory pill with crisp cobalt active-word emphasis.",
    "bestFor": [
      "business",
      "consulting",
      "education",
      "minimal",
      "founder"
    ],
    "mood": "clean",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "ivory navy",
      "cream navy",
      "paper pill",
      "light editorial"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 44,
        "sizeRangePx": {
          "min": 31,
          "max": 62
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#0F1E3A"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#F7F3EA",
          "paddingPx": 14,
          "radiusPx": 18,
          "opacity": 0.96
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#1D4ED8",
          "scale": 1.04,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 140,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#1D4ED8",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "IVORY_NAVY",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 44,
      "textColor": "#0F1E3A",
      "highlightColor": "#1D4ED8",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#F7F3EAF5",
        "paddingPx": 14,
        "radiusPx": 18
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 200
      },
      "exit": {
        "type": "fade",
        "durationMs": 140
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.96,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 44,
          "sizeRangePx": {
            "min": 31,
            "max": 62
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#0F1E3A"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#F7F3EA",
            "paddingPx": 14,
            "radiusPx": 18,
            "opacity": 0.96
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#1D4ED8",
            "scale": 1.04,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 140,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#1D4ED8",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "MINT_PLUM",
    "name": "Mint & Plum",
    "description": "Rich plum typography on a clean soft-mint pill for bright lifestyle and explainer reels.",
    "bestFor": [
      "wellness",
      "skincare",
      "lifestyle",
      "tutorial",
      "product",
      "clean"
    ],
    "mood": "clean",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "mint plum",
      "mint pill",
      "pastel clean",
      "soft mint"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Outfit",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 44,
        "sizeRangePx": {
          "min": 31,
          "max": 62
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#3B1D3F"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#D9F7EC",
          "paddingPx": 14,
          "radiusPx": 20,
          "opacity": 0.94
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#0F766E",
          "scale": 1.06,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 170,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#0F766E",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "MINT_PLUM",
      "animation": "word_pop",
      "fontFamily": "Outfit",
      "fontWeight": 700,
      "fontSizePx": 44,
      "textColor": "#3B1D3F",
      "highlightColor": "#0F766E",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#D9F7ECF0",
        "paddingPx": 14,
        "radiusPx": 20
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 170
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.94,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Outfit",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 44,
          "sizeRangePx": {
            "min": 31,
            "max": 62
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#3B1D3F"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#D9F7EC",
            "paddingPx": 14,
            "radiusPx": 20,
            "opacity": 0.94
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#0F766E",
            "scale": 1.06,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 170,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#0F766E",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "TELEGRAM_CLEAN",
    "name": "Messenger Clean",
    "description": "Clean rounded message bubble with crisp white sans type and zero visual clutter.",
    "bestFor": [
      "talking head",
      "tips",
      "updates",
      "vlog",
      "minimal",
      "explainer"
    ],
    "mood": "calm",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "messenger clean",
      "chat bubble",
      "clean bubble",
      "telegram clean"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 600,
        "sizePx": 42,
        "sizeRangePx": {
          "min": 29,
          "max": 59
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#1F2937",
          "paddingPx": 14,
          "radiusPx": 22,
          "opacity": 0.78
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#38BDF8",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 140,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 120,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 5,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "TELEGRAM_CLEAN",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 600,
      "fontSizePx": 42,
      "textColor": "#FFFFFF",
      "highlightColor": "#38BDF8",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#1F2937C7",
        "paddingPx": 14,
        "radiusPx": 22
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 140
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.78,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 600,
          "sizePx": 42,
          "sizeRangePx": {
            "min": 29,
            "max": 59
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#1F2937",
            "paddingPx": 14,
            "radiusPx": 22,
            "opacity": 0.78
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#38BDF8",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 140,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 120,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 5,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "LUXURY_GOLD",
    "name": "Luxury Serif",
    "description": "High-fashion tracked serif capitals with soft gold emphasis and slow fade motion.",
    "bestFor": [
      "fashion",
      "architecture",
      "luxury",
      "hospitality",
      "real estate",
      "brand"
    ],
    "mood": "luxury",
    "energy": 1,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "luxury gold",
      "luxury serif",
      "editorial gold",
      "gold serif"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 600,
        "sizePx": 46,
        "sizeRangePx": {
          "min": 32,
          "max": 64
        },
        "letterSpacingEm": 0.08,
        "lineHeight": 1.15,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFDF7"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 10,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.65,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#E6C767",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 320,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 220,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 220,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "LUXURY_GOLD",
      "animation": "karaoke",
      "fontFamily": "Playfair Display",
      "fontWeight": 600,
      "fontSizePx": 46,
      "textColor": "#FFFDF7",
      "highlightColor": "#E6C767",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 320
      },
      "exit": {
        "type": "fade",
        "durationMs": 220
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 600,
          "sizePx": 46,
          "sizeRangePx": {
            "min": 32,
            "max": 64
          },
          "letterSpacingEm": 0.08,
          "lineHeight": 1.15,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFDF7"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 10,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.65,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#E6C767",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 320,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 220,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 220,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "SOFT_GLASS",
    "name": "Soft Glass",
    "description": "Airy translucent dark glass capsule with subtle lift and pure white typography.",
    "bestFor": [
      "minimal",
      "tech",
      "product",
      "founder",
      "saas",
      "calm"
    ],
    "mood": "calm",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "soft glass",
      "frosted minimal",
      "airy glass",
      "clean capsule"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Space Grotesk",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 600,
        "sizePx": 44,
        "sizeRangePx": {
          "min": 31,
          "max": 62
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#F8FAFC"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 4,
          "blurPx": 12,
          "color": "#00000055"
        },
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#0F172A",
          "paddingPx": 14,
          "radiusPx": 24,
          "opacity": 0.45
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1.04,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 220,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#F7C204",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "SOFT_GLASS",
      "animation": "word_pop",
      "fontFamily": "Space Grotesk",
      "fontWeight": 600,
      "fontSizePx": 44,
      "textColor": "#F8FAFC",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": {
        "color": "#0F172A73",
        "paddingPx": 14,
        "radiusPx": 24
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 220
      },
      "exit": {
        "type": "fade",
        "durationMs": 160
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.45,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Space Grotesk",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 600,
          "sizePx": 44,
          "sizeRangePx": {
            "min": 31,
            "max": 62
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#F8FAFC"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 4,
            "blurPx": 12,
            "color": "#00000055"
          },
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#0F172A",
            "paddingPx": 14,
            "radiusPx": 24,
            "opacity": 0.45
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1.04,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 220,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#F7C204",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "LETTER_ZOOM",
    "name": "Letter Zoom",
    "description": "Tight-tracked geometric sans that settles in from a crisp zoom punch.",
    "bestFor": [
      "hooks",
      "motivation",
      "fitness",
      "tech",
      "product launch"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "letter zoom",
      "zoom punch",
      "tight zoom",
      "scale settle"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Space Grotesk",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 60,
        "sizeRangePx": {
          "min": 42,
          "max": 84
        },
        "letterSpacingEm": -0.02,
        "lineHeight": 1.15,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#09090B",
            "widthPx": 4,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 5,
          "blurPx": 8,
          "color": "#00000099"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#A3E635",
          "scale": 1.12,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "scale-down-in",
          "durationMs": 220,
          "easing": {
            "type": "back",
            "overshoot": 1.15
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 110,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "center",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "shorts",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#A3E635",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "LETTER_ZOOM",
      "animation": "word_pop",
      "fontFamily": "Space Grotesk",
      "fontWeight": 800,
      "fontSizePx": 60,
      "textColor": "#FFFFFF",
      "highlightColor": "#A3E635",
      "strokeColor": "#09090B",
      "strokeWidthPx": 4,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.5,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 220
      },
      "exit": {
        "type": "fade",
        "durationMs": 110
      },
      "safeZone": "shorts",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Space Grotesk",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 60,
          "sizeRangePx": {
            "min": 42,
            "max": 84
          },
          "letterSpacingEm": -0.02,
          "lineHeight": 1.15,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#09090B",
              "widthPx": 4,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 5,
            "blurPx": 8,
            "color": "#00000099"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#A3E635",
            "scale": 1.12,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "scale-down-in",
            "durationMs": 220,
            "easing": {
              "type": "back",
              "overshoot": 1.15
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 110,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "center",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "shorts",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#A3E635",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "KINETIC_ANCHOR",
    "name": "Kinetic Anchor",
    "description": "Minimal crisp white captions with a growing accent underline anchored to the spoken word.",
    "bestFor": [
      "education",
      "founder",
      "storytelling",
      "tutorial",
      "podcast",
      "tech"
    ],
    "mood": "techy",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "kinetic anchor",
      "underline",
      "underline grow",
      "minimal underline"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 52,
        "sizeRangePx": {
          "min": 36,
          "max": 73
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 8,
          "color": "#000000B3"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#60A5FA",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "underline-grow",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#60A5FA",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "KINETIC_ANCHOR",
      "animation": "none",
      "fontFamily": "Inter",
      "fontWeight": 800,
      "fontSizePx": 52,
      "textColor": "#FFFFFF",
      "highlightColor": "#60A5FA",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 52,
          "sizeRangePx": {
            "min": 36,
            "max": 73
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 8,
            "color": "#000000B3"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#60A5FA",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "underline-grow",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#60A5FA",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DUAL_STACK",
    "name": "Dual Stack",
    "description": "High-contrast condensed display capitals with a sharp slate stroke and emerald spoken highlight.",
    "bestFor": [
      "sports",
      "finance",
      "business",
      "viral",
      "commentary",
      "hype"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "dual stack",
      "condensed stack",
      "tall bold",
      "emerald bold"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Bebas Neue",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 70,
        "sizeRangePx": {
          "min": 49,
          "max": 98
        },
        "letterSpacingEm": 0.03,
        "lineHeight": 0.98,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#F8FAFC"
        },
        "strokes": [
          {
            "color": "#0F172A",
            "widthPx": 5,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 5,
          "blurPx": 0,
          "color": "#0F172ACC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#34D399",
          "scale": 1.08,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 170,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "center",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 350,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FBBF24",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DUAL_STACK",
      "animation": "word_pop",
      "fontFamily": "Bebas Neue",
      "fontWeight": 700,
      "fontSizePx": 70,
      "textColor": "#F8FAFC",
      "highlightColor": "#34D399",
      "strokeColor": "#0F172A",
      "strokeWidthPx": 5,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.5,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 170
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Bebas Neue",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 70,
          "sizeRangePx": {
            "min": 49,
            "max": 98
          },
          "letterSpacingEm": 0.03,
          "lineHeight": 0.98,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#F8FAFC"
          },
          "strokes": [
            {
              "color": "#0F172A",
              "widthPx": 5,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 5,
            "blurPx": 0,
            "color": "#0F172ACC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#34D399",
            "scale": 1.08,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 170,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "center",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 350,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FBBF24",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_PUNCH",
    "name": "Punch Pop",
    "description": "Crisp uppercase white type with a bold offset shadow and punchy yellow active word.",
    "bestFor": [
      "shorts",
      "reels",
      "bold",
      "hooks",
      "viral"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "punch pop",
      "punch",
      "hard shadow pop",
      "offset shadow"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.05,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 4,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 7,
          "yPx": 4,
          "blurPx": 0,
          "color": "#000000"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.92,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFF00",
          "scale": 1.08,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 1,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FFFF00",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_PUNCH",
      "animation": "word_pop",
      "fontFamily": "Poppins",
      "fontWeight": 700,
      "fontSizePx": 56,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFF00",
      "strokeColor": "#000000",
      "strokeWidthPx": 4,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 1,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.05,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 4,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 7,
            "yPx": 4,
            "blurPx": 0,
            "color": "#000000"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.92,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFF00",
            "scale": 1.08,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 1,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FFFF00",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_CLEAN",
    "name": "Studio Clean",
    "description": "Minimal tracked uppercase sans with a subtle dark charcoal outline and crisp pop enter.",
    "bestFor": [
      "minimal",
      "clean",
      "business",
      "talking head",
      "explainer"
    ],
    "mood": "clean",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "studio clean",
      "outline minimal",
      "clean uppercase"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 34,
          "max": 67
        },
        "letterSpacingEm": 0.021,
        "lineHeight": 1.05,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#2C2C2C",
            "widthPx": 3,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 125,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 1,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFFFFF",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_CLEAN",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 48,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#2C2C2C",
      "strokeWidthPx": 3,
      "shadow": false,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 125
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 1,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 34,
            "max": 67
          },
          "letterSpacingEm": 0.021,
          "lineHeight": 1.05,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#2C2C2C",
              "widthPx": 3,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 125,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 1,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFFFFF",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_GOLDEN_TICKET",
    "name": "Gold Ticket",
    "description": "Editorial serif captions where the spoken word flips to dark ink inside a bright gold ticket card.",
    "bestFor": [
      "storytelling",
      "documentary",
      "luxury",
      "editorial",
      "brand"
    ],
    "mood": "luxury",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "gold ticket",
      "golden ticket",
      "gold box serif"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.12,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 1,
          "yPx": 1,
          "blurPx": 2,
          "color": "#00000080"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.92,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#000000",
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": {
            "color": "#FFD900",
            "paddingPx": 10,
            "radiusPx": 10
          },
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "blur-in",
          "durationMs": 125,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "box-slide",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFD900",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_GOLDEN_TICKET",
      "animation": "word_box",
      "fontFamily": "Playfair Display",
      "fontWeight": 700,
      "fontSizePx": 56,
      "textColor": "#FFFFFF",
      "highlightColor": "#000000",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 125
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.12,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 1,
            "yPx": 1,
            "blurPx": 2,
            "color": "#00000080"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.92,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#000000",
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": {
              "color": "#FFD900",
              "paddingPx": 10,
              "radiusPx": 10
            },
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "blur-in",
            "durationMs": 125,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "box-slide",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFD900",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_HIGH_ALERT",
    "name": "Neon Alert",
    "description": "High-visibility black ink inside a sharp electric-lime rectangular alert banner.",
    "bestFor": [
      "hooks",
      "gaming",
      "news",
      "bold",
      "viral",
      "hype"
    ],
    "mood": "hype",
    "energy": 5,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "neon alert",
      "high alert",
      "lime banner",
      "electric lime"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 42,
        "sizeRangePx": {
          "min": 29,
          "max": 59
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.12,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#000000"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#2CFF05",
          "paddingPx": 14,
          "radiusPx": 4,
          "opacity": 0.94
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.92,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#000000",
          "scale": 1.04,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#000000",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_HIGH_ALERT",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 42,
      "textColor": "#000000",
      "highlightColor": "#000000",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#2CFF05F0",
        "paddingPx": 14,
        "radiusPx": 4
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 150
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.94,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 42,
          "sizeRangePx": {
            "min": 29,
            "max": 59
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.12,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#000000"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#2CFF05",
            "paddingPx": 14,
            "radiusPx": 4,
            "opacity": 0.94
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.92,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#000000",
            "scale": 1.04,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#000000",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_MAIN_CHARACTER",
    "name": "Spotlight Gold",
    "description": "Warm golden editorial serif type with tight tracking for lyric, story, and highlight edits.",
    "bestFor": [
      "music",
      "storytelling",
      "fashion",
      "aesthetic",
      "luxury"
    ],
    "mood": "luxury",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "spotlight gold",
      "main character",
      "lyric gold",
      "gold serif minimal"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 500,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": -0.004,
        "lineHeight": 1.12,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFD606"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 8,
          "color": "#00000080"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFD606",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_MAIN_CHARACTER",
      "animation": "karaoke",
      "fontFamily": "Playfair Display",
      "fontWeight": 500,
      "fontSizePx": 56,
      "textColor": "#FFD606",
      "highlightColor": "#FFD606",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 500,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": -0.004,
          "lineHeight": 1.12,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFD606"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 8,
            "color": "#00000080"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFD606",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_SLIDE_WITH_ME",
    "name": "Mask Glide",
    "description": "Smooth mask-wiped white sans typography wrapped in a subtle warm amber outer glow.",
    "bestFor": [
      "minimal",
      "tech",
      "product",
      "explainer",
      "music"
    ],
    "mood": "techy",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "mask glide",
      "slide with me",
      "amber glow wipe",
      "wipe glow"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 52,
        "sizeRangePx": {
          "min": 36,
          "max": 73
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.12,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": {
          "radiusPx": 12,
          "color": "#FFF200",
          "strength": 0.55
        },
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.92,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "mask-wipe",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFF200",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_SLIDE_WITH_ME",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 52,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "glow": true,
      "enter": {
        "type": "fade",
        "durationMs": 160
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "glowRadiusPx": 12,
      "glowColor": "#FFF200",
      "glowStrength": 0.55,
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 52,
          "sizeRangePx": {
            "min": 36,
            "max": 73
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.12,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": {
            "radiusPx": 12,
            "color": "#FFF200",
            "strength": 0.55
          },
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.92,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "mask-wipe",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFF200",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_LOVE_STORY",
    "name": "Crimson Serif",
    "description": "Dramatic white-to-crimson serif gradient paired with a crisp deep wine drop shadow.",
    "bestFor": [
      "storytelling",
      "lifestyle",
      "fashion",
      "emotional",
      "cinematic"
    ],
    "mood": "cinematic",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "crimson serif",
      "love story",
      "rose gradient serif"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.12,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "gradient",
          "top": "#FFFFFF",
          "bottom": "#FD0053"
        },
        "strokes": [],
        "shadow": {
          "xPx": 2,
          "yPx": 2,
          "blurPx": 0,
          "color": "#380013"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FD0053",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_LOVE_STORY",
      "animation": "karaoke",
      "fontFamily": "Playfair Display",
      "fontWeight": 700,
      "fontSizePx": 56,
      "textColor": "#FFFFFF",
      "highlightColor": "#FD0053",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "gradient": {
        "top": "#FFFFFF",
        "bottom": "#FD0053"
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.12,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "gradient",
            "top": "#FFFFFF",
            "bottom": "#FD0053"
          },
          "strokes": [],
          "shadow": {
            "xPx": 2,
            "yPx": 2,
            "blurPx": 0,
            "color": "#380013"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FD0053",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_VINTAGE",
    "name": "Vintage Tape",
    "description": "Retro broadcast yellow subtitles with a thin black outline and soft film shadow.",
    "bestFor": [
      "cinematic",
      "documentary",
      "retro",
      "travel",
      "storytelling"
    ],
    "mood": "cinematic",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "vintage tape",
      "vintage",
      "retro yellow",
      "classic yellow"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 34,
          "max": 67
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.05,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFF52"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 2,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 4,
          "yPx": 4,
          "blurPx": 4,
          "color": "#000000"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": null,
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 1,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFFF52",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_VINTAGE",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 48,
      "textColor": "#FFFF52",
      "highlightColor": "#FFFF52",
      "strokeColor": "#000000",
      "strokeWidthPx": 2,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 1,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 34,
            "max": 67
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.05,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFF52"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 2,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 4,
            "yPx": 4,
            "blurPx": 4,
            "color": "#000000"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": null,
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 1,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFFF52",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CC_BANGER",
    "name": "Comic Impact",
    "description": "Extra-large heavy-stroked display capitals with bright yellow active-word pops.",
    "bestFor": [
      "viral",
      "hype",
      "vlog",
      "sports",
      "challenge",
      "hooks"
    ],
    "mood": "hype",
    "energy": 5,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "comic impact",
      "banger",
      "thick outline",
      "heavy stroke"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Anton",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 72,
        "sizeRangePx": {
          "min": 50,
          "max": 101
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.05,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 7,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.92,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFF00",
          "scale": 1.08,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 110,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 1,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FFFF00",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CC_BANGER",
      "animation": "word_pop",
      "fontFamily": "Anton",
      "fontWeight": 700,
      "fontSizePx": 72,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFF00",
      "strokeColor": "#000000",
      "strokeWidthPx": 7,
      "shadow": false,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 110
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 1,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Anton",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 72,
          "sizeRangePx": {
            "min": 50,
            "max": 101
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.05,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 7,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.92,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFF00",
            "scale": 1.08,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 110,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 1,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FFFF00",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "FOUNDER_PUNCH",
    "name": "Founder Punch",
    "description": "Crisp white bold display with emerald active-word highlight pill for business reels.",
    "bestFor": [
      "business",
      "startup",
      "tips",
      "coaching",
      "linkedin",
      "reels"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "founder punch",
      "emerald pill",
      "startup bold"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 58,
        "sizeRangePx": {
          "min": 41,
          "max": 81
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.12,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 10,
          "color": "#00000099"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.9,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#052E16",
          "scale": 1.06,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": {
            "color": "#34D399",
            "paddingPx": 10,
            "radiusPx": 10
          },
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": "#052E16",
          "scale": 1.06,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": {
            "color": "#34D399",
            "paddingPx": 10,
            "radiusPx": 10
          },
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "spring-pop",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "box-slide",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 320,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#34D399",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "FOUNDER_PUNCH",
      "animation": "word_box",
      "fontFamily": "Poppins",
      "fontWeight": 800,
      "fontSizePx": 58,
      "textColor": "#FFFFFF",
      "highlightColor": "#052E16",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 160
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 58,
          "sizeRangePx": {
            "min": 41,
            "max": 81
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.12,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 10,
            "color": "#00000099"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.9,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#052E16",
            "scale": 1.06,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": {
              "color": "#34D399",
              "paddingPx": 10,
              "radiusPx": 10
            },
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": "#052E16",
            "scale": 1.06,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": {
              "color": "#34D399",
              "paddingPx": 10,
              "radiusPx": 10
            },
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "spring-pop",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "box-slide",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 320,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#34D399",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "MUMBAI_STUDIO",
    "name": "Mumbai Studio",
    "description": "Warm cream captions with saffron underline sweep tailored for Hinglish & creator stories.",
    "bestFor": [
      "hindi",
      "hinglish",
      "indian",
      "creator",
      "story",
      "talking"
    ],
    "mood": "bold",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "mumbai studio",
      "saffron underline",
      "desi studio"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Montserrat",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFBEB"
        },
        "strokes": [
          {
            "color": "#1C1917",
            "widthPx": 3,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.85,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FB923C",
          "scale": 1.06,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "underline-grow",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 320,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#F97316",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "MUMBAI_STUDIO",
      "animation": "none",
      "fontFamily": "Montserrat",
      "fontWeight": 800,
      "fontSizePx": 56,
      "textColor": "#FFFBEB",
      "highlightColor": "#FB923C",
      "strokeColor": "#1C1917",
      "strokeWidthPx": 3,
      "shadow": false,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Montserrat",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFBEB"
          },
          "strokes": [
            {
              "color": "#1C1917",
              "widthPx": 3,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.85,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FB923C",
            "scale": 1.06,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "underline-grow",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 320,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#F97316",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DECCAN_GLOW",
    "name": "Deccan Glow",
    "description": "Electric cyan glow over clean white sans for tech, AI, and coding creators.",
    "bestFor": [
      "tech",
      "ai",
      "coding",
      "science",
      "tutorials",
      "glow"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "deccan glow",
      "cyan glow",
      "ai neon"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 56,
        "sizeRangePx": {
          "min": 39,
          "max": 78
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.14,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#F8FAFC"
        },
        "strokes": [
          {
            "color": "#020617",
            "widthPx": 2,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": {
          "radiusPx": 18,
          "color": "#06B6D4",
          "strength": 0.65
        },
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.88,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#22D3EE",
          "scale": 1.08,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "blur-in",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 320,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#67E8F9",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DECCAN_GLOW",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 800,
      "fontSizePx": 56,
      "textColor": "#F8FAFC",
      "highlightColor": "#22D3EE",
      "strokeColor": "#020617",
      "strokeWidthPx": 2,
      "shadow": false,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "glow": true,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "glowRadiusPx": 18,
      "glowColor": "#06B6D4",
      "glowStrength": 0.65,
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 56,
          "sizeRangePx": {
            "min": 39,
            "max": 78
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.14,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#F8FAFC"
          },
          "strokes": [
            {
              "color": "#020617",
              "widthPx": 2,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": {
            "radiusPx": 18,
            "color": "#06B6D4",
            "strength": 0.65
          },
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.88,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#22D3EE",
            "scale": 1.08,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "blur-in",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 320,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#67E8F9",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DELHI_EDITORIAL",
    "name": "Delhi Editorial",
    "description": "Refined editorial serif with warm champagne emphasis for calm commentary.",
    "bestFor": [
      "editorial",
      "luxury",
      "storytelling",
      "documentary",
      "essay",
      "calm"
    ],
    "mood": "calm",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "delhi editorial",
      "editorial serif",
      "champagne serif"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Playfair Display",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 50,
        "sizeRangePx": {
          "min": 35,
          "max": 70
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.2,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 12,
          "color": "#000000CC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.84,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FDE68A",
          "scale": 1.02,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 220,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 5,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 420,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#F59E0B",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DELHI_EDITORIAL",
      "animation": "karaoke",
      "fontFamily": "Playfair Display",
      "fontWeight": 700,
      "fontSizePx": 50,
      "textColor": "#FFFFFF",
      "highlightColor": "#FDE68A",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 220
      },
      "exit": {
        "type": "fade",
        "durationMs": 180
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Playfair Display",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 50,
          "sizeRangePx": {
            "min": 35,
            "max": 70
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.2,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 12,
            "color": "#000000CC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.84,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FDE68A",
            "scale": 1.02,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 220,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 5,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 420,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#F59E0B",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "ZERO_GRAVITY",
    "name": "Zero Gravity",
    "description": "Airy wide-tracked minimal captions with gentle fade motion for cinematic calm reels.",
    "bestFor": [
      "minimal",
      "clean",
      "calm",
      "aesthetic",
      "travel",
      "lifestyle"
    ],
    "mood": "calm",
    "energy": 1,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "zero gravity",
      "airy minimal",
      "floating clean"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 600,
        "sizePx": 44,
        "sizeRangePx": {
          "min": 31,
          "max": 62
        },
        "letterSpacingEm": 0.06,
        "lineHeight": 1.22,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 2,
          "blurPx": 14,
          "color": "#000000AA"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.72,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1.03,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "blur-in",
          "durationMs": 260,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 220,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 150,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "center",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 400,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFFFFF",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "ZERO_GRAVITY",
      "animation": "none",
      "fontFamily": "Inter",
      "fontWeight": 600,
      "fontSizePx": 44,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.5,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 260
      },
      "exit": {
        "type": "fade",
        "durationMs": 220
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 600,
          "sizePx": 44,
          "sizeRangePx": {
            "min": 31,
            "max": 62
          },
          "letterSpacingEm": 0.06,
          "lineHeight": 1.22,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 2,
            "blurPx": 14,
            "color": "#000000AA"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.72,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1.03,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "blur-in",
            "durationMs": 260,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 220,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 150,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "center",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 400,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFFFFF",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "RETRO_PIXEL",
    "name": "Retro Pixel",
    "description": "High-contrast blocky arcade uppercase with electric lime spoken-word flash.",
    "bestFor": [
      "gaming",
      "viral",
      "hype",
      "tech",
      "challenge",
      "meme"
    ],
    "mood": "hype",
    "energy": 5,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "retro pixel",
      "arcade",
      "pixelated",
      "8bit"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Archivo Black",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 900,
        "sizePx": 54,
        "sizeRangePx": {
          "min": 38,
          "max": 76
        },
        "letterSpacingEm": 0.05,
        "lineHeight": 1.1,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 6,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 8,
          "radiusPx": 0,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.9,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#A3E635",
          "scale": 1.1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 90,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 90,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "bounce",
          "durationMs": 120,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 1,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 2,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 260,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#A3E635",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "RETRO_PIXEL",
      "animation": "word_pop",
      "fontFamily": "Archivo Black",
      "fontWeight": 900,
      "fontSizePx": 54,
      "textColor": "#FFFFFF",
      "highlightColor": "#A3E635",
      "strokeColor": "#000000",
      "strokeWidthPx": 6,
      "shadow": false,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 90
      },
      "exit": {
        "type": "fade",
        "durationMs": 90
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 1,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Archivo Black",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 900,
          "sizePx": 54,
          "sizeRangePx": {
            "min": 38,
            "max": 76
          },
          "letterSpacingEm": 0.05,
          "lineHeight": 1.1,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 6,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 8,
            "radiusPx": 0,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.9,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#A3E635",
            "scale": 1.1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 90,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 90,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "bounce",
            "durationMs": 120,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 1,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 2,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 260,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#A3E635",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "LIQUID_GLASS",
    "name": "Liquid Glass",
    "description": "Translucent frosted glass capsule with crisp white typography and ice-blue highlight.",
    "bestFor": [
      "clean",
      "minimal",
      "luxury",
      "tech",
      "podcast",
      "modern"
    ],
    "mood": "calm",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "liquid glass",
      "frosted glass",
      "glass capsule"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 48,
        "sizeRangePx": {
          "min": 34,
          "max": 67
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.18,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#FFFFFF24",
          "paddingPx": 16,
          "radiusPx": 24,
          "opacity": 0.92
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.78,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#BAE6FD",
          "scale": 1.04,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "blur-in",
          "durationMs": 190,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 360,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#7DD3FC",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "LIQUID_GLASS",
      "animation": "karaoke",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 48,
      "textColor": "#FFFFFF",
      "highlightColor": "#BAE6FD",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#FFFFFFEB",
        "paddingPx": 16,
        "radiusPx": 24
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 190
      },
      "exit": {
        "type": "fade",
        "durationMs": 150
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.92,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 48,
          "sizeRangePx": {
            "min": 34,
            "max": 67
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.18,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#FFFFFF24",
            "paddingPx": 16,
            "radiusPx": 24,
            "opacity": 0.92
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.78,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#BAE6FD",
            "scale": 1.04,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "blur-in",
            "durationMs": 190,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 360,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#7DD3FC",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "UNDERLINE_SLIDE",
    "name": "Underline Slide",
    "description": "Sharp bold sans with a kinetic electric-blue underline racing under every active word.",
    "bestFor": [
      "podcast",
      "education",
      "tips",
      "explainer",
      "talking",
      "clean"
    ],
    "mood": "bold",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "underline slide",
      "blue underline",
      "creator clean"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 54,
        "sizeRangePx": {
          "min": 38,
          "max": 76
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.16,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 8,
          "color": "#000000CC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.85,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#60A5FA",
          "scale": 1.05,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 110,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "underline-grow",
          "durationMs": 130,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 320,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#3B82F6",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "UNDERLINE_SLIDE",
      "animation": "none",
      "fontFamily": "Poppins",
      "fontWeight": 800,
      "fontSizePx": 54,
      "textColor": "#FFFFFF",
      "highlightColor": "#60A5FA",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 150
      },
      "exit": {
        "type": "fade",
        "durationMs": 110
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 54,
          "sizeRangePx": {
            "min": 38,
            "max": 76
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.16,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 8,
            "color": "#000000CC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.85,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#60A5FA",
            "scale": 1.05,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 110,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "underline-grow",
            "durationMs": 130,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 320,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#3B82F6",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DOUBLE_ECHO",
    "name": "Double Echo",
    "description": "Punchy stacked shadow + golden-yellow active word bounce designed for retention hooks.",
    "bestFor": [
      "viral",
      "hooks",
      "hype",
      "sports",
      "challenge",
      "reels"
    ],
    "mood": "hype",
    "energy": 5,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "double echo",
      "hook yellow",
      "bold echo"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Anton",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 66,
        "sizeRangePx": {
          "min": 46,
          "max": 92
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.06,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 6,
            "join": "round"
          },
          {
            "color": "#DC2626",
            "widthPx": 2,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 4,
          "yPx": 5,
          "blurPx": 0,
          "color": "#000000CC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.94,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FACC15",
          "scale": 1.12,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "spring-pop",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 100,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "center",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 280,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FACC15",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DOUBLE_ECHO",
      "animation": "word_pop",
      "fontFamily": "Anton",
      "fontWeight": 700,
      "fontSizePx": 66,
      "textColor": "#FFFFFF",
      "highlightColor": "#FACC15",
      "strokeColor": "#000000",
      "strokeWidthPx": 6,
      "shadow": true,
      "background": null,
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.5,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 120
      },
      "exit": {
        "type": "fade",
        "durationMs": 100
      },
      "stroke2Color": "#DC2626",
      "stroke2WidthPx": 2,
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Anton",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 66,
          "sizeRangePx": {
            "min": 46,
            "max": 92
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.06,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 6,
              "join": "round"
            },
            {
              "color": "#DC2626",
              "widthPx": 2,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 4,
            "yPx": 5,
            "blurPx": 0,
            "color": "#000000CC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.94,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FACC15",
            "scale": 1.12,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "spring-pop",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 100,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "center",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 280,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FACC15",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "MINIMAL_WHISPER",
    "name": "Minimal Whisper",
    "description": "Quiet, razor-clean lower-third captions with soft opacity hierarchy for pro interviews.",
    "bestFor": [
      "minimal",
      "clean",
      "interview",
      "podcast",
      "calm",
      "youtube"
    ],
    "mood": "calm",
    "energy": 1,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "minimal whisper",
      "quiet subtitle",
      "soft minimal"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 500,
        "sizePx": 42,
        "sizeRangePx": {
          "min": 29,
          "max": 59
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.24,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": {
          "xPx": 0,
          "yPx": 2,
          "blurPx": 8,
          "color": "#000000BB"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.65,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 120,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "tiktok",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "line",
        "maxWords": 6,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 420,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FFFFFF",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "MINIMAL_WHISPER",
      "animation": "none",
      "fontFamily": "Inter",
      "fontWeight": 500,
      "fontSizePx": 42,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 160
      },
      "safeZone": "tiktok",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 500,
          "sizePx": 42,
          "sizeRangePx": {
            "min": 29,
            "max": 59
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.24,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": {
            "xPx": 0,
            "yPx": 2,
            "blurPx": 8,
            "color": "#000000BB"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.65,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 120,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "tiktok",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "line",
          "maxWords": 6,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 420,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FFFFFF",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "CINEMA_BAR",
    "name": "Cinema Bar",
    "description": "Solid matte-black strip with tight white lowercase/upper cinema captions.",
    "bestFor": [
      "cinematic",
      "film",
      "story",
      "documentary",
      "editorial",
      "clean"
    ],
    "mood": "calm",
    "energy": 2,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "cinema bar",
      "black strip",
      "film bar"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Archivo Black",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 46,
        "sizeRangePx": {
          "min": 32,
          "max": 64
        },
        "letterSpacingEm": 0.02,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "line",
          "color": "#000000",
          "paddingPx": 14,
          "radiusPx": 4,
          "opacity": 0.96
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.88,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "mask-wipe",
          "durationMs": 180,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "none",
          "durationMs": 100,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 360,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "none",
        "colors": {
          "emphasis": "#FACC15",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "CINEMA_BAR",
      "animation": "none",
      "fontFamily": "Archivo Black",
      "fontWeight": 800,
      "fontSizePx": 46,
      "textColor": "#FFFFFF",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#000000F5",
        "paddingPx": 14,
        "radiusPx": 4
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "fade",
        "durationMs": 180
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "line",
      "backgroundOpacity": 0.96,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Archivo Black",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 46,
          "sizeRangePx": {
            "min": 32,
            "max": 64
          },
          "letterSpacingEm": 0.02,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "line",
            "color": "#000000",
            "paddingPx": 14,
            "radiusPx": 4,
            "opacity": 0.96
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.88,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "mask-wipe",
            "durationMs": 180,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "none",
            "durationMs": 100,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 360,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "none",
          "colors": {
            "emphasis": "#FACC15",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DESI_DEVANAGARI",
    "name": "Desi Devanagari",
    "description": "Generous line-height & bold contrast engineered for Hindi, Marathi, and Hinglish matras.",
    "bestFor": [
      "hindi",
      "hinglish",
      "indian",
      "desi",
      "marathi",
      "talking"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "desi devanagari",
      "hindi bold",
      "marathi bold"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 54,
        "sizeRangePx": {
          "min": 38,
          "max": 76
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.28,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [
          {
            "color": "#0F172A",
            "widthPx": 4,
            "join": "round"
          }
        ],
        "shadow": {
          "xPx": 0,
          "yPx": 3,
          "blurPx": 8,
          "color": "#000000CC"
        },
        "glow": null,
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.9,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FDE047",
          "scale": 1.07,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "pop",
          "durationMs": 140,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#FACC15",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DESI_DEVANAGARI",
      "animation": "word_pop",
      "fontFamily": "Poppins",
      "fontWeight": 800,
      "fontSizePx": 54,
      "textColor": "#FFFFFF",
      "highlightColor": "#FDE047",
      "strokeColor": "#0F172A",
      "strokeWidthPx": 4,
      "shadow": true,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 140
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 54,
          "sizeRangePx": {
            "min": 38,
            "max": 76
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.28,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [
            {
              "color": "#0F172A",
              "widthPx": 4,
              "join": "round"
            }
          ],
          "shadow": {
            "xPx": 0,
            "yPx": 3,
            "blurPx": 8,
            "color": "#000000CC"
          },
          "glow": null,
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.9,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FDE047",
            "scale": 1.07,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "pop",
            "durationMs": 140,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#FACC15",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "SOUTHERN_BOLD",
    "name": "Southern Bold",
    "description": "Tall ascender-safe layout for Telugu, Tamil, Kannada, Malayalam & Tenglish creators.",
    "bestFor": [
      "telugu",
      "tamil",
      "indian",
      "desi",
      "tenglish",
      "regional"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "southern bold",
      "tenglish bold",
      "telugu bold",
      "tamil bold"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 52,
        "sizeRangePx": {
          "min": 36,
          "max": 73
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.32,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFFFF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#09090BD9",
          "paddingPx": 14,
          "radiusPx": 14,
          "opacity": 0.92
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.85,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#38BDF8",
          "scale": 1.05,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "slide-up",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 320,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#38BDF8",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "SOUTHERN_BOLD",
      "animation": "karaoke",
      "fontFamily": "Poppins",
      "fontWeight": 800,
      "fontSizePx": 52,
      "textColor": "#FFFFFF",
      "highlightColor": "#38BDF8",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#09090BEB",
        "paddingPx": 14,
        "radiusPx": 14
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "slide_up",
        "durationMs": 160
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 0.92,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 52,
          "sizeRangePx": {
            "min": 36,
            "max": 73
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.32,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFFFF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#09090BD9",
            "paddingPx": 14,
            "radiusPx": 14,
            "opacity": 0.92
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.85,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#38BDF8",
            "scale": 1.05,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "slide-up",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 320,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#38BDF8",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "SCRIBBLE_MONO",
    "name": "Scribble Mono",
    "description": "Snappy typewriter cadence with violet active pops for dev logs and candid stories.",
    "bestFor": [
      "story",
      "podcast",
      "tech",
      "clean",
      "education",
      "notes"
    ],
    "mood": "playful",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "scribble mono",
      "typewriter violet",
      "dev notes"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Inter",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 700,
        "sizePx": 46,
        "sizeRangePx": {
          "min": 32,
          "max": 64
        },
        "letterSpacingEm": 0.03,
        "lineHeight": 1.2,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#F5F3FF"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "word",
          "color": "#1E1B4BCC",
          "paddingPx": 8,
          "radiusPx": 8,
          "opacity": 0.9
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.82,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FFFFFF",
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": {
            "color": "#7C3AED",
            "paddingPx": 8,
            "radiusPx": 8
          },
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "typewriter",
          "durationMs": 220,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 120,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "box-slide",
          "durationMs": 140,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 340,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#C4B5FD",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "SCRIBBLE_MONO",
      "animation": "word_box",
      "fontFamily": "Inter",
      "fontWeight": 700,
      "fontSizePx": 46,
      "textColor": "#F5F3FF",
      "highlightColor": "#FFFFFF",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#1E1B4BE6",
        "paddingPx": 8,
        "radiusPx": 8
      },
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "typewriter",
        "durationMs": 220
      },
      "exit": {
        "type": "fade",
        "durationMs": 120
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "word",
      "backgroundOpacity": 0.9,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Inter",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 700,
          "sizePx": 46,
          "sizeRangePx": {
            "min": 32,
            "max": 64
          },
          "letterSpacingEm": 0.03,
          "lineHeight": 1.2,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#F5F3FF"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "word",
            "color": "#1E1B4BCC",
            "paddingPx": 8,
            "radiusPx": 8,
            "opacity": 0.9
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.82,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FFFFFF",
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": {
              "color": "#7C3AED",
              "paddingPx": 8,
              "radiusPx": 8
            },
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "typewriter",
            "durationMs": 220,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 120,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "box-slide",
            "durationMs": 140,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 340,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#C4B5FD",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "DEEP_GLOW",
    "name": "Deep Glow",
    "description": "Warm amber-gold halo over obsidian outline built for luxury, finance & keynotes.",
    "bestFor": [
      "luxury",
      "fashion",
      "editorial",
      "finance",
      "keynote",
      "glow"
    ],
    "mood": "luxury",
    "energy": 3,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "deep glow",
      "gold halo",
      "amber glow"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Montserrat",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 54,
        "sizeRangePx": {
          "min": 38,
          "max": 76
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.15,
        "case": "none"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#FFFBEB"
        },
        "strokes": [
          {
            "color": "#000000",
            "widthPx": 2,
            "join": "round"
          }
        ],
        "shadow": null,
        "glow": {
          "radiusPx": 22,
          "color": "#F59E0B",
          "strength": 0.7
        },
        "background": {
          "mode": "none",
          "color": "#000000",
          "paddingPx": 12,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.86,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#FBBF24",
          "scale": 1.06,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "fade",
          "durationMs": 200,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 160,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "color-sweep",
          "durationMs": 160,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 4,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 340,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#F59E0B",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "DEEP_GLOW",
      "animation": "karaoke",
      "fontFamily": "Montserrat",
      "fontWeight": 800,
      "fontSizePx": 54,
      "textColor": "#FFFBEB",
      "highlightColor": "#FBBF24",
      "strokeColor": "#000000",
      "strokeWidthPx": 2,
      "shadow": false,
      "background": null,
      "uppercase": false,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "glow": true,
      "enter": {
        "type": "fade",
        "durationMs": 200
      },
      "exit": {
        "type": "fade",
        "durationMs": 160
      },
      "glowRadiusPx": 22,
      "glowColor": "#F59E0B",
      "glowStrength": 0.7,
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "none",
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Montserrat",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 54,
          "sizeRangePx": {
            "min": 38,
            "max": 76
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.15,
          "case": "none"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#FFFBEB"
          },
          "strokes": [
            {
              "color": "#000000",
              "widthPx": 2,
              "join": "round"
            }
          ],
          "shadow": null,
          "glow": {
            "radiusPx": 22,
            "color": "#F59E0B",
            "strength": 0.7
          },
          "background": {
            "mode": "none",
            "color": "#000000",
            "paddingPx": 12,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.86,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#FBBF24",
            "scale": 1.06,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "fade",
            "durationMs": 200,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 160,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "color-sweep",
            "durationMs": 160,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 4,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 340,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#F59E0B",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  },
  {
    "id": "BLACK_PUNCH",
    "name": "Black Punch",
    "description": "Razor-sharp black ink on pure white capsule card for ultra-readable scroll stoppers.",
    "bestFor": [
      "viral",
      "minimal",
      "clean",
      "business",
      "hooks",
      "bold"
    ],
    "mood": "bold",
    "energy": 4,
    "editable": [
      "colors",
      "sizePx",
      "position",
      "case",
      "maxWords",
      "motionIntensity"
    ],
    "legacyIds": [],
    "aliases": [
      "black punch",
      "white pill",
      "ink capsule"
    ],
    "styleV2": {
      "version": 2,
      "typography": {
        "fonts": {
          "latin": "Poppins",
          "devanagari": "Baloo 2",
          "arabic": "Cairo",
          "thai": "Kanit"
        },
        "weight": 800,
        "sizePx": 50,
        "sizeRangePx": {
          "min": 35,
          "max": 70
        },
        "letterSpacingEm": 0,
        "lineHeight": 1.12,
        "case": "upper"
      },
      "paint": {
        "fill": {
          "type": "solid",
          "color": "#09090B"
        },
        "strokes": [],
        "shadow": null,
        "glow": null,
        "background": {
          "mode": "pill",
          "color": "#FFFFFF",
          "paddingPx": 14,
          "radiusPx": 12,
          "opacity": 1
        }
      },
      "words": {
        "resting": {
          "color": null,
          "scale": 1,
          "opacity": 0.65,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "active": {
          "color": "#09090B",
          "scale": 1.06,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "spoken": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        },
        "emphasis": {
          "color": null,
          "scale": 1,
          "opacity": 1,
          "yOffsetPx": 0,
          "background": null,
          "blurPx": 0
        }
      },
      "motion": {
        "groupEnter": {
          "type": "scale-down-in",
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "groupExit": {
          "type": "fade",
          "durationMs": 100,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "wordEnter": {
          "type": "none",
          "staggerMs": 0,
          "durationMs": 150,
          "easing": {
            "type": "cubic",
            "mode": "out"
          }
        },
        "activeWord": {
          "type": "scale-spring",
          "durationMs": 130,
          "easing": {
            "type": "spring",
            "stiffness": 300,
            "damping": 18
          }
        },
        "intensity": 1
      },
      "layout": {
        "position": "lower-third",
        "x": 0.5,
        "y": 0.68,
        "maxWidthFraction": 0.86,
        "maxLines": 2,
        "align": "center",
        "safeZone": "reels",
        "faceAvoid": true
      },
      "grouping": {
        "mode": "phrase",
        "maxWords": 3,
        "maxCharsPerLine": null,
        "minDurationMs": 700,
        "maxDurationMs": 3000,
        "maxCharsPerSecond": null,
        "breakOnPunctuation": true,
        "pauseBreakMs": 300,
        "breakOnShotChange": true,
        "balance": "bottom-heavy"
      },
      "emphasis": {
        "policy": "auto-keyword",
        "colors": {
          "emphasis": "#2563EB",
          "positive": "#22C55E",
          "negative": "#EF4444"
        },
        "maxPerGroup": 1,
        "emoji": false
      },
      "editable": [
        "colors",
        "sizePx",
        "position",
        "case",
        "maxWords",
        "motionIntensity"
      ]
    },
    "legacyStyle": {
      "preset": "BLACK_PUNCH",
      "animation": "word_pop",
      "fontFamily": "Poppins",
      "fontWeight": 800,
      "fontSizePx": 50,
      "textColor": "#09090B",
      "highlightColor": "#09090B",
      "strokeColor": "#000000",
      "strokeWidthPx": 0,
      "shadow": false,
      "background": {
        "color": "#FFFFFFFF",
        "paddingPx": 14,
        "radiusPx": 12
      },
      "uppercase": true,
      "positionX": 0.5,
      "positionY": 0.72,
      "maxWidthFraction": 0.86,
      "enter": {
        "type": "pop",
        "durationMs": 150
      },
      "exit": {
        "type": "fade",
        "durationMs": 100
      },
      "safeZone": "reels",
      "faceAvoid": true,
      "maxLines": 2,
      "backgroundMode": "pill",
      "backgroundOpacity": 1,
      "styleV2": {
        "version": 2,
        "typography": {
          "fonts": {
            "latin": "Poppins",
            "devanagari": "Baloo 2",
            "arabic": "Cairo",
            "thai": "Kanit"
          },
          "weight": 800,
          "sizePx": 50,
          "sizeRangePx": {
            "min": 35,
            "max": 70
          },
          "letterSpacingEm": 0,
          "lineHeight": 1.12,
          "case": "upper"
        },
        "paint": {
          "fill": {
            "type": "solid",
            "color": "#09090B"
          },
          "strokes": [],
          "shadow": null,
          "glow": null,
          "background": {
            "mode": "pill",
            "color": "#FFFFFF",
            "paddingPx": 14,
            "radiusPx": 12,
            "opacity": 1
          }
        },
        "words": {
          "resting": {
            "color": null,
            "scale": 1,
            "opacity": 0.65,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "active": {
            "color": "#09090B",
            "scale": 1.06,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "spoken": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          },
          "emphasis": {
            "color": null,
            "scale": 1,
            "opacity": 1,
            "yOffsetPx": 0,
            "background": null,
            "blurPx": 0
          }
        },
        "motion": {
          "groupEnter": {
            "type": "scale-down-in",
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "groupExit": {
            "type": "fade",
            "durationMs": 100,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "wordEnter": {
            "type": "none",
            "staggerMs": 0,
            "durationMs": 150,
            "easing": {
              "type": "cubic",
              "mode": "out"
            }
          },
          "activeWord": {
            "type": "scale-spring",
            "durationMs": 130,
            "easing": {
              "type": "spring",
              "stiffness": 300,
              "damping": 18
            }
          },
          "intensity": 1
        },
        "layout": {
          "position": "lower-third",
          "x": 0.5,
          "y": 0.68,
          "maxWidthFraction": 0.86,
          "maxLines": 2,
          "align": "center",
          "safeZone": "reels",
          "faceAvoid": true
        },
        "grouping": {
          "mode": "phrase",
          "maxWords": 3,
          "maxCharsPerLine": null,
          "minDurationMs": 700,
          "maxDurationMs": 3000,
          "maxCharsPerSecond": null,
          "breakOnPunctuation": true,
          "pauseBreakMs": 300,
          "breakOnShotChange": true,
          "balance": "bottom-heavy"
        },
        "emphasis": {
          "policy": "auto-keyword",
          "colors": {
            "emphasis": "#2563EB",
            "positive": "#22C55E",
            "negative": "#EF4444"
          },
          "maxPerGroup": 1,
          "emoji": false
        },
        "editable": [
          "colors",
          "sizePx",
          "position",
          "case",
          "maxWords",
          "motionIntensity"
        ]
      }
    }
  }
];

export const LEGACY_CAPTION_TEMPLATE_MAP: Record<string, string> = {
  "MRBEAST_HYPE": "IMPACT_BOLD",
  "STREET_IMPACT": "IMPACT_BOLD",
  "BOLD_CENTER": "IMPACT_BOLD",
  "HORMOZI_BOUNCE": "SPOTLIGHT_WORD",
  "ONE_WORD_PUNCH": "SPOTLIGHT_WORD",
  "VOX_EXPLAINER": "KEYWORD_POP",
  "CINEMATIC_SUBTITLE": "CINEMA_SUBTITLE",
  "MINIMAL_SUBTITLE": "CINEMA_SUBTITLE",
  "DOCUMENTARY_LOWER": "FILM_LOWER_THIRD",
  "ALI_ABDAAL_CLEAN": "GLASS_PILL",
  "PASTEL_CREATOR": "GLASS_PILL",
  "VARUN_MAYYA_BOX": "WORD_BOX_SLIDE",
  "KARAOKE_FROSTED": "KARAOKE_SWEEP",
  "DAN_KOE_MINIMAL": "MINIMAL_CLEAN",
  "IMAN_GADZHI_LUXE": "LUXE_REVEAL",
  "GOLDEN_LUXURY": "LUXE_REVEAL",
  "CYBER_NEON": "NEON_NIGHT",
  "NEON_PULSE": "NEON_NIGHT",
  "NEON_PUNCH": "NEON_NIGHT",
  "EDITORIAL_SERIF": "DOCUMENTARY",
  "EDITORIAL_SUBTLE": "DOCUMENTARY",
  "MINIMAL_SERIF": "DOCUMENTARY",
  "NIGHT_RETRO": "TYPEWRITER_STORY",
  "RAJ_SHAMANI_BOLD": "PODCAST_DUO",
  "MUMBAI_BUBBLE": "BOLD_DESI",
  "DYNAMIC_DUO": "GRADIENT_EDGE",
  "MONOCHROME_BOLD": "BREAKING_NEWS"
};

export const CAPTION_STOP_WORD_LISTS: Record<string, string[]> = {"en":["a","an","the","and","or","but","so","if","then","than","that","this","these","those","to","of","in","on","at","by","for","with","from","as","into","onto","up","down","out","over","under","about","is","am","are","was","were","be","been","being","do","does","did","have","has","had","i","me","my","we","our","you","your","he","him","his","she","her","it","its","they","them","their","what","which","who","whom","when","where","why","how","not","no","yes","just","very","really","can","could","will","would","should","shall","may","might","must","also","too","there","here","like","um","uh","oh","okay","ok","yeah","gonna","wanna","got","get"],"hi":["का","की","के","को","से","में","पर","है","हैं","था","थी","थे","हो","होगा","और","या","भी","तो","ही","न","नहीं","यह","वह","ये","वो","इस","उस","एक","कि","जो","मैं","हम","तुम","आप","वे","क्या","कैसे","ka","ki","ke","ko","se","me","mein","par","pe","hai","hain","tha","thi","the","ho","aur","ya","bhi","to","toh","hi","na","nahi","yeh","ye","woh","wo","is","us","ek","jo","main","mai","hum","tum","aap","kya","kaise"],"es":["el","la","los","las","un","una","unos","unas","y","o","pero","que","de","del","a","al","en","con","por","para","es","son","era","fue","ser","estar","está","están","lo","le","les","se","mi","tu","su","nos","me","te","no","sí","si","muy","ya","como","cuando","donde","este","esta","eso","esto"]};

export const MONEY_EMPHASIS_WORDS = new Set([
  'dollar', 'dollars', 'million', 'millions', 'billion', 'billions', 'crore', 'crores',
  'lakh', 'lakhs', 'money', 'profit', 'profits', 'revenue', 'wealth', 'salary',
  'investment', 'invest', 'billionaire', 'millionaire', 'paisa', 'paise', 'rupee',
  'rupees', 'income', 'earning', 'earnings', 'sales', 'roas', 'roi', 'cash', 'price',
  'fayda', 'kamai', 'dabbu',
]);

export const WARNING_EMPHASIS_WORDS = new Set([
  'danger', 'dangerous', 'warning', 'mistake', 'mistakes', 'failure', 'fail', 'ruined',
  'illegal', 'banned', 'scam', 'trap', 'avoid', 'stop', 'never', 'wrong', 'loss',
  'galti', 'nuksan', 'khatra', 'ban', 'blocked',
]);

export const AUTO_EMOJI_MAP: Record<string, string> = {
  money: '💰', cash: '💵', profit: '📈', profits: '📈', revenue: '💰', salary: '💵',
  crore: '💰', crores: '💰', lakh: '💰', lakhs: '💰', million: '🚀', billion: '🚀',
  paisa: '💰', paise: '💰', kamai: '💰', growth: '📈', grow: '📈', scale: '🚀',
  viral: '🔥', fire: '🔥', insane: '🔥', crazy: '🤯', mind: '🧠', brain: '🧠',
  secret: '🤫', hack: '⚡', fast: '⚡', speed: '⚡', quick: '⚡', power: '💪',
  mistake: '⚠️', mistakes: '⚠️', warning: '⚠️', danger: '🚨', galti: '⚠️', stop: '🛑',
  banned: '🚫', ban: '🚫', illegal: '🚫', scam: '🚨', loss: '📉', nuksan: '📉',
  idea: '💡', tip: '💡', tips: '💡', trick: '✨', free: '🎁', gift: '🎁',
  time: '⏱️', minute: '⏱️', minutes: '⏱️', hour: '⏳', hours: '⏳', daily: '📅',
  win: '🏆', best: '🏆', top: '🔝', goal: '🎯', focus: '🎯', target: '🎯',
  love: '❤️', heart: '❤️', happy: '😊', smile: '😊', super: '🔥', bro: '👊',
  video: '🎬', reel: '🎬', reels: '🎬', camera: '📸', shoot: '🎥', edit: '✂️',
  ai: '🤖', app: '📱', phone: '📱', mobile: '📱', youtube: '▶️', instagram: '📸',
  check: '✅', done: '✅', right: '✅', easy: '✅', step: '👉', link: '🔗',
  book: '📚', learn: '📚', study: '📚', work: '💼', business: '💼', founder: '🚀',
  lock: '🔒', trust: '🤝', team: '👥', brand: '✨', fayda: '✅', khatra: '🚨',
};

export function resolveCaptionTemplate(idOrAlias?: string | null): SandboxCaptionTemplate {
  const raw = String(idOrAlias || '').trim();
  if (!raw) return CAPTION_TEMPLATES_52[0];
  const canonical = LEGACY_CAPTION_TEMPLATE_MAP[raw] || raw;
  const exact = CAPTION_TEMPLATES_52.find((t) => t.id === canonical);
  if (exact) return exact;
  const lower = canonical.toLowerCase();
  const byNameOrAlias = CAPTION_TEMPLATES_52.find(
    (t) =>
      t.id.toLowerCase() === lower ||
      t.name.toLowerCase() === lower ||
      t.aliases.some((a) => a === lower || lower.includes(a))
  );
  return byNameOrAlias || CAPTION_TEMPLATES_52[0];
}
