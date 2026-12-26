import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/platform.dart';
import '../command_center/create_tab.dart';
import '../projects/project_provider.dart';

class MoreCreateScreen extends ConsumerStatefulWidget {
  const MoreCreateScreen({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<MoreCreateScreen> createState() => _MoreCreateScreenState();
}

class _MoreCreateScreenState extends ConsumerState<MoreCreateScreen> {
  String? _platform;

  List<SocialPlatform> _connectedPlatforms(WidgetRef ref) {
    final activeProject = ref.watch(activeProjectProvider).valueOrNull;
    final accounts = activeProject?.id == widget.projectId
        ? activeProject!.socialAccounts
        : const [];
    final activePlats = <SocialPlatform>[];
    for (final p in SocialPlatform.connectable) {
      if (accounts.any((a) => a.platform == p && a.isActive)) {
        activePlats.add(p);
      }
    }
    return activePlats;
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connectedPlatforms(ref);
    if (connected.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Draft or Repurpose')),
        body: EmptyView(
          icon: Icons.hub_rounded,
          title: 'Connect a social account first',
          message: 'Drafting and platform ideas only show platforms connected to this project.',
          actionLabel: 'Connect Accounts',
          onAction: () => context.push('/projects/${widget.projectId}/accounts'),
        ),
      );
    }

    final activePlat = (_platform != null && connected.any((p) => p.id == _platform))
        ? _platform!
        : connected.first.id;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Text('Draft or Repurpose'),
            SizedBox(width: 6),
            AppInfoButton(topicId: 'draft_from_idea'),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final p in connected)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: Icon(p.icon, size: 16, color: p.color),
                      label: Text(p.label),
                      selected: activePlat == p.id,
                      onSelected: (_) => setState(() => _platform = p.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      body: CreateTab(key: ValueKey('create-$activePlat'), platform: activePlat, projectId: widget.projectId),
    );
  }
}
