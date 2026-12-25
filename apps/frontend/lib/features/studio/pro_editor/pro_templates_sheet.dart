import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../studio_controller.dart';
import 'edit_templates.dart';

/// Grounded Pro Edit Templates bottom sheet: 1-tap studio look, caption preset,
/// transitions, and voice mastering compatible with Pro Video Editor & Undo.
Future<void> showProTemplatesSheet(BuildContext context, StudioController c) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121214),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ProTemplatesSheet(controller: c),
  );
}

class _ProTemplatesSheet extends StatelessWidget {
  const _ProTemplatesSheet({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFF3F3F46),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.dashboard_customize_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Edit Templates', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                        Text('1-tap look, caption template, transitions & mastering', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11.5)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFFA1A1AA)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF27272A)),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(14),
                itemCount: proEditRecipes.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (ctx, idx) {
                  final r = proEditRecipes[idx];
                  return InkWell(
                    key: Key('proTemplates.${r.id}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      controller.setSelectedCaptionTemplate(r.captionTemplateId);
                      controller.applyEdit(
                        (ir) => r.apply(
                          ir,
                          languageCode: controller.transcript?.language ?? controller.spokenLanguage,
                          hookText: controller.hook,
                        ),
                        done: 'Applied ${r.name} template',
                      );
                      Navigator.pop(ctx);
                      showSuccess(context, 'Applied "${r.name}" template');
                    },
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF18181B),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: r.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: r.accent.withValues(alpha: 0.5)),
                            ),
                            child: Icon(r.icon, color: r.accent, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.name, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(r.subtitle, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
