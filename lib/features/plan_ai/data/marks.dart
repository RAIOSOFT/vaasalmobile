import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:material_ui/material_ui.dart';

import 'specs.dart';

/// The plan with its numbered marks drawn on, as a JPEG. The service finds the rooms by these.
Future<Uint8List> drawMarks(Uint8List picture, List<PlanMark> marks) async {
  final codec = await ui.instantiateImageCodec(picture);
  final image = (await codec.getNextFrame()).image;
  final size = Size(image.width.toDouble(), image.height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawImage(image, Offset.zero, Paint());
  final radius = max(size.width * 0.018, 14.0);
  for (final (i, m) in marks.indexed) {
    final at = Offset(m.x * size.width, m.y * size.height);
    canvas
      ..drawCircle(at, radius * 1.15, Paint()..color = Colors.white)
      ..drawCircle(at, radius, Paint()..color = const Color(0xFFE02424));
    final number = TextPainter(
        text: TextSpan(text: '${i + 1}', style: TextStyle(color: Colors.white, fontSize: radius * 1.2, fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr)
      ..layout();
    number.paint(canvas, at - Offset(number.width / 2, number.height / 2));
  }
  final result = await recorder.endRecording().toImage(image.width, image.height);
  final png = await result.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  result.dispose();
  return FlutterImageCompress.compressWithList(png!.buffer.asUint8List(), minWidth: 4800, minHeight: 4800, quality: 90);
}
