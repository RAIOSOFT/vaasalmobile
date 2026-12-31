import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/env.dart';
import '../../../core/providers.dart';
import '../../../core/widgets.dart';
import 'plan.dart';
import 'specs.dart';

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

typedef PlanUrls = ({String similar, String draw, String describe, String compare, String room});

final planUrlsProvider = Provider<PlanUrls>((ref) => (
      similar: Env.relevantPlansUrl,
      draw: Env.generatePlanUrl,
      describe: Env.describePlanUrl,
      compare: Env.comparePlansUrl,
      room: Env.roomDesignUrl,
    ));

final planApiProvider = Provider<PlanApi>(
    (ref) => PlanApi(ref.watch(httpClientProvider), ref.watch(firebaseAuthProvider), ref.watch(planUrlsProvider)));

/// The AI services behind Plan AI. For tokens see `PlanRepository.charge`.
class PlanApi {
  PlanApi(this._http, this._auth, this._urls);
  final http.Client _http;
  final FirebaseAuth _auth;
  final PlanUrls _urls;

  static const _notes = Duration(seconds: 90);

  Future<Object?> _post(String url, Map<String, dynamic> body, {Duration timeout = const Duration(minutes: 4)}) async {
    if (url.isEmpty) throw const AppError("Plan AI isn't set up in this version of the app.");
    final token = await _auth.currentUser?.getIdToken();
    try {
      final response = await _http
          .post(Uri.parse(url),
              headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
              // The web sends the token in the body as well, and the services may read either.
              body: jsonEncode({...body, 'token': token, 'authToken': token, 'idToken': token}))
          .timeout(timeout);
      final text = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (response.statusCode < 200 || response.statusCode > 299) {
        debugPrint('Plan AI ${response.statusCode} from ${Uri.parse(url).host}: ${text.length > 300 ? text.substring(0, 300) : text}');
        throw AppError(switch (response.statusCode) {
          401 || 403 => 'Your sign-in has expired. Sign out, sign in and try again.',
          429 => 'Plan AI is busy right now. Try again in a few minutes.',
          _ => "Plan AI couldn't finish this. Please try again.",
        });
      }
      try {
        return jsonDecode(text);
      } on FormatException {
        return text;
      }
    } on TimeoutException {
      throw const AppError('Plan AI took too long to answer. Please try again.');
    } on http.ClientException {
      throw const AppError('The connection dropped. Check your internet and try again.');
    }
  }

  /// A picture of an earlier plan with similar requirements, used as a guide. Optional: null when there is none.
  Future<String?> similarPlan(PlanSpec spec) async {
    try {
      final body = await _post('${_urls.similar}/plans', {'query': spec.request}, timeout: const Duration(seconds: 30));
      if (body is! Map) return null;
      final docs = body['docs'];
      if (docs is! List || docs.isEmpty) return PlanAnswer.parse(body).image.orNull;
      // The closest in area, leaving out any more than 600 sqft away.
      final near = [
        for (final d in docs.whereType<Map<dynamic, dynamic>>())
          if (_area(d) case final area when area == null || (area - spec.area).abs() <= 600)
            (gap: area == null ? 9999 : (area - spec.area).abs(), doc: d),
      ]..sort((a, b) => a.gap - b.gap);
      return PlanAnswer.parse(near.firstOrNull?.doc ?? docs.first).image.orNull;
    } catch (e) {
      debugPrint('No similar plan: $e');
      return null;
    }
  }

  static int? _area(Map<dynamic, dynamic> doc) {
    final d = doc['descriptionobj'] ?? doc['description'];
    return d is Map ? int.tryParse(RegExp(r'\d+').firstMatch('${d['builtupArea'] ?? ''}')?[0] ?? '') : null;
  }

  Future<PlanAnswer> draw({required String prompt, required String id, String imageUrl = '', required String description}) async =>
      PlanAnswer.parse(await _post(_urls.draw,
          {'prompt': prompt, 'docid': id, if (imageUrl.isNotEmpty) 'imageurl': imageUrl, 'description': description}));

  /// Room sizes and notes for a finished plan, with the differences from [previousUrl] when given.
  Future<PlanAnswer> describe({required String prompt, required String imageUrl, String? previousUrl}) async =>
      PlanAnswer.parse(previousUrl == null
          ? await _post(_urls.describe, {'prompt': prompt, 'imageUrl': imageUrl}, timeout: _notes)
          : await _post(_urls.compare, {'refimgurl': previousUrl, 'newimgurl': imageUrl, 'prompt': prompt}, timeout: _notes));

  Future<PlanAnswer> room({required String prompt, required String id, required String imageUrl, required RoomSpec spec, required bool change}) async =>
      PlanAnswer.parse(await _post(_urls.room, {
        for (final key in ['roomId', 'roomid', 'room_id', 'docid', 'docId', 'id']) key: id,
        for (final key in ['imageUrl', 'imageurl', 'image_url', 'url', 'baseRenderUrl']) key: imageUrl,
        'isModification': change,
        'prompt': prompt,
        'style': spec.style,
        'roomType': spec.room,
        'mode': 'redesign',
        'colorPalette': spec.palette,
        'lighting': spec.lighting,
        'area': spec.area,
        'budget': spec.budget,
      }));

  Future<Uint8List> picture(String url) async {
    if (url.startsWith('data:')) return UriData.parse(url).contentAsBytes();
    try {
      final r = await _http.get(Uri.parse(url)).timeout(const Duration(seconds: 60));
      if (r.statusCode == 200) return r.bodyBytes;
    } on TimeoutException {
      // Reported below.
    } on http.ClientException {
      // Reported below.
    }
    throw const AppError("Couldn't load the picture. Check your internet and try again.");
  }
}

extension on String {
  String? get orNull => isEmpty ? null : this;
}
