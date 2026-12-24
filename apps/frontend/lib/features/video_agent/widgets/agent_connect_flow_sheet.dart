import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';

/// Connects the current user's Claude Code or Google Antigravity account
/// via browser OAuth code-relay (or optional BYOK API key).
class AgentConnectFlowSheet extends ConsumerStatefulWidget {
  const AgentConnectFlowSheet({super.key, required this.provider});

  final VideoAgentProvider provider;

  static Future<bool?> show(BuildContext context, {required VideoAgentProvider provider}) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AgentConnectFlowSheet(provider: provider),
    );
  }

  @override
  ConsumerState<AgentConnectFlowSheet> createState() => _AgentConnectFlowSheetState();
}

class _AgentConnectFlowSheetState extends ConsumerState<AgentConnectFlowSheet> {
  final _codeController = TextEditingController();
  final _labelController = TextEditingController();
  final _apiKeyController = TextEditingController();

  VideoAgentAuthSession? _session;
  bool _useApiKey = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _codeController.dispose();
    _labelController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _startOAuth() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ref.read(videoAgentApiProvider);
      final session = await api.startAuth(widget.provider);
      setState(() => _session = session);
      final uri = Uri.tryParse(session.authUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _completeOAuth() async {
    final session = _session;
    final code = _codeController.text.trim();
    if (session == null) {
      setState(() => _error = 'Start sign-in first.');
      return;
    }
    if (code.isEmpty) {
      setState(() => _error = 'Paste the authorization code from the sign-in screen.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(videoAgentApiProvider).completeAuth(
            provider: widget.provider,
            sessionId: session.sessionId,
            authCode: code,
            accountLabel: _labelController.text.trim(),
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitApiKey() async {
    final key = _apiKeyController.text.trim();
    if (key.length < 12) {
      setState(() => _error = 'Enter a valid API key.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(videoAgentApiProvider).connectApiKey(
            provider: widget.provider,
            apiKey: key,
            accountLabel: _labelController.text.trim(),
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isClaude = widget.provider == VideoAgentProvider.claudeCode;
    final accent = isClaude ? const Color(0xFFD97757) : const Color(0xFF38BDF8);

    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(isClaude ? Icons.terminal_rounded : Icons.rocket_launch_rounded, color: accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Connect ${widget.provider.displayName}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () => Navigator.of(context).pop(false),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Account Sign-In')),
                ButtonSegment(value: true, label: Text('API Key (BYOK)')),
              ],
              selected: {_useApiKey},
              onSelectionChanged: (s) => setState(() {
                _useApiKey = s.first;
                _error = null;
              }),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _labelController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Account email or label (optional)',
                labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                filled: true,
                fillColor: const Color(0xFF1E293B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            if (!_useApiKey) ...[
              Text(
                _session?.instructions ??
                    '1. Tap "Open Sign-In" to authenticate in your browser.\n2. Copy the authorization code and paste it below.',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade300, height: 1.4),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _startOAuth,
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: Text(_session == null ? 'Open Sign-In' : 'Reopen Sign-In Page'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              if (_session != null) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _codeController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: isClaude ? 'Authorization Code (or setup-token)' : 'Authorization Code (or callback URL)',
                    hintText: isClaude ? 'e.g. abc123#state or sk-ant-oat01-...' : 'e.g. 4/0A... or full redirect URL',
                    hintStyle: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                    labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                    filled: true,
                    fillColor: const Color(0xFF1E293B),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _completeOAuth,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Verify & Link Privately', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ] else ...[
              TextField(
                controller: _apiKeyController,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: isClaude ? 'Anthropic API Key' : 'Gemini / Antigravity API Key',
                  labelStyle: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                  filled: true,
                  fillColor: const Color(0xFF1E293B),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _busy ? null : _submitApiKey,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Save Encrypted API Key', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }
}
