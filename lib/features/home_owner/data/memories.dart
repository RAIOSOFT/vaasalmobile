import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/uploads.dart';
import 'property.dart';

const memoryCategories = ['Construction Stage', 'House Warming', 'Family Function'];

/// `vaasal-memories/{id}`
class Memory {
  const Memory(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get caption => data['description'] as String? ?? data['title'] as String? ?? '';
  String get category => data['category'] as String? ?? '';
  String get location => data['location'] as String? ?? '';
  String? get unitId => data['unitId'] as String?;
  int get at => (data['publishTimestamp'] as num?)?.toInt() ?? 0;
  List<String> get images {
    final list = [
      for (final i in data['imageurllist'] as List? ?? const [])
        if (i is Map && i['url'] is String && !'${i['type']}'.startsWith('video/')) i['url'] as String,
    ];
    return list.isNotEmpty ? list : [if (data['imageUrl'] case final String url when url.isNotEmpty) url];
  }
}

final memoriesProvider =
    StreamProvider.autoDispose.family<List<Memory>, ({String ownerUid, String propertyId})>((ref, key) {
  final query = ref.warm().watch(firestoreProvider)
      .collection('vaasal-memories')
      .where('propertyId', isEqualTo: key.propertyId)
      .where('userId', isEqualTo: key.ownerUid);
  return watchLive(query, Memory.new).map((l) => l..sort((a, b) => b.at.compareTo(a.at)));
});

final memoryRepositoryProvider = Provider<MemoryRepository>(
    (ref) => MemoryRepository(ref.watch(firestoreProvider), ref.watch(uploaderProvider)));

class MemoryRepository {
  MemoryRepository(this._db, this._uploader);
  final FirebaseFirestore _db;
  final Uploader _uploader;

  Future<void> add(String uploaderUid, Place place, List<PickedMedia> photos,
      {required String caption, required DateTime date, String? category, String? location}) async {
    final stored = await _uploader.uploadAll('vaasal-memories-media/$uploaderUid', photos);
    final now = DateTime.now();
    final at = DateTime(date.year, date.month, date.day, now.hour, now.minute, now.second).millisecondsSinceEpoch;
    await _db.collection('vaasal-memories').add(withoutNulls({
          'userId': place.property.ownerUid,
          'title': caption.isEmpty ? 'Memory of ${day(date)}' : caption.split('\n').first,
          'description': caption,
          'category': category,
          'location': location,
          'propertyId': place.property.id,
          'propertyTitle': place.property.title,
          'unitId': place.unitId,
          'imageUrl': stored.first.url,
          'imageurllist': [
            for (final f in stored)
              {'name': f.name, 'url': f.url, 'path': f.path, 'type': f.type, 'size': f.size, 'progress': 100, 'uploading': false},
          ],
          'publishTimestamp': at,
          'createdAt': nowMs(),
          'updatedAt': nowMs(),
        }));
  }

  Future<void> delete(String id) =>
      _db.doc('vaasal-memories/$id').update({'isDeleted': true, 'deletedAt': nowMs()});
}
