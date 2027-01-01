import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'ai_provider_logo.dart';

/// Connects any of the supported autonomous AI CLI engines via:
/// 1. Live OAuth / Device-Code Sign-In (auto-launching browser when tapped from App Grid)
/// 2. Encrypted BYOK API Key with live key & credit verification
class AgentConnectFlowSheet extends ConsumerStatefulWidget {
  const AgentConnectFlowSheet({
    super.key,
    required this.provider,
    this.projectId,
    this.autoLaunchSignIn = false,
  });

  final VideoAgentProvider provider;
  final String? projectId;
  final bool autoLaunchSignIn;

  static Future<bool?> show(
    BuildContext context, {
    required VideoAgentProvider provider,
    String? projectId,
    bool autoLaunchSignIn = false,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => AgentConnectFlowSheet(
        provider: provider,
        projectId: projectId,
        autoLaunchSignIn: autoLaunchSignIn,
      ),
    );
  }

  @override
  ConsumerState<AgentConnectFlowSheet> createState() => _AgentConnectFlowSheetState();
}

class _AgentConnectFlowSheetState extends ConsumerState<AgentConnectFlowSheet>
    with WidgetsBindingObserver {
  final _codeController = TextEditingController();
  final _labelController = TextEditingController();
  final _apiKeyController = TextEditingController();
  final _baseUrlController = TextEditingController();
  final _modelController = TextEditingController();
  final _cfAccountIdController = TextEditingController();
  final _emailController = TextEditingController();

  VideoAgentAuthSession? _session;
  Timer? _devicePollTimer;
  VideoAgentGatewayPreset _selectedGateway = kFreeByokGateways.first;
  late bool _useApiKey;
  late bool _useFreeInstant;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _useFreeInstant = widget.provider.supportsFreeInstant && !widget.provider.supportsOAuth;
    _useApiKey = !widget.provider.supportsOAuth && !_useFreeInstant;
    if (widget.provider == VideoAgentProvider.qwenCode) {
      _selectedGateway = kFreeByokGateways.firstWhere(
        (g) => g.id == 'openrouter_free',
        orElse: () => kFreeByokGateways.first,
      );
    }
    if (widget.autoLaunchSignIn &&
        widget.provider.supportsOAuth &&
        !_useApiKey &&
        !_useFreeInstant) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _session == null && !_busy) {
          unawaited(_startOAuth());
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _session?.isDeviceCode == true) {
      unawaited(_pollDeviceStatusOnce());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _devicePollTimer?.cancel();
    _codeController.dispose();
    _labelController.dispose();
    _apiKeyController.dispose();
    _baseUrlController.dispose();
    _modelController.dispose();
    _cfAccountIdController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  String? get _effectiveProjectId =>
      widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);

  Future<void> _pollDeviceStatusOnce() async {
    final session = _session;
    if (!mounted || session == null) return;
    try {
      final status = await ref.read(videoAgentApiProvider).getAuthStatus(
            widget.provider,
            session.sessionId,
            projectId: _effectiveProjectId,
          );
      if (!mounted) return;
      if (status.completed) {
        _devicePollTimer?.cancel();
        Navigator.of(context).pop(true);
        return;
      }
      if (status.status == 'failed' && status.error != null) {
        _devicePollTimer?.cancel();
        setState(() => _error = status.error);
      }
    } catch (_) {}
  }

  void _startDevicePolling(VideoAgentAuthSession session) {
    _devicePollTimer?.cancel();
    _devicePollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pollDeviceStatusOnce());
    });
  }

  Future<void> _connectFreeTier() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(videoAgentApiProvider).connectFreeTier(
            widget.provider,
            accountLabel: _labelController.text.trim(),
            projectId: _effectiveProjectId,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOAuth() async {
    _devicePollTimer?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ref.read(videoAgentApiProvider);
      final session = await api.startAuth(widget.provider, projectId: _effectiveProjectId);
      setState(() => _session = session);
      if (session.isDeviceCode) {
        _startDevicePolling(session);
      }
      final uri = Uri.tryParse(session.authUrl);
      if (uri != null) {
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {}
      }
    } catch (e) {
      setState(() => _error = errorText(e));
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
            projectId: _effectiveProjectId,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = errorText(e));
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
    final useGateway = widget.provider.supportsByokGateway;
    if (useGateway && _selectedGateway.requiresAccountId && _cfAccountIdController.text.trim().isEmpty) {
      setState(() => _error = 'Enter your Cloudflare Account ID.');
      return;
    }
    if (useGateway && _selectedGateway.isCustomUrl && _baseUrlController.text.trim().isEmpty) {
      setState(() => _error = 'Enter your custom HTTPS Base URL.');
      return;
    }
    if (widget.provider == VideoAgentProvider.rovoDev && !_emailController.text.trim().contains('@')) {
      setState(() => _error = 'Enter your Atlassian account email.');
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
            projectId: _effectiveProjectId,
            gatewayId: useGateway ? _selectedGateway.id : null,
            baseUrl: useGateway && _selectedGateway.isCustomUrl ? _baseUrlController.text.trim() : null,
            model: useGateway && _modelController.text.trim().isNotEmpty ? _modelController.text.trim() : null,
            accountId: useGateway && _selectedGateway.requiresAccountId ? _cfAccountIdController.text.trim() : null,
            email: widget.provider == VideoAgentProvider.rovoDev ? _emailController.text.trim() : null,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final provider = widget.provider;
    final accent = provider.accentColor;
    final codeFieldLabel = switch (provider) {
      VideoAgentProvider.claudeCode => 'Authorization Code',
      VideoAgentProvider.antigravity => 'Authorization Code (or link)',
      VideoAgentProvider.devin => 'Devin Token / Authorization Code',
      _ => 'Authorization Code',
    };
    final codeHint = switch (provider) {
      VideoAgentProvider.claudeCode => 'e.g. abc123#state or sk-ant-oat01-...',
      VideoAgentProvider.antigravity => 'e.g. 4/0A... or full redirect link',
      VideoAgentProvider.devin => 'e.g. cog_... / apk_... or sign-in code',
      _ => 'Paste authorization code',
    };
    final apiKeyFieldLabel = switch (provider) {
      VideoAgentProvider.claudeCode => 'Anthropic API Key',
      VideoAgentProvider.antigravity => 'Gemini / Antigravity API Key',
      VideoAgentProvider.devin => 'Devin API Key / Personal Token',
      VideoAgentProvider.codexCli => 'OpenAI or Free Gateway Key',
      VideoAgentProvider.kiroCli => 'AWS Kiro API Key (or KIRO_API_KEY)',
      VideoAgentProvider.clineCli => 'API Key (${_selectedGateway.shortName})',
      VideoAgentProvider.gooseCli => 'API Key (${_selectedGateway.shortName})',
      VideoAgentProvider.kiloCode => 'Kilo or ${_selectedGateway.shortName} Key',
      VideoAgentProvider.githubCopilot => 'GitHub Fine-Grained Token (Copilot)',
      VideoAgentProvider.geminiCli => 'Google AI Studio Key (\$0 Free)',
      VideoAgentProvider.opencode => 'OpenCode or ${_selectedGateway.shortName} Key',
      VideoAgentProvider.qwenCode => 'API Key (${_selectedGateway.shortName})',
      VideoAgentProvider.aiderCli => 'API Key (${_selectedGateway.shortName})',
      VideoAgentProvider.mistralVibe => 'Mistral API Key',
      VideoAgentProvider.rovoDev => 'Atlassian Rovo Dev API Token',
    };
    final apiKeyHint = provider.supportsByokGateway
        ? _selectedGateway.keyHint
        : switch (provider) {
            VideoAgentProvider.claudeCode => 'sk-ant-...',
            VideoAgentProvider.antigravity => 'AIza...',
            VideoAgentProvider.devin => 'cog_... or apk_...',
            VideoAgentProvider.kiroCli => 'ksk_...',
            VideoAgentProvider.githubCopilot => 'github_pat_... or gho_...',
            VideoAgentProvider.mistralVibe => 'Paste Mistral Console API key',
            VideoAgentProvider.rovoDev => 'ATATT3x...',
            _ => 'Paste API key',
          };

    InputDecoration fieldDeco(String hint) => InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 13),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accent, width: 1.5)),
        );

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 24,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                AiProviderLogo(provider: provider, size: 32, borderRadius: 9),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Connect ${widget.provider.displayName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (provider.isDirectBrowserApp) ...[
              if (_session?.deviceCode != null) ...[
                InkWell(
                  key: const Key('agentConnect.deviceCodeCard'),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: _session!.deviceCode!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Copied code ${_session!.deviceCode!}')),
                    );
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent.withValues(alpha: 0.6)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'CODE (TAP TO COPY)',
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: textSecondary),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _session!.deviceCode!,
                                style: TextStyle(
                                  fontSize: 22,
                                  letterSpacing: 3,
                                  fontWeight: FontWeight.w800,
                                  color: textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.copy_rounded, color: accent),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  key: const Key('agentConnect.openSignInBtn'),
                  onPressed: _busy ? null : _startOAuth,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(
                    _session == null
                        ? (provider.supportsDeviceCode ? 'Open Device Sign-In' : 'Open Sign-In')
                        : 'Reopen Sign-In Page',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              if (_session != null && _session!.isDeviceCode) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Waiting for sign-in...',
                      style: TextStyle(fontSize: 12, color: textSecondary),
                    ),
                  ],
                ),
              ] else if (_session != null) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _codeController,
                  style: TextStyle(color: textPrimary, fontSize: 14),
                  decoration: fieldDeco(codeHint),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _completeOAuth,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Verify & Link', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ] else ...[
            if (provider.supportsOAuth || provider.supportsFreeInstant) ...[
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: border),
                ),
                child: Row(
                  children: [
                    if (provider.supportsFreeInstant) ...[
                      Expanded(
                        child: _ModeTabButton(
                          label: r'$0 Free Tier',
                          selected: _useFreeInstant,
                          accent: accent,
                          textSecondary: textSecondary,
                          onTap: () => setState(() {
                            _useFreeInstant = true;
                            _useApiKey = false;
                            _error = null;
                          }),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (provider.supportsOAuth) ...[
                      Expanded(
                        child: _ModeTabButton(
                          label: provider.supportsDeviceCode ? 'Device Sign-In' : 'Account Sign-In',
                          selected: !_useApiKey && !_useFreeInstant,
                          accent: accent,
                          textSecondary: textSecondary,
                          onTap: () => setState(() {
                            _useFreeInstant = false;
                            _useApiKey = false;
                            _error = null;
                          }),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: _ModeTabButton(
                        label: 'API Key',
                        selected: _useApiKey,
                        accent: accent,
                        textSecondary: textSecondary,
                        onTap: () => setState(() {
                          _useFreeInstant = false;
                          _useApiKey = true;
                          _error = null;
                        }),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text(
              'Account Email or Label (optional)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _labelController,
              style: TextStyle(color: textPrimary, fontSize: 14),
              decoration: fieldDeco('e.g. you@gmail.com or Work ID'),
            ),
            const SizedBox(height: 14),
            if (_useFreeInstant) ...[
              Text(
                'Uses ${provider.displayName} built-in \$0 starter pool immediately — no card or sign-up required.',
                style: TextStyle(fontSize: 13, color: textSecondary, height: 1.45),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: border),
                ),
                child: Text(
                  'Private Workspace Guarantee: Your prompts, scripts & files are 100% isolated per account. Anonymous rate limits share the starter server pool — switch to the API Key tab (free \$0 AI Studio / OpenRouter / NVIDIA NIM) or Device Sign-In anytime for dedicated personal limits.',
                  style: TextStyle(fontSize: 11.5, color: textSecondary, height: 1.38),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _busy ? null : _connectFreeTier,
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text('Enable ${provider.shortLabel} Free Tier',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ] else if (!_useApiKey) ...[
              Text(
                _session?.instructions ??
                    (provider.supportsDeviceCode
                        ? '1. Tap "Open Device Sign-In" to generate your one-time code.\n2. Approve in browser, then return to Trimqa — your account links automatically.'
                        : '1. Tap "Open Sign-In" to sign in securely.\n2. Copy the authorization code and paste it below.'),
                style: TextStyle(fontSize: 13, color: textSecondary, height: 1.45),
              ),
              if (provider == VideoAgentProvider.codexCli) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ChatGPT asks you to enable Device Code Sign-In first inside ChatGPT -> Settings -> Security (otherwise Continue stays grey).',
                        style: TextStyle(fontSize: 11.5, color: textSecondary, height: 1.35),
                      ),
                      const SizedBox(height: 6),
                      InkWell(
                        onTap: () => launchUrl(
                          Uri.parse('https://chatgpt.com/#settings/Security'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: Text(
                          'Open ChatGPT Security Settings ->',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _startOAuth,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(
                    _session == null
                        ? (provider.supportsDeviceCode ? 'Open Device Sign-In' : 'Open Sign-In')
                        : 'Reopen Sign-In Page',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              if (_session != null && _session!.isDeviceCode) ...[
                if (_session!.deviceCode != null) ...[
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: _session!.deviceCode!));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Copied code ${_session!.deviceCode!}')),
                      );
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: accent.withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'ONE-TIME DEVICE CODE (TAP TO COPY)',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: textSecondary),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _session!.deviceCode!,
                                  style: TextStyle(
                                    fontSize: 22,
                                    letterSpacing: 3,
                                    fontWeight: FontWeight.w800,
                                    color: textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.copy_rounded, color: accent),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Waiting for browser authorization... this closes automatically.',
                        style: TextStyle(fontSize: 12.5, color: textSecondary),
                      ),
                    ),
                  ],
                ),
              ] else if (_session != null) ...[
                const SizedBox(height: 14),
                Text(
                  codeFieldLabel,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _codeController,
                  style: TextStyle(color: textPrimary, fontSize: 14),
                  decoration: fieldDeco(codeHint),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _completeOAuth,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Verify & Link Privately', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ] else ...[
              if (provider.supportsByokGateway) ...[
                Text(
                  'Free / BYOK AI Gateway Preset',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final gw in kFreeByokGateways) ...[
                        ChoiceChip(
                          label: Text(gw.shortName, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                          selected: _selectedGateway.id == gw.id,
                          selectedColor: accent.withValues(alpha: 0.18),
                          side: BorderSide(color: _selectedGateway.id == gw.id ? accent : border),
                          onSelected: (_) => setState(() {
                            _selectedGateway = gw;
                            _error = null;
                          }),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _selectedGateway.freeLimitsNote,
                        style: TextStyle(fontSize: 11.5, color: textSecondary, height: 1.35),
                      ),
                      if (_selectedGateway.signupUrl.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        InkWell(
                          onTap: () => launchUrl(
                            Uri.parse(_selectedGateway.signupUrl),
                            mode: LaunchMode.externalApplication,
                          ),
                          child: Text(
                            'Get free \$0 key at ${_selectedGateway.shortName} ->',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: accent),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (_selectedGateway.requiresAccountId) ...[
                  Text(
                    'Cloudflare Account ID',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _cfAccountIdController,
                    style: TextStyle(color: textPrimary, fontSize: 14),
                    decoration: fieldDeco('32-char Cloudflare Account ID'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_selectedGateway.isCustomUrl) ...[
                  Text(
                    'Gateway HTTPS Base URL',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _baseUrlController,
                    style: TextStyle(color: textPrimary, fontSize: 14),
                    decoration: fieldDeco('https://your-endpoint.openai.azure.com/openai/v1'),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(
                  'Model Override (optional)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _modelController,
                  style: TextStyle(color: textPrimary, fontSize: 14),
                  decoration: fieldDeco(
                    _selectedGateway.defaultModel.isNotEmpty
                        ? 'Default: ${_selectedGateway.defaultModel}'
                        : 'e.g. gpt-4o or qwen3-32b',
                  ),
                ),
                const SizedBox(height: 12),
              ] else if (provider == VideoAgentProvider.rovoDev) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: border),
                  ),
                  child: Text(
                    'Requires an active Atlassian account on a paid Jira Standard/Premium/Enterprise site (350 Rovo Dev credits/mo). Not available on Jira Free plans.',
                    style: TextStyle(fontSize: 11.5, color: textSecondary, height: 1.35),
                  ),
                ),
                Text(
                  'Atlassian Account Email',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  style: TextStyle(color: textPrimary, fontSize: 14),
                  decoration: fieldDeco('you@company.com'),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                apiKeyFieldLabel,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _apiKeyController,
                obscureText: true,
                style: TextStyle(color: textPrimary, fontSize: 14),
                decoration: fieldDeco(apiKeyHint),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _busy ? null : _submitApiKey,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _busy
                      ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                      : const Text('Save Encrypted API Key', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.selected,
    required this.accent,
    required this.textSecondary,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final Color textSecondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? accent : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Focused Custom AI Connection sheet:
/// 1. Select Model (opens searchable picker across all supported AI engines)
/// 2. Account Email
/// 3. API Key
/// 4. Connect -> validates live key & available credits before saving.
class CustomAgentConnectSheet extends ConsumerStatefulWidget {
  const CustomAgentConnectSheet({
    super.key,
    this.projectId,
    this.initialProvider = VideoAgentProvider.geminiCli,
  });

  final String? projectId;
  final VideoAgentProvider initialProvider;

  static Future<bool?> show(
    BuildContext context, {
    String? projectId,
    VideoAgentProvider initialProvider = VideoAgentProvider.geminiCli,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => CustomAgentConnectSheet(
        projectId: projectId,
        initialProvider: initialProvider,
      ),
    );
  }

  @override
  ConsumerState<CustomAgentConnectSheet> createState() => _CustomAgentConnectSheetState();
}

class _CustomAgentConnectSheetState extends ConsumerState<CustomAgentConnectSheet> {
  final _emailController = TextEditingController();
  final _apiKeyController = TextEditingController();
  final _cfAccountIdController = TextEditingController();
  final _baseUrlController = TextEditingController();

  late VideoAgentProvider _selectedProvider;
  VideoAgentGatewayPreset? _selectedGateway;
  bool _busy = false;
  bool _obscureKey = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedProvider = widget.initialProvider;
    _syncDefaultGatewayFor(_selectedProvider);
  }

  void _syncDefaultGatewayFor(VideoAgentProvider p) {
    if (p == VideoAgentProvider.clineCli ||
        p == VideoAgentProvider.gooseCli ||
        p == VideoAgentProvider.qwenCode ||
        p == VideoAgentProvider.aiderCli) {
      _selectedGateway = kFreeByokGateways.firstWhere(
        (g) => g.id == 'openrouter_free',
        orElse: () => kFreeByokGateways.first,
      );
    } else if (p == VideoAgentProvider.geminiCli) {
      _selectedGateway = null; // Direct Google AI Studio endpoint
    } else {
      _selectedGateway = null;
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _apiKeyController.dispose();
    _cfAccountIdController.dispose();
    _baseUrlController.dispose();
    super.dispose();
  }

  String? get _effectiveProjectId =>
      widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);

  Future<void> _pickModel() async {
    final picked = await _SearchableModelPickerSheet.show(
      context,
      selected: _selectedProvider,
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedProvider = picked;
        _syncDefaultGatewayFor(picked);
        _error = null;
      });
    }
  }

  Future<void> _connect() async {
    final email = _emailController.text.trim();
    final key = _apiKeyController.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter your account email.');
      return;
    }
    if (key.length < 12) {
      setState(() => _error = 'Enter a valid API key.');
      return;
    }
    final gw = _selectedGateway;
    if (gw != null && gw.requiresAccountId && _cfAccountIdController.text.trim().isEmpty) {
      setState(() => _error = 'Enter your Cloudflare Account ID.');
      return;
    }
    if (gw != null && gw.isCustomUrl && _baseUrlController.text.trim().isEmpty) {
      setState(() => _error = 'Enter your custom HTTPS Base URL.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(videoAgentApiProvider).connectApiKey(
            provider: _selectedProvider,
            apiKey: key,
            email: email,
            accountLabel: email,
            projectId: _effectiveProjectId,
            gatewayId: gw?.id,
            baseUrl: gw?.isCustomUrl == true ? _baseUrlController.text.trim() : null,
            accountId: gw?.requiresAccountId == true ? _cfAccountIdController.text.trim() : null,
            verify: true,
          );
      if (!mounted) return;
      showSuccess(context, '${_selectedProvider.displayName} connected and running');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = errorText(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);
    final accent = _selectedProvider.accentColor;

    InputDecoration fieldDeco(String hint, {Widget? suffix}) => InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 13),
          filled: true,
          fillColor: surface,
          suffixIcon: suffix,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: accent, width: 1.5)),
        );

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Connect Custom AI Model',
              style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.bold, color: textPrimary),
            ),
            const SizedBox(height: 4),
            Text(
              'We verify key validity & active credits before saving.',
              style: TextStyle(fontSize: 12, color: textSecondary),
            ),
            const SizedBox(height: 16),
            Text(
              'Select Model',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
            ),
            const SizedBox(height: 6),
            InkWell(
              key: const Key('customAgent.selectModel'),
              onTap: _busy ? null : _pickModel,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: border),
                ),
                child: Row(
                  children: [
                    AiProviderLogo(provider: _selectedProvider, size: 34, borderRadius: 9),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selectedProvider.displayName,
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            _selectedProvider.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: textSecondary, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.keyboard_arrow_down_rounded, color: textSecondary),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Account Email',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('customAgent.emailField'),
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              style: TextStyle(color: textPrimary, fontSize: 14),
              decoration: fieldDeco('you@example.com'),
            ),
            const SizedBox(height: 14),
            Text(
              'API Key',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSecondary),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('customAgent.apiKeyField'),
              controller: _apiKeyController,
              obscureText: _obscureKey,
              style: TextStyle(color: textPrimary, fontSize: 14),
              decoration: fieldDeco(
                _selectedGateway?.keyHint ?? 'Paste your API key',
                suffix: IconButton(
                  icon: Icon(
                    _obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    size: 19,
                    color: textSecondary,
                  ),
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
            ),
            if (_selectedProvider.supportsByokGateway) ...[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Direct Key', style: TextStyle(fontSize: 11)),
                      selected: _selectedGateway == null,
                      selectedColor: accent.withValues(alpha: 0.16),
                      side: BorderSide(color: _selectedGateway == null ? accent : border),
                      onSelected: (_) => setState(() => _selectedGateway = null),
                    ),
                    const SizedBox(width: 6),
                    for (final gw in kFreeByokGateways) ...[
                      ChoiceChip(
                        label: Text(gw.shortName, style: const TextStyle(fontSize: 11)),
                        selected: _selectedGateway?.id == gw.id,
                        selectedColor: accent.withValues(alpha: 0.16),
                        side: BorderSide(color: _selectedGateway?.id == gw.id ? accent : border),
                        onSelected: (_) => setState(() => _selectedGateway = gw),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
            if (_selectedGateway?.requiresAccountId == true) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _cfAccountIdController,
                style: TextStyle(color: textPrimary, fontSize: 14),
                decoration: fieldDeco('Cloudflare Account ID'),
              ),
            ],
            if (_selectedGateway?.isCustomUrl == true) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _baseUrlController,
                style: TextStyle(color: textPrimary, fontSize: 14),
                decoration: fieldDeco('https://your-endpoint/v1'),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.error.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.error.withValues(alpha: 0.45)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded, size: 17, color: AppTheme.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: TextStyle(color: AppTheme.error, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                key: const Key('customAgent.connectBtn'),
                onPressed: _busy ? null : _connect,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: _busy
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          ),
                          SizedBox(width: 10),
                          Text('Verifying Key & Credits...', style: TextStyle(fontWeight: FontWeight.bold)),
                        ],
                      )
                    : const Text('Connect & Verify', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchableModelPickerSheet extends StatefulWidget {
  const _SearchableModelPickerSheet({required this.selected});

  final VideoAgentProvider selected;

  static Future<VideoAgentProvider?> show(
    BuildContext context, {
    required VideoAgentProvider selected,
  }) {
    return showModalBottomSheet<VideoAgentProvider>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => _SearchableModelPickerSheet(selected: selected),
    );
  }

  @override
  State<_SearchableModelPickerSheet> createState() => _SearchableModelPickerSheetState();
}

class _SearchableModelPickerSheetState extends State<_SearchableModelPickerSheet> {
  final _searchCtl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final q = _query.trim().toLowerCase();
    final filtered = VideoAgentProvider.values.where((p) {
      if (q.isEmpty) return true;
      return '${p.displayName} ${p.shortLabel} ${p.subtitle} ${p.apiValue}'
          .toLowerCase()
          .contains(q);
    }).toList();

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
      padding: EdgeInsets.only(
        left: 18,
        right: 18,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 16,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Select AI Model',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: textPrimary),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('customAgent.modelSearch'),
            controller: _searchCtl,
            onChanged: (v) => setState(() => _query = v),
            style: TextStyle(color: textPrimary, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Search all AI models (Gemini, Kiro, Cline, Mistral, Qwen...)',
              hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
              prefixIcon: Icon(Icons.search_rounded, size: 19, color: textSecondary),
              filled: true,
              fillColor: surface,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppTheme.primary)),
            ),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text('No AI model matches "$_query".', style: TextStyle(color: textSecondary)),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final p = filtered[idx];
                      final isSelected = p == widget.selected;
                      return InkWell(
                        key: Key('customAgent.modelOption.${p.apiValue}'),
                        onTap: () => Navigator.of(context).pop(p),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSelected ? AppTheme.primary.withValues(alpha: 0.12) : surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: isSelected ? AppTheme.primary : border),
                          ),
                          child: Row(
                            children: [
                              AiProviderLogo(provider: p, size: 36, borderRadius: 10),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.displayName,
                                      style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      p.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: textSecondary, fontSize: 11.5),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                Icon(Icons.check_circle_rounded, color: AppTheme.primary, size: 19),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
