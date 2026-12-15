import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/utils/avif.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

String md5HashString(String input) {
  return md5.convert(utf8.encode(input)).toString();
}

Future<File?> findCachedImageFile(String url, String? cacheFolderName) async {
  try {
    // Named as the image provider names it, or loopback proxy pages miss.
    final hash = imageCacheFileName(url);
    final foldersToCheck = [?cacheFolderName, 'cacheimagemanga', 'cacheimage'];

    final dirs = <Directory>[];
    try {
      dirs.add(await getApplicationCacheDirectory());
    } catch (_) {}
    try {
      dirs.add(await getTemporaryDirectory());
    } catch (_) {}

    for (final baseDir in dirs) {
      for (final folder in foldersToCheck) {
        final file = File('${baseDir.path}/$folder/$hash');
        if (file.existsSync()) {
          return file;
        }
      }
    }
  } catch (_) {}
  return null;
}

Future<String?> convertLegacyIosAvifToPng(String path) async {
  if (!Platform.isIOS) return null;

  final source = File(path);
  final reader = await source.open();
  late final Uint8List header;
  try {
    header = await reader.read(256);
  } finally {
    await reader.close();
  }
  if (!isAvifImage(header)) return null;

  final stat = await source.stat();
  final key = md5HashString(
    '$path:${stat.size}:${stat.modified.millisecondsSinceEpoch}',
  );
  // Decoding is deferred into bytesProvider so it only runs on a cache miss.
  final target = await cacheImageBytesToTempFile(
    tempDir: await getTemporaryDirectory(),
    baseName: 'ssiv_avif_$key',
    extension: '.png', // decodeAvifToPng always returns PNG bytes
    bytesProvider: () async => decodeAvifToPng(await source.readAsBytes()),
  );
  return target.path;
}

/// Whether [bytes] start like a JPEG: the start-of-image marker followed by
/// another marker.
bool isJpegImage(Uint8List bytes) =>
    bytes.length >= 3 &&
    bytes[0] == 0xFF &&
    bytes[1] == 0xD8 &&
    bytes[2] == 0xFF;

/// [bytes] decoded by Flutter and encoded as PNG.
Future<Uint8List> decodeWithFlutterToPng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('Could not encode the image as PNG');
      return png.buffer.asUint8List();
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// A JPEG the native decoder could not read, as a PNG Flutter decoded, on
/// Linux.
///
/// The native decoder reads JPEG through the system's libjpeg, which must be
/// the version the app was built against: a build made on Ubuntu (libjpeg 8)
/// cannot use the libjpeg 6.2 of Fedora, Arch or openSUSE, and every JPEG
/// failed there (#1071). PNG it reads through libpng, which has no such
/// split.
Future<String?> convertLinuxJpegToPng(String path) async {
  if (!Platform.isLinux) return null;

  final source = File(path);
  final reader = await source.open();
  late final Uint8List header;
  try {
    header = await reader.read(3);
  } finally {
    await reader.close();
  }
  if (!isJpegImage(header)) return null;

  final stat = await source.stat();
  final key = md5HashString(
    '$path:${stat.size}:${stat.modified.millisecondsSinceEpoch}',
  );
  // Decoding is deferred into bytesProvider so it only runs on a cache miss.
  final target = await cacheImageBytesToTempFile(
    tempDir: await getTemporaryDirectory(),
    baseName: 'ssiv_jpeg_$key',
    extension: '.png',
    bytesProvider: () async =>
        decodeWithFlutterToPng(await source.readAsBytes()),
  );
  return target.path;
}

/// [rgba], straight-alpha pixels in rows from the top as Flutter gives them,
/// as a 32-bit BMP: BGRA with an alpha mask, in a V4 header.
///
/// The native decoder reads this BMP with its own reader on every platform,
/// without the system decoder.
Uint8List encodeBmp32(Uint8List rgba, int width, int height) {
  const fileHeader = 14;
  const infoHeader = 108;
  const pixelOffset = fileHeader + infoHeader;
  final pixelBytes = width * height * 4;
  final out = Uint8List(pixelOffset + pixelBytes);
  ByteData.sublistView(out, 0, pixelOffset)
    ..setUint8(0, 0x42) // 'B'
    ..setUint8(1, 0x4D) // 'M'
    ..setUint32(2, out.length, Endian.little)
    ..setUint32(10, pixelOffset, Endian.little)
    ..setUint32(14, infoHeader, Endian.little)
    ..setInt32(18, width, Endian.little)
    // Negative: the rows run top down, as Flutter gives them.
    ..setInt32(22, -height, Endian.little)
    ..setUint16(26, 1, Endian.little) // planes
    ..setUint16(28, 32, Endian.little) // bits per pixel
    ..setUint32(30, 3, Endian.little) // BI_BITFIELDS
    ..setUint32(34, pixelBytes, Endian.little)
    ..setUint32(54, 0x00FF0000, Endian.little) // red mask
    ..setUint32(58, 0x0000FF00, Endian.little) // green mask
    ..setUint32(62, 0x000000FF, Endian.little) // blue mask
    ..setUint32(66, 0xFF000000, Endian.little) // alpha mask
    ..setUint32(70, 0x73524742, Endian.little); // 'sRGB'
  for (var i = 0; i < pixelBytes; i += 4) {
    final o = pixelOffset + i;
    out[o] = rgba[i + 2];
    out[o + 1] = rgba[i + 1];
    out[o + 2] = rgba[i];
    out[o + 3] = rgba[i + 3];
  }
  return out;
}

/// [bytes] decoded by Flutter and encoded as a 32-bit BMP: see [encodeBmp32].
Future<Uint8List> decodeWithFlutterToBmp(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      final image = frame.image;
      final rgba = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (rgba == null) throw StateError('Could not read the image pixels');
      return encodeBmp32(
        Uint8List.sublistView(rgba),
        image.width,
        image.height,
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// A page the native decoder could not read, as a BMP Flutter decoded, on
/// Android.
///
/// The native decoder reads JPEG, PNG and WebP there through AImageDecoder,
/// which came with Android 11: on Android 7 to 10, Android TV boxes among
/// them, every page failed in the paged reader. BMP it reads with its own
/// reader, which needs nothing from the system.
Future<String?> convertAndroidImageToBmp(String path) async {
  if (!Platform.isAndroid) return null;

  final source = File(path);
  final stat = await source.stat();
  if (stat.type != FileSystemEntityType.file) return null;
  final key = md5HashString(
    '$path:${stat.size}:${stat.modified.millisecondsSinceEpoch}',
  );
  // Decoding is deferred into bytesProvider so it only runs on a cache miss.
  final target = await cacheImageBytesToTempFile(
    tempDir: await getTemporaryDirectory(),
    baseName: 'ssiv_bmp_$key',
    extension: '.bmp',
    bytesProvider: () async =>
        decodeWithFlutterToBmp(await source.readAsBytes()),
  );
  return target.path;
}

/// The image at [path] as an image Flutter decoded, where this system's
/// native decoder cannot read it: see [convertLegacyIosAvifToPng],
/// [convertLinuxJpegToPng] and [convertAndroidImageToBmp]. Null when there is
/// nothing to convert, or the conversion failed.
///
/// The slices of a page fail together: they share one conversion, or each
/// would write the same PNG over the file the others had begun to read.
Future<String?> convertForNativeDecoder(String path) =>
    _conversions[path] ??= _convertForNativeDecoder(path).whenComplete(() {
      // A block: what remove returns is this very future, to wait on.
      _conversions.remove(path);
    });

final Map<String, Future<String?>> _conversions = {};

Future<String?> _convertForNativeDecoder(String path) async {
  try {
    return await convertLegacyIosAvifToPng(path) ??
        await convertLinuxJpegToPng(path) ??
        await convertAndroidImageToBmp(path);
  } catch (e, st) {
    recordError(e, stack: st, source: 'reader image conversion');
    return null;
  }
}

/// Attempts fast-path file resolution for [provider] (FileImage, duck-typed `.file`,
/// memory bytes, or already-cached network image).
/// Returns `(resolvedPath, networkUrl, cacheFolderName)`.
Future<(String?, String?, String?)> tryResolveFastPathProvider(
  ImageProvider<Object> provider,
) async {
  // 1. Fast path: FileImage
  if (provider is FileImage) {
    return (provider.file.path, null, null);
  }

  // Duck-typing for ExtendedFileImageProvider (or any provider exposing a File)
  try {
    final dynamic dynProvider = provider;
    if (dynProvider.file is File) {
      return ((dynProvider.file as File).path, null, null);
    }
  } catch (_) {}

  // 2. Fast path: Memory-based providers (MemoryImage, ExtendedMemoryImageProvider, etc.)
  try {
    final dynamic dynProvider = provider;
    if (dynProvider.bytes is Uint8List) {
      final Uint8List bytes = dynProvider.bytes;
      // Named after the bytes, under the reader's image cache beside the
      // archive page copies. Named after the provider, whose hash differs
      // for every MemoryImage, each load left another copy in the system
      // temp folder for good.
      final pagesDir = Directory(
        p.join(
          (await StorageProvider().getCacheDirectory('cacheimagemanga')).path,
          'archive_pages',
        ),
      );
      await pagesDir.create(recursive: true);
      final tempFile = await cacheImageBytesToTempFile(
        tempDir: pagesDir,
        baseName: 'ssiv_cache_${md5.convert(bytes)}',
        extension: detectImageExtension(bytes),
        bytesProvider: () => bytes,
      );
      return (tempFile.path, null, null);
    }
  } catch (_) {}

  // 3. Fast path: Network/Cached-based providers (CustomExtendedNetworkImageProvider)
  String? networkUrl;
  String? cacheFolderName;
  try {
    final dynamic dynProvider = provider;
    networkUrl = dynProvider.url;
    cacheFolderName = dynProvider.imageCacheFolderName;
  } catch (_) {}

  if (networkUrl != null) {
    final cachedFile = await findCachedImageFile(networkUrl, cacheFolderName);
    if (cachedFile != null) {
      return (cachedFile.path, networkUrl, cacheFolderName);
    }
  }

  return (null, networkUrl, cacheFolderName);
}

/// Encodes a decoded [ui.Image] to a temporary PNG file on disk.
Future<File> encodeLoadedUiImageToTempFile(
  ui.Image loadedImage,
  int cacheKey,
) async {
  return cacheImageBytesToTempFile(
    tempDir: await getTemporaryDirectory(),
    baseName: 'ssiv_cache_$cacheKey',
    extension: '.png',
    bytesProvider: () async {
      final byteData = await loadedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) {
        throw Exception('Failed to convert image to PNG bytes');
      }
      return byteData.buffer.asUint8List();
    },
  );
}
