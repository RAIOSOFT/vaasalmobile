import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'providers.dart';

/// App-wide cap on how many files can be picked at once (same as the web app).
const maxFilesPerUpload = 5;

class PickedMedia {
  const PickedMedia({required this.name, required this.bytes, required this.type});
  final String name;
  final Uint8List bytes;

  /// MIME type.
  final String type;

  bool get isImage => type.startsWith('image/');
  bool get isVideo => type.startsWith('video/');
  String get extension => name.contains('.') ? name.split('.').last.toLowerCase() : 'bin';
}

const _mime = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'gif': 'image/gif',
  'heic': 'image/heic', 'mp4': 'video/mp4', 'mov': 'video/quicktime', 'pdf': 'application/pdf',
  'doc': 'application/msword', 'xls': 'application/vnd.ms-excel', 'txt': 'text/plain', 'csv': 'text/csv',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

String mimeOf(String name) => _mime[name.split('.').last.toLowerCase()] ?? 'application/octet-stream';

class StoredFile {
  const StoredFile({required this.name, required this.url, required this.path, required this.size, required this.type});
  final String name;
  final String url;
  final String path;
  final int size;
  final String type;

  Map<String, dynamic> toAttachment() =>
      {'name': name, 'url': url, 'storagePath': path, 'size': size, 'type': type};
}

final uploaderProvider = Provider<Uploader>((ref) => Uploader(ref.watch(storageProvider)));

class Uploader {
  Uploader(this._storage);
  final FirebaseStorage _storage;
  final _images = ImagePicker();

  Future<List<PickedMedia>> pickPhotos({int limit = maxFilesPerUpload}) async {
    final files = limit == 1
        ? [?await _images.pickImage(source: ImageSource.gallery)]
        : await _images.pickMultiImage(limit: limit);
    return Future.wait(files.take(limit).map(_fromXFile));
  }

  Future<List<PickedMedia>> takePhoto() async {
    final file = await _images.pickImage(source: ImageSource.camera);
    return file == null ? const [] : [await _fromXFile(file)];
  }

  Future<List<PickedMedia>> pickFiles({int limit = maxFilesPerUpload}) async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'csv', 'txt', 'jpg', 'jpeg', 'png', 'webp'],
    );
    return Future.wait([
      for (final f in files.take(limit))
        f.readAsBytes().then((bytes) => _compress(PickedMedia(name: f.name, bytes: bytes, type: mimeOf(f.name)))),
    ]);
  }

  Future<PickedMedia> _fromXFile(XFile file) async => _compress(
      PickedMedia(name: file.name, bytes: await file.readAsBytes(), type: file.mimeType ?? mimeOf(file.name)));

  /// Photos keep enough detail to read a bill, but upload in a fraction of the size.
  Future<PickedMedia> _compress(PickedMedia media) async {
    if (!media.isImage || media.extension == 'gif' || media.bytes.length < 400 * 1024) return media;
    try {
      final small = await FlutterImageCompress.compressWithList(media.bytes, minWidth: 2400, minHeight: 2400, quality: 85);
      if (small.isEmpty || small.length >= media.bytes.length) return media;
      final base = media.name.contains('.') ? media.name.substring(0, media.name.lastIndexOf('.')) : media.name;
      return PickedMedia(name: '$base.jpg', bytes: small, type: 'image/jpeg');
    } catch (_) {
      return media;
    }
  }

  Future<StoredFile> upload(String folder, PickedMedia media, {int index = 0, String? fileName}) async {
    final clean = media.name.replaceAll(RegExp(r'[^a-zA-Z0-9.\-_]'), '_');
    final path = '$folder/${fileName ?? '${nowMs()}-$index-$clean'}';
    final task = await _storage.ref(path).putData(media.bytes, SettableMetadata(contentType: media.type));
    return StoredFile(
        name: media.name, url: await task.ref.getDownloadURL(), path: path, size: media.bytes.length, type: media.type);
  }

  Future<List<StoredFile>> uploadAll(String folder, List<PickedMedia> media) =>
      Future.wait([for (final (i, m) in media.indexed) upload(folder, m, index: i)]);
}
