import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Saves videos and images (e.g. teleprompter takes and carousel PNG slides) straight to the phone's gallery.
/// On Android this uses Scoped Storage `MediaStore` (`Movies/Trimqa` / `Pictures/Trimqa`) with zero extra plugins;
/// on other platforms it falls back to the OS share/save sheet.
class GallerySaver {
  GallerySaver._();

  static const _channel = MethodChannel('com.workspace180.socialmanager/device');

  static Future<bool> saveVideo(String filePath, {String? name}) =>
      _saveFile(filePath, name: name, isVideo: true);

  static Future<bool> saveImage(String filePath, {String? name}) =>
      _saveFile(filePath, name: name, isVideo: false);

  static Future<bool> saveImageBytes(Uint8List bytes, {required String name}) async {
    if (kIsWeb) return false;
    final dir = await getTemporaryDirectory();
    final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    return saveImage(file.path, name: safeName);
  }

  static Future<bool> _saveFile(String filePath, {String? name, required bool isVideo}) async {
    if (kIsWeb) return false;
    if (Platform.isAndroid) {
      final res = await _channel.invokeMethod<String>('saveToGallery', {
        'path': filePath,
        'name': name,
        'isVideo': isVideo,
      });
      return res != null && res.isNotEmpty;
    }
    await SharePlus.instance.share(ShareParams(files: [XFile(filePath)]));
    return true;
  }
}
