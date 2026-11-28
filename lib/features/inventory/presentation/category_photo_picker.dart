import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';

Future<Uint8List?> pickCategoryPhoto({
  Future<Uint8List?> Function()? pickBytes,
}) async {
  final picker = pickBytes;
  final bytes = picker == null
      ? await (await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1024,
          maxHeight: 1024,
        ))?.readAsBytes()
      : await picker();
  if (bytes == null) return null;
  if (picker != null) return _resizeCategoryPhoto(bytes);
  try {
    return await compute(_resizeCategoryPhoto, bytes);
  } on Exception {
    // The platform decoder may support gallery formats the Dart decoder
    // cannot read. Normalize its output before applying the upload limits.
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 512,
      targetHeight: 512,
      allowUpscaling: false,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (png == null) throw const FormatException('Unsupported photo.');
        return await compute(
          _resizeCategoryPhoto,
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}

Uint8List _resizeCategoryPhoto(Uint8List bytes) {
  final decoded = image.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Unsupported photo.');
  final oriented = image.bakeOrientation(decoded);
  final square = image.copyResizeCropSquare(oriented, size: 512);
  for (final (size, quality) in [
    (512, 85),
    (512, 65),
    (384, 65),
    (256, 60),
    (192, 50),
    (128, 45),
  ]) {
    final resized = size == 512
        ? square
        : image.copyResize(square, width: size);
    final jpeg = image.encodeJpg(resized, quality: quality);
    if (jpeg.length <= 61440) return jpeg;
  }
  throw const FormatException('The photo is too large.');
}
