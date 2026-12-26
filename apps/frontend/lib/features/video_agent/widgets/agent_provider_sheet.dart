import 'package:flutter/material.dart';

import 'cli_agents_sheet.dart';

/// Opens the searchable 9-agent CLI setup & failover sheet whenever a user
/// opens AI 2D Studio before linking their first autonomous engine.
class AgentProviderSheet extends StatelessWidget {
  const AgentProviderSheet({super.key, this.projectId});

  final String? projectId;

  static Future<bool?> show(BuildContext context, {String? projectId}) {
    return CliAgentsManagerSheet.showManager(context, projectId: projectId);
  }

  @override
  Widget build(BuildContext context) {
    return CliAgentsManagerSheet(projectId: projectId, selectionMode: false);
  }
}
