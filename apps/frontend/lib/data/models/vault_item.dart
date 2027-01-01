import 'package:flutter/material.dart';
import '../../core/util/json.dart';

enum VaultItemType {
  video,
  audio,
  image,
  document,
  note;

  static VaultItemType fromString(String? val) {
    return switch (val?.toLowerCase()) {
      'video' => VaultItemType.video,
      'audio' => VaultItemType.audio,
      'image' => VaultItemType.image,
      'document' => VaultItemType.document,
      'note' => VaultItemType.note,
      _ => VaultItemType.note,
    };
  }
}

enum VaultNoteCategory {
  hook,
  hashtag,
  script,
  keyword,
  general;

  String get label => switch (this) {
        VaultNoteCategory.hook => 'Hook',
        VaultNoteCategory.hashtag => 'Hashtags',
        VaultNoteCategory.script => 'Script',
        VaultNoteCategory.keyword => 'Keywords',
        VaultNoteCategory.general => 'Note',
      };

  Color get color => switch (this) {
        VaultNoteCategory.hook => const Color(0xFFF59E0B), // Amber
        VaultNoteCategory.hashtag => const Color(0xFF06B6D4), // Cyan
        VaultNoteCategory.script => const Color(0xFF10B981), // Emerald
        VaultNoteCategory.keyword => const Color(0xFF8B5CF6), // Purple
        VaultNoteCategory.general => const Color(0xFF94A3B8), // Slate
      };

  static VaultNoteCategory fromString(String? val) {
    return switch (val?.toLowerCase()) {
      'hook' => VaultNoteCategory.hook,
      'hashtag' => VaultNoteCategory.hashtag,
      'script' => VaultNoteCategory.script,
      'keyword' => VaultNoteCategory.keyword,
      _ => VaultNoteCategory.general,
    };
  }
}

class VaultFolder {
  VaultFolder({
    required this.id,
    required this.name,
    this.colorValue = 0xFF18181B, // Monochrome default
    this.parentId,
    this.kind,
    this.isProtected = false,
    this.coverImageUrl,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  final String name;
  final int colorValue;
  final String? parentId;
  final String? kind;
  final bool isProtected;
  final String? coverImageUrl;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isRequiredAssetsFolder => isProtected || kind == 'required_assets';

  Color get color => Color(colorValue);

  VaultFolder copyWith({
    String? name,
    int? colorValue,
    String? parentId,
    String? kind,
    bool? isProtected,
    String? coverImageUrl,
  }) =>
      VaultFolder(
        id: id,
        name: name ?? this.name,
        colorValue: colorValue ?? this.colorValue,
        parentId: parentId ?? this.parentId,
        kind: kind ?? this.kind,
        isProtected: isProtected ?? this.isProtected,
        coverImageUrl: coverImageUrl ?? this.coverImageUrl,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorValue': colorValue,
        'parentId': parentId,
        if (kind != null) 'kind': kind,
        'isProtected': isProtected,
        if (coverImageUrl != null) 'coverImageUrl': coverImageUrl,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory VaultFolder.fromJson(Json j) => VaultFolder(
        id: jStrOr(j['id'], ''),
        name: jStrOr(j['name'], 'Untitled folder'),
        colorValue: jInt(j['colorValue']) ?? 0xFF18181B,
        parentId: jStr(j['parentId']),
        kind: jStr(j['kind']),
        isProtected: j['isProtected'] == true || jStr(j['kind']) == 'required_assets',
        coverImageUrl: jStr(j['coverImageUrl']),
        createdAt: jDate(j['createdAt']),
        updatedAt: jDate(j['updatedAt']),
      );
}

class LibraryStorageUsage {
  const LibraryStorageUsage({
    this.quotaBytes = 2147483648,
    this.usedBytes = 0,
    this.remainingBytes = 2147483648,
    this.assetCount = 0,
  });

  final int quotaBytes;
  final int usedBytes;
  final int remainingBytes;
  final int assetCount;

  double get usedFraction => quotaBytes > 0 ? (usedBytes / quotaBytes).clamp(0.0, 1.0) : 0.0;
  bool get isFull => remainingBytes <= 0;

  factory LibraryStorageUsage.fromJson(Json j) => LibraryStorageUsage(
        quotaBytes: jInt(j['quotaBytes']) ?? 2147483648,
        usedBytes: jInt(j['usedBytes']) ?? 0,
        remainingBytes: jInt(j['remainingBytes']) ?? 2147483648,
        assetCount: jInt(j['assetCount']) ?? 0,
      );
}

class VaultItem {
  VaultItem({
    required this.id,
    this.folderId,
    required this.name,
    required this.type,
    this.localPath,
    this.r2Key,
    this.r2Url,
    this.hlsMasterKey,
    this.hlsMasterUrl,
    this.thumbnailKey,
    this.thumbnailUrl,
    this.mediaMetadata,
    this.mimeType,
    this.compressionStatus = 'none',
    this.compressionError,
    this.fileSizeBytes = 0,
    this.rawSizeBytes = 0,
    this.compressedSizeBytes = 0,
    this.durationMs = 0,
    this.noteContent,
    this.noteCategory = VaultNoteCategory.general,
    this.tags = const [],
    this.pieceId,
    this.takeIndex,
    this.isProtected = false,
    this.protectedReason,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  final String? folderId;
  final String name;
  final VaultItemType type;
  final String? localPath;
  final String? r2Key;
  final String? r2Url;
  final String? hlsMasterKey;
  final String? hlsMasterUrl;
  final String? thumbnailKey;
  final String? thumbnailUrl;
  final Map<String, dynamic>? mediaMetadata;
  final String? mimeType;
  final String compressionStatus;
  final String? compressionError;
  final int fileSizeBytes;
  final int rawSizeBytes;
  final int compressedSizeBytes;
  final int durationMs;
  final String? noteContent;
  final VaultNoteCategory noteCategory;
  final List<String> tags;
  /// Calendar piece this take was shot for (the piece sheet lists them as Clip 1…N).
  final String? pieceId;
  /// 1-based order of the take within its piece; the editor uses this order.
  final int? takeIndex;
  final bool isProtected;
  final String? protectedReason;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isUploading => compressionStatus == 'uploading';
  bool get isCompressing =>
      compressionStatus == 'queued' ||
      compressionStatus == 'media_queued' ||
      compressionStatus == 'processing' ||
      compressionStatus == 'compressing';
  bool get isFailed => compressionStatus == 'failed';
  bool get hasCloudCopy =>
      (r2Key != null && r2Key!.isNotEmpty) ||
      (hlsMasterKey != null && hlsMasterKey!.isNotEmpty) ||
      (r2Url != null && r2Url!.isNotEmpty) ||
      (hlsMasterUrl != null && hlsMasterUrl!.isNotEmpty);

  /// True for a device-recorded / local media item that has not been uploaded to R2 yet.
  bool get isExplicitLocalOnlyDraft =>
      tags.contains('local-only') && !hasCloudCopy && !isUploading && !isCompressing;

  /// True when a local media file exists and is eligible to be uploaded & compressed to R2.
  bool get needsCloudUpload =>
      type != VaultItemType.note &&
      !hasCloudCopy &&
      !isUploading &&
      !isCompressing &&
      (localPath != null && localPath!.trim().isNotEmpty);

  bool get isCloudReady =>
      compressionStatus == 'ready' &&
      ((hlsMasterUrl != null && hlsMasterUrl!.isNotEmpty) ||
          (r2Key != null && r2Key!.isNotEmpty && r2Url != null && r2Url!.isNotEmpty));

  /// True when the user can immediately use this item in UI workflows (Library preview, Studio, Picker)
  /// without blocking on background upload or media compression (fails only on genuine error).
  bool get isUsableImmediately => type == VaultItemType.note || !isFailed;

  bool get canPreviewImmediately =>
      !isFailed &&
      ((localPath != null && localPath!.isNotEmpty) ||
          (preferredPlaybackUrl != null && preferredPlaybackUrl!.isNotEmpty));

  bool get canShareImmediately =>
      !isFailed &&
      (type == VaultItemType.note ||
          (localPath != null && localPath!.isNotEmpty) ||
          (preferredPlaybackUrl != null && preferredPlaybackUrl!.isNotEmpty));

  /// Strict storage status flag: true once upload & server compression/HLS packaging reach `ready`
  /// (or for notes / local-only drafts).
  bool get isProcessedReady {
    if (type == VaultItemType.note) return true;
    if (isUploading || isCompressing || isFailed) return false;
    if (compressionStatus == 'ready') return true;
    // Un-uploaded offline local-only draft
    if (compressionStatus == 'none' &&
        (r2Key == null || r2Key!.isEmpty) &&
        localPath != null &&
        localPath!.isNotEmpty) {
      return true;
    }
    return false;
  }

  String? get preferredPlaybackUrl =>
      (hlsMasterUrl != null && hlsMasterUrl!.isNotEmpty) ? hlsMasterUrl : r2Url;

  static const _knownVideoExts = {'mp4', 'mov', 'webm', 'mkv', 'm4v'};
  static const _knownImageExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'svg', 'heic', 'heif'};
  static const _knownAudioExts = {'mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac', 'opus'};

  /// Resolves a valid media extension and upload-safe filename for this asset.
  ///
  /// Display names like `Clip 1 (00:50.0)` contain a dot inside the timecode
  /// without a file extension; this falls back to [localPath], [r2Key],
  /// [hlsMasterKey], [mimeType], or [type] instead of misreading `.0)` as an extension.
  ({String ext, String uploadFilename}) resolveUploadFileSpec() {
    final allowedExts = switch (type) {
      VaultItemType.video => _knownVideoExts,
      VaultItemType.image => _knownImageExts,
      VaultItemType.audio => _knownAudioExts,
      _ => const <String>{},
    };

    String? validExtOf(String? candidate) {
      if (candidate == null || candidate.trim().isEmpty) return null;
      final leaf = candidate.trim().split(RegExp(r'[/\\]')).last;
      final dot = leaf.lastIndexOf('.');
      if (dot < 0 || dot == leaf.length - 1) return null;
      final ext = leaf.substring(dot + 1).toLowerCase();
      return allowedExts.contains(ext) ? ext : null;
    }

    final nameExt = validExtOf(name);
    if (nameExt != null) {
      return (ext: nameExt, uploadFilename: name.trim());
    }

    final fromPath = validExtOf(localPath) ?? validExtOf(r2Key) ?? validExtOf(hlsMasterKey);
    final resolvedExt = fromPath ??
        switch (type) {
          VaultItemType.video => switch (mimeType?.toLowerCase().split(';').first.trim()) {
              'video/quicktime' => 'mov',
              'video/webm' => 'webm',
              'video/x-matroska' => 'mkv',
              _ => 'mp4',
            },
          VaultItemType.audio => switch (mimeType?.toLowerCase().split(';').first.trim()) {
              'audio/wav' || 'audio/x-wav' => 'wav',
              'audio/mpeg' => 'mp3',
              'audio/aac' => 'aac',
              'audio/ogg' => 'ogg',
              'audio/flac' => 'flac',
              _ => 'm4a',
            },
          VaultItemType.image => switch (mimeType?.toLowerCase().split(';').first.trim()) {
              'image/png' => 'png',
              'image/webp' => 'webp',
              'image/gif' => 'gif',
              'image/svg+xml' => 'svg',
              _ => 'jpg',
            },
          _ => 'bin',
        };

    final base = name.trim().isEmpty ? 'asset' : name.trim();
    return (ext: resolvedExt, uploadFilename: '$base.$resolvedExt');
  }

  int get effectiveFinalSizeBytes =>
      compressedSizeBytes > 0 ? compressedSizeBytes : fileSizeBytes;

  int get savingsPercent {
    final finalSize = effectiveFinalSizeBytes;
    if (rawSizeBytes > 0 && finalSize > 0 && finalSize < rawSizeBytes) {
      return (((rawSizeBytes - finalSize) / rawSizeBytes) * 100).round().clamp(1, 99);
    }
    return 0;
  }

  String get formatBadgeLabel {
    final fmt = mediaMetadata?['format']?.toString();
    if (fmt == 'hls_fmp4') {
      final vars = (mediaMetadata?['variants'] as List?)?.map((e) => e.toString()).toList() ?? const [];
      if (vars.isNotEmpty) return 'HLS ${vars.join(' + ')}';
      return 'HLS 1080p + 360p';
    }
    if (mimeType == 'image/webp') return 'WebP';
    if (mimeType == 'audio/mp4') return 'M4A AAC';
    if (type == VaultItemType.video) return 'MP4';
    if (type == VaultItemType.audio) return 'Audio';
    if (type == VaultItemType.image) return 'Image';
    return 'File';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String get formattedSize => formatBytes(fileSizeBytes);

  /// Shows `rawSize -> compressedSize` (e.g. `13.7 MB → 5.4 MB`) once optimization reduced size.
  String get formattedSizeWithSavings {
    final finalSize = compressedSizeBytes > 0 ? compressedSizeBytes : fileSizeBytes;
    if (compressionStatus == 'ready' && rawSizeBytes > 0 && finalSize > 0 && finalSize < rawSizeBytes) {
      return '${formatBytes(rawSizeBytes)} → ${formatBytes(finalSize)}';
    }
    return finalSize > 0 ? formatBytes(finalSize) : formatBytes(rawSizeBytes);
  }

  String get formattedDuration {
    if (durationMs <= 0) return '';
    final totalSec = durationMs ~/ 1000;
    final min = totalSec ~/ 60;
    final sec = totalSec % 60;
    return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  VaultItem copyWith({
    String? folderId,
    String? name,
    VaultItemType? type,
    String? localPath,
    String? r2Key,
    String? r2Url,
    String? hlsMasterKey,
    String? hlsMasterUrl,
    String? thumbnailKey,
    String? thumbnailUrl,
    Map<String, dynamic>? mediaMetadata,
    String? mimeType,
    String? compressionStatus,
    String? compressionError,
    bool clearCloudFields = false,
    int? fileSizeBytes,
    int? rawSizeBytes,
    int? compressedSizeBytes,
    int? durationMs,
    String? noteContent,
    VaultNoteCategory? noteCategory,
    List<String>? tags,
    String? pieceId,
    int? takeIndex,
    bool? isProtected,
    String? protectedReason,
  }) =>
      VaultItem(
        id: id,
        folderId: folderId ?? this.folderId,
        name: name ?? this.name,
        type: type ?? this.type,
        localPath: localPath ?? this.localPath,
        r2Key: clearCloudFields ? null : (r2Key ?? this.r2Key),
        r2Url: clearCloudFields ? null : (r2Url ?? this.r2Url),
        hlsMasterKey: clearCloudFields ? null : (hlsMasterKey ?? this.hlsMasterKey),
        hlsMasterUrl: clearCloudFields ? null : (hlsMasterUrl ?? this.hlsMasterUrl),
        thumbnailKey: clearCloudFields ? null : (thumbnailKey ?? this.thumbnailKey),
        thumbnailUrl: clearCloudFields ? null : (thumbnailUrl ?? this.thumbnailUrl),
        mediaMetadata: clearCloudFields ? null : (mediaMetadata ?? this.mediaMetadata),
        mimeType: mimeType ?? this.mimeType,
        compressionStatus: compressionStatus ?? this.compressionStatus,
        compressionError: clearCloudFields ? null : (compressionError ?? this.compressionError),
        fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
        rawSizeBytes: rawSizeBytes ?? this.rawSizeBytes,
        compressedSizeBytes: compressedSizeBytes ?? this.compressedSizeBytes,
        durationMs: durationMs ?? this.durationMs,
        noteContent: noteContent ?? this.noteContent,
        noteCategory: noteCategory ?? this.noteCategory,
        tags: tags ?? this.tags,
        pieceId: pieceId ?? this.pieceId,
        takeIndex: takeIndex ?? this.takeIndex,
        isProtected: isProtected ?? this.isProtected,
        protectedReason: protectedReason ?? this.protectedReason,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'folderId': folderId,
        'name': name,
        'type': type.name,
        'localPath': localPath,
        'r2Key': r2Key,
        'r2Url': r2Url,
        'hlsMasterKey': hlsMasterKey,
        'hlsMasterUrl': hlsMasterUrl,
        'thumbnailKey': thumbnailKey,
        'thumbnailUrl': thumbnailUrl,
        'mediaMetadata': mediaMetadata,
        'mimeType': mimeType,
        'compressionStatus': compressionStatus,
        'compressionError': compressionError,
        'fileSizeBytes': fileSizeBytes,
        'rawSizeBytes': rawSizeBytes,
        'compressedSizeBytes': compressedSizeBytes,
        'durationMs': durationMs,
        'noteContent': noteContent,
        'noteCategory': noteCategory.name,
        'tags': tags,
        'pieceId': pieceId,
        'takeIndex': takeIndex,
        'isProtected': isProtected,
        if (protectedReason != null) 'protectedReason': protectedReason,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory VaultItem.fromJson(Json j) => VaultItem(
        id: jStrOr(j['id'], ''),
        folderId: jStr(j['folderId']),
        name: jStrOr(j['name'], 'Untitled item'),
        type: VaultItemType.fromString(jStr(j['type'])),
        localPath: jStr(j['localPath']),
        r2Key: jStr(j['r2Key']),
        r2Url: jStr(j['r2Url']),
        hlsMasterKey: jStr(j['hlsMasterKey']),
        hlsMasterUrl: jStr(j['hlsMasterUrl']),
        thumbnailKey: jStr(j['thumbnailKey']),
        thumbnailUrl: jStr(j['thumbnailUrl']),
        mediaMetadata: j['mediaMetadata'] is Map
            ? Map<String, dynamic>.from(j['mediaMetadata'] as Map)
            : null,
        mimeType: jStr(j['mimeType']),
        compressionStatus: jStr(j['compressionStatus']) ?? 'none',
        compressionError: jStr(j['compressionError']),
        fileSizeBytes: jInt(j['fileSizeBytes']) ?? 0,
        rawSizeBytes: jInt(j['rawSizeBytes']) ?? 0,
        compressedSizeBytes: jInt(j['compressedSizeBytes']) ?? 0,
        durationMs: jInt(j['durationMs']) ?? 0,
        noteContent: jStr(j['noteContent']),
        noteCategory: VaultNoteCategory.fromString(jStr(j['noteCategory'])),
        tags: jStrList(j['tags']),
        pieceId: jStr(j['pieceId']),
        takeIndex: jInt(j['takeIndex']),
        isProtected: j['isProtected'] == true,
        protectedReason: jStr(j['protectedReason']),
        createdAt: jDate(j['createdAt']),
        updatedAt: jDate(j['updatedAt']),
      );
}
