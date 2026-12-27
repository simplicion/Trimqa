import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'vault_provider.dart';

void showUrlMediaImportSheet(BuildContext context, WidgetRef ref, {String? targetFolderId}) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: UrlMediaImportSheet(targetFolderId: targetFolderId),
    ),
  );
}

class UrlMediaImportSheet extends ConsumerStatefulWidget {
  const UrlMediaImportSheet({super.key, this.targetFolderId});
  final String? targetFolderId;

  @override
  ConsumerState<UrlMediaImportSheet> createState() => _UrlMediaImportSheetState();
}

class _UrlMediaImportSheetState extends ConsumerState<UrlMediaImportSheet> {
  final _urlController = TextEditingController();
  bool _extractAudioOnly = false;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      setState(() {
        _urlController.text = data.text!.trim();
        _error = null;
      });
    }
  }

  Future<void> _startBackgroundDownload() async {
    final raw = _urlController.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Please paste a social media or media link.');
      return;
    }

    final normalized = raw.startsWith(RegExp(r'https?://', caseSensitive: false)) ? raw : 'https://$raw';
    final parsed = Uri.tryParse(normalized);
    final host = parsed?.host.toLowerCase() ?? '';
    if (parsed == null ||
        host.isEmpty ||
        !host.contains('.') ||
        host == 'localhost' ||
        host.startsWith('127.') ||
        host.startsWith('10.') ||
        host.startsWith('192.168.')) {
      setState(() => _error = 'Enter a valid public social media or media URL.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final folderId = widget.targetFolderId ?? ref.read(activeFolderIdProvider);
      await ref.read(libraryUrlDownloadsProvider.notifier).startDownload(
            url: normalized,
            folderId: folderId,
            extractAudio: _extractAudioOnly,
          );
      if (mounted) {
        Navigator.pop(context);
        showInfo(
          context,
          'Downloading in background — we will optimize, save to R2, and notify you when ready.',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = errorText(e);
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.link_rounded, color: AppTheme.accent, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Import from Any Link',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      Text(
                        'Paste any social link — videos, photos, audio & all carousel slides',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppTheme.textSecondary,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('library.urlImport.urlField'),
              controller: _urlController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Paste Instagram, YouTube, TikTok, X, LinkedIn, or media URL...',
                prefixIcon: const Icon(Icons.link_rounded),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.paste_rounded),
                  tooltip: 'Paste from clipboard',
                  onPressed: _pasteClipboard,
                ),
                filled: true,
                fillColor: AppTheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppTheme.border),
                ),
              ),
              onSubmitted: (_) => _startBackgroundDownload(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.error.withValues(alpha: 0.3)),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: AppTheme.error, fontSize: 13),
                ),
              ),
            ],
            const SizedBox(height: 10),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _extractAudioOnly,
              title: const Text('Extract audio only', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              subtitle: Text(
                'Saves compressed audio file for voiceover or background tracks',
                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
              ),
              onChanged: _submitting ? null : (val) => setState(() => _extractAudioOnly = val),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('library.urlImport.downloadBtn'),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _submitting ? null : _startBackgroundDownload,
              icon: _submitting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.download_rounded, size: 19),
              label: Text(
                _submitting ? 'Starting Download...' : 'Download to Library',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
