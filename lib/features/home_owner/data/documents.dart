import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/document_crypto.dart';
import '../../../core/format.dart';
import '../../../core/providers.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../../auth/app_user.dart';
import 'property.dart';

const _warrantyTypes = {'warranty', 'warranties & manuals', 'warranty & manuals', 'manuals', 'manual'};
const documentTypes = ['Agreement', 'Title deed', 'Tax receipt', 'Insurance', 'Identity', 'Other'];

/// `vaasal-users/{ownerUid}/vaasaldocuments/{id}` — property papers and warranty cards.
class UserDocument {
  const UserDocument(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get ownerUid => data['userId'] as String? ?? '';
  String get title => (data['title'] ?? data['name']) as String? ?? 'Document';
  String get documentType => data['documenttype'] as String? ?? '';
  String? get propertyId => (data['propertyid'] as String?)?.nullIfEmpty;
  String? get unitId => data['unitId'] as String?;
  int get size => ((data['filesize'] ?? data['size']) as num?)?.toInt() ?? 0;
  int get uploadedAt => (data['uploadedAt'] as num?)?.toInt() ?? 0;
  String? get issueDate => data['issueDate'] as String?;
  String? get expiryDate => data['expiryDate'] as String?;
  String? get amcEnd => data['renewalDate'] as String?;
  String? get brand => data['brand'] as String?;
  String? get modelNumber => data['modelNumber'] as String?;
  bool get isWarranty => _warrantyTypes.contains(documentType.toLowerCase().trim());
  bool get isEncrypted => data['encrypted'] == true;
  List<Map<String, dynamic>> get files {
    final list = data['files'] as List? ?? const [];
    if (list.isNotEmpty) return [for (final f in list) if (f is Map) f.cast<String, dynamic>()];
    if ((data['storagePath'] as String? ?? '').isEmpty) return const [];
    return [{'name': data['name'], 'storagePath': data['storagePath'], 'url': data['url'], 'encryptionIV': data['encryptionIV'], 'fileHash': data['fileHash']}];
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

int _newest(UserDocument a, UserDocument b) => b.uploadedAt.compareTo(a.uploadedAt);

final myDocumentsProvider = StreamProvider<List<UserDocument>>((ref) {
  final uid = ref.watch(uidProvider);
  if (uid == null) return Stream.value(const []);
  final query = ref.watch(firestoreProvider).collection('vaasal-users/$uid/vaasaldocuments');
  return watchLive(query, UserDocument.new).map((l) => l..sort(_newest));
});

final propertyDocumentsProvider =
    StreamProvider.autoDispose.family<List<UserDocument>, ({String ownerUid, String propertyId})>((ref, key) {
  final query = ref.warm().watch(firestoreProvider)
      .collection('vaasal-users/${key.ownerUid}/vaasaldocuments')
      .where('propertyid', isEqualTo: key.propertyId);
  return watchLive(query, UserDocument.new).map((l) => l..sort(_newest));
});

final documentCryptoProvider = Provider((ref) => DocumentCrypto());

final documentRepositoryProvider = Provider<DocumentRepository>((ref) => DocumentRepository(
    ref.watch(firestoreProvider), ref.watch(storageProvider), ref.watch(uploaderProvider), ref.watch(documentCryptoProvider)));

class DocumentRepository {
  DocumentRepository(this._db, this._storage, this._uploader, this._crypto);
  final FirebaseFirestore _db;
  final FirebaseStorage _storage;
  final Uploader _uploader;
  final DocumentCrypto _crypto;

  CollectionReference<Map<String, dynamic>> _docs(String uid) => _db.collection('vaasal-users/$uid/vaasaldocuments');

  /// Encrypts and uploads [files], then saves the record. Only the owner may upload: storage rules
  /// keep `documents/{uid}` private to them.
  Future<void> add(AppUser owner, List<PickedMedia> files,
      {required String title, required String type, Place? place, Map<String, dynamic> extra = const {}}) async {
    final bytes = files.fold<int>(0, (total, f) => total + f.bytes.length);
    if (bytes > 0) {
      final used = await _usedBytes(owner.uid);
      if (used + bytes > owner.storageLimit) {
        throw AppError('Not enough storage: ${fileSize(used)} of ${fileSize(owner.storageLimit)} is used.');
      }
    }
    final now = nowMs();
    final key = _crypto.randomBytes(32);
    final attachments = <Map<String, dynamic>>[];
    for (final (i, file) in files.indexed) {
      final iv = _crypto.randomBytes(12);
      final sealed = PickedMedia(
          name: file.name, bytes: await _crypto.encrypt(file.bytes, key, iv), type: 'application/octet-stream');
      final stored = await _uploader.upload('documents/${owner.uid}', sealed, fileName: 'doc-$now-$i.${file.extension}.enc');
      attachments.add({
        'name': file.name, 'url': stored.url, 'storagePath': stored.path, 'size': file.bytes.length,
        'type': file.extension.toUpperCase(), 'encryptionIV': base64Encode(iv), 'fileHash': '${sha256.convert(file.bytes)}',
      });
    }
    final first = attachments.firstOrNull;
    final contact = ['pocname', 'pocphone', 'pocemail'];
    await _docs(owner.uid).add({
      ...withoutNulls({
        ...extra,
        'propertyid': place?.property.id,
        'unitId': place?.unitId,
      }),
      if (first != null)
        for (final field in contact) ...{
          field: '',
          'encrypted${field[0].toUpperCase()}${field.substring(1)}': await _crypto.encryptText(extra[field] as String?, key),
        },
      'userId': owner.uid,
      'name': first?['name'] ?? title,
      'title': title,
      'documenttype': type,
      'type': first?['type'] ?? type.toUpperCase(),
      'size': bytes,
      'filesize': bytes,
      'url': first?['url'] ?? '',
      'storagePath': first?['storagePath'] ?? '',
      'files': attachments,
      'encrypted': first != null,
      'encryptionKey': first == null ? '' : await _crypto.wrapKey(key, owner.uid),
      'encryptionIV': first?['encryptionIV'] ?? '',
      'fileHash': first?['fileHash'] ?? '',
      'isDeleted': false,
      'uploadedAt': now,
      'createdAt': now,
      'createdBy': owner.uid,
      'apptype': 'vaasal',
      'businessid': owner.uid,
    });
    await _updateUsed(owner.uid);
  }

  /// Downloads one file and decrypts it on the device, checking it is what was uploaded.
  Future<Uint8List> open(UserDocument document, Map<String, dynamic> file) async {
    final path = file['storagePath'] as String? ?? '';
    final ref = path.isNotEmpty ? _storage.ref(path) : _storage.refFromURL(file['url'] as String);
    final data = await ref.getData(60 * 1024 * 1024);
    if (data == null) throw const AppError('This file could not be downloaded.');
    final wrapped = document.data['encryptionKey'] as String? ?? '';
    final iv = (file['encryptionIV'] ?? document.data['encryptionIV']) as String? ?? '';
    if (!document.isEncrypted || wrapped.isEmpty || iv.isEmpty) return data;
    final key = await _crypto.unwrapKey(wrapped, document.ownerUid);
    final plain = await _crypto.decrypt(data, key, base64Decode(iv));
    final hash = file['fileHash'] as String? ?? '';
    if (hash.isNotEmpty && hash != '${sha256.convert(plain)}') {
      throw const AppError('This file is damaged and cannot be opened.');
    }
    return plain;
  }

  Future<void> delete(UserDocument document) async {
    await _docs(document.ownerUid).doc(document.id).update({'isDeleted': true, 'deletedAt': nowMs()});
    await _updateUsed(document.ownerUid);
  }

  Future<int> _usedBytes(String uid) async {
    final snap = await _docs(uid).get();
    return snap.docs.map((d) => UserDocument(d.id, d.data())).where((d) => d.data['isDeleted'] != true).fold<int>(0, (s, d) => s + d.size);
  }

  /// Keeps the storage total on the profile right. The document itself is already saved, so this never fails it.
  Future<void> _updateUsed(String uid) async {
    try {
      final used = await _usedBytes(uid);
      await _db.doc('vaasal-users/$uid').update(
          {'totalStorageUsed': used, 'totalStorage': used, 'updatedAt': DateTime.now().toUtc().toIso8601String()});
    } catch (e) {
      debugPrint('Storage total not updated: $e');
    }
  }
}
