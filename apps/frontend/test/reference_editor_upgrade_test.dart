import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/core/native_engine/color_grade.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/features/studio/adjustment_presets_store.dart';
import 'package:social_studio_mobile/features/studio/doodle_canvas_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_tools.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('EditIrFilter fade black-lift round-trips and lifts blacks mathematically', () {
    final f = EditIrFilter(fade: 0.5);
    final back = EditIrFilter.fromJson(f.toJson());
    expect(back.fade, closeTo(0.5, 1e-9));
    expect(f.isNeutral, isFalse);
    expect(EditIrFilter().toJson().containsKey('fade'), isFalse);
    expect(EditIrFilter.fromJson({'fade': 2.5}).fade, 1.0);

    final a = gradeAffine(EditIrFilter(fade: 1.0));
    // Pure black [0, 0, 0] lifts to [0.18, 0.18, 0.18]
    expect(a[3], closeTo(0.18, 1e-9));
    expect(a[7], closeTo(0.18, 1e-9));
    expect(a[11], closeTo(0.18, 1e-9));
    // Pure white [1, 1, 1] remains [1, 1, 1]
    expect(a[0] + a[3], closeTo(1.0, 1e-9));
  });

  test('AdjustmentPresetsStore persists, reloads, and removes saved color grades', () async {
    final grade = EditIrFilter(exposure: 0.3, temperature: 0.25, fade: 0.4, vignette: 0.2);
    await AdjustmentPresetsStore.save('Warm Film', grade);
    final loaded = await AdjustmentPresetsStore.load();
    expect(loaded.length, 1);
    expect(loaded.first.name, 'Warm Film');
    expect(loaded.first.filter.fade, closeTo(0.4, 1e-9));
    expect(loaded.first.filter.temperature, closeTo(0.25, 1e-9));

    final afterDel = await AdjustmentPresetsStore.remove(loaded.first.id);
    expect(afterDel, isEmpty);
  });

  test('StudioTool preserves every prior tool and adds effects + doodles', () {
    final names = StudioTool.values.map((t) => t.name).toSet();
    for (final required in [
      'director', 'captions', 'text', 'trim', 'music', 'voiceover', 'broll', 'zoom',
      'filter', 'adjust', 'effects', 'doodles', 'transition', 'speed', 'volume',
      'cleanup', 'library', 'sticker', 'cards', 'canvas', 'rotate', 'duplicate',
      'freeze', 'stabilize', 'order', 'delete',
    ]) {
      expect(names.contains(required), isTrue, reason: 'Missing StudioTool.$required');
    }
  });

  test('TimelineOps.addDoodleOverlay adds a full-frame transparent overlay on timeline', () {
    final base = TimelineOps.initial(projectId: 'p', durationMs: 10000, width: 1080, height: 1920);
    final next = TimelineOps.addDoodleOverlay(base, '/tmp/doodle_test.png', startMs: 1500, durationMs: 2500);
    expect(next.overlays.length, 1);
    final o = next.overlays.first;
    expect(o.mediaType, 'image');
    expect(o.timelineStartMs, 1500);
    expect(o.timelineEndMs, 4000);
    expect(o.source['localPath'], '/tmp/doodle_test.png');
    expect(o.layer?.scale, 1.0);
  });

  test('TimelineOps.autoBalanceClipVolumes resets non-muted clips to 0 dB while preserving muted clips', () {
    final base = TimelineOps.initial(projectId: 'p', durationMs: 10000, width: 1080, height: 1920);
    final split = TimelineOps.split(base, 5000);
    final uneven = TimelineOps.setClipVolume(
      TimelineOps.setClipVolume(split, -10, index: 0),
      -60,
      index: 1,
    );
    final balanced = TimelineOps.autoBalanceClipVolumes(uneven);
    expect(balanced.clips[0].volumeDb, 0.0);
    expect(balanced.clips[1].volumeDb, -60.0);
    expect(balanced.audio.originalVolumeDb, 0.0);
  });

  test('renderDoodlePngBytes produces valid non-empty PNG for all 4 brushes', () async {
    final strokes = [
      for (final (i, b) in DoodleBrush.values.indexed)
        DoodleStroke(
          brush: b,
          color: const Color(0xFFFACC15),
          widthPx: 8,
          points: [Offset(0.1, 0.1 + i * 0.2), Offset(0.8, 0.15 + i * 0.2)],
        ),
    ];
    final png = await renderDoodlePngBytes(strokes: strokes, canvasW: 1080, canvasH: 1920);
    expect(png.length, greaterThan(100));
    // PNG magic signature bytes
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });
}
