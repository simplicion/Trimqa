---
slug: visual-qa-and-contact-sheet
name: Visual QA Scoring, Cut Verification & Contact Sheets
category: visuals_seo
isBase: false
tags: qa, verify-final, qa-score, contact-sheet, board-sheet, script-check
---

# Visual QA, Cut Verification & Contact Sheets (`/usr/local/bin/`)
- `/usr/local/bin/qa-score score <video.mp4> <profile.json> <out_dir>`: Measures color/detail histograms, shot lengths, cuts/min, motion median, brightness arc, caption coverage, and silent audio hold.
- `/usr/local/bin/verify-final <video.mp4> <project_dir> <sheet.jpg>`: Verifies frame transitions match shot boundaries, checks caption switches and trailing audio silence, and outputs a labeled JPEG contact sheet.
- `/usr/local/bin/board-sheet` & `/usr/local/bin/script-check`: Generates labeled storyboard grids and verifies viral Shorts script word count & sentence rhythm.
