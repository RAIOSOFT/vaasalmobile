import 'dart:convert';

import 'specs.dart';

/// The people a plan is shared with. What they draw is paid from the group's tokens and goes to its chat.
class PlanGroup {
  const PlanGroup({
    required this.id,
    required this.rootId,
    required this.planId,
    required this.ownerUid,
    required this.title,
    this.versionIds = const [],
    this.emails = const {},
  });

  /// `vaasal-collaborators/{id}` holds the members and the chat.
  final String id;

  /// The first version, and the one being worked on.
  final String rootId;
  final String planId;
  final String ownerUid;
  final String title;

  /// Every version, and everyone invited: the copies that show the group's tokens on the web.
  final List<String> versionIds;
  final Set<String> emails;
}

/// A drawn floor plan and what the services said about it.
class FloorPlan {
  const FloorPlan({
    required this.id,
    required this.imageUrl,
    required this.spec,
    required this.kind,
    this.details = const {},
    this.description = '',
    this.changes = '',
    this.suggestion = '',
    this.historyId,
    this.group,
  });
  final String id;
  final String imageUrl;
  final PlanSpec spec;

  /// Set when it was drawn for a shared plan.
  final PlanGroup? group;

  /// `generation`, `alternative` or `modification`, as the web stores it.
  final String kind;
  final Map<String, dynamic> details;
  final String description;

  /// What is different from the plan it was made from.
  final String changes;

  /// A request the service suggests trying next.
  final String suggestion;
  final String? historyId;

  /// The notes under the names the web keeps them by, in the history, in chats and on versions.
  Map<String, dynamic> get notes => {
        'detailedcontent': details.isEmpty ? null : details,
        'detailcontent': details.isEmpty ? null : details,
        'aiChanges': changes.isEmpty ? null : changes,
        'description': description.isEmpty ? null : description,
        'suggestedPrompt': suggestion.isEmpty ? null : suggestion,
      };

  FloorPlan withAnswer(PlanAnswer a) => FloorPlan(
        id: id,
        imageUrl: imageUrl,
        spec: spec,
        kind: kind,
        group: group,
        historyId: historyId,
        details: a.details.isEmpty ? details : a.details,
        description: a.description.isEmpty ? description : a.description,
        changes: kind == 'generation' ? '' : (a.changes.isEmpty ? changes : a.changes),
        suggestion: a.suggestion.isEmpty ? suggestion : a.suggestion,
      );
}

/// A room render, with the picture it was made from.
class RoomDesign {
  const RoomDesign(
      {required this.id, required this.imageUrl, required this.beforeUrl, required this.fromPhoto, required this.spec, this.historyId});
  final String id;
  final String imageUrl;
  final String beforeUrl;

  /// Whether [beforeUrl] is the original photo rather than an earlier render.
  final bool fromPhoto;
  final RoomSpec spec;
  final String? historyId;
}

/// A picture and notes from one of the AI services. They answer in several shapes, some with JSON inside text.
class PlanAnswer {
  const PlanAnswer({this.image = '', this.details = const {}, this.description = '', this.changes = '', this.suggestion = ''});

  factory PlanAnswer.parse(Object? body) {
    final outer = _map(body) ?? {'text': body};
    final docs = outer['docs'];
    final plan = docs is List && docs.isNotEmpty ? _map(docs.first) : _map(outer['plan']);
    final source = {...?plan, ...outer};
    // `response` is either a wrapper or the picture itself, so only text that isn't a picture counts.
    final raw = [for (final k in ['generatedText', 'response', 'text', 'description', 'comparison']) source[k]]
        .where((v) => v != null && v != '' && !(v is String && _isPicture(v)))
        .firstOrNull;
    final inner = _map(raw);
    final all = {...source, ...?inner};
    final details = _map(all['detailedcontent']) ?? _map(all['detailcontent']) ?? const {};
    final description = inner == null ? raw : inner['description'];
    return PlanAnswer(
      image: _picture(outer) ?? _picture(source) ?? '',
      details: details,
      description: description is String ? description.trim() : '',
      changes: _text(all['aiChanges'] ?? all['changes'] ?? all['ai_changes'] ?? all['differences']),
      suggestion: _text(all['suggestedPrompt'] ?? all['betterPrompt'] ?? all['suggested_prompt']),
    );
  }

  /// A web address, or a `data:` picture.
  final String image;
  final Map<String, dynamic> details;
  final String description;
  final String changes;
  final String suggestion;

  static bool _isPicture(String s) =>
      s.startsWith('data:image') || s.startsWith('/9j/') || s.startsWith('iVBORw0KGgo') || (s.startsWith('http') && !s.contains(' '));

  static String? _picture(Map<String, dynamic> from) {
    Object? first(Object? v) => v is List ? v.firstOrNull : v;
    for (final key in ['imageurl', 'imageUrl', 'image_url', 'generatedImageUrl', 'imagearray', 'url', 'image', 'output', 'result', 'images', 'data', 'response']) {
      var v = first(from[key]);
      if (v is Map) v = v['url'] ?? v['b64_json'];
      if (v is! String || !_isPicture(v)) continue;
      if (v.startsWith('/9j/')) return 'data:image/jpeg;base64,$v';
      if (v.startsWith('iVBOR')) return 'data:image/png;base64,$v';
      return v;
    }
    return null;
  }

  static Map<String, dynamic>? _map(Object? v) {
    if (v is Map) return Map<String, dynamic>.from(v);
    if (v is! String || !v.contains('{')) return null;
    try {
      final parsed = jsonDecode(v.substring(v.indexOf('{'), v.lastIndexOf('}') + 1));
      return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
    } catch (_) {
      return null;
    }
  }

  static String _text(Object? v) => switch (v) {
        String() => v.trim(),
        List() => v.map((e) => '• ${_text(e)}').join('\n'),
        Map() => v.values.map(_text).where((s) => s.isNotEmpty).join('\n'),
        _ => '',
      };
}

const _hidden = {'drawingDoneBy', 'drawingNumber', 'aiChanges', 'changes', 'suggestedPrompt', 'description'};
const _names = {
  'builtupArea': 'Built-up area', 'totalCarpetArea': 'Total carpet area', 'directionFacing': 'Facing', 'floorType': 'Floors',
  'pujaRoom': 'Pooja room', 'constructionCostPerSqft': 'Cost per sqft', 'wowDesignElements': 'Highlights',
};

/// Details worth showing, with readable names. The services return many empty fields.
List<(String, String)> detailRows(Map<String, dynamic> details) => [
      for (final MapEntry(:key, :value) in details.entries)
        if (!_hidden.contains(key) && (value is num || (value is String && value.trim().isNotEmpty)))
          (_names[key] ?? _readable(key), '$value'.trim()),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

String _readable(String key) {
  if (key.contains(' ')) return key;
  final words = key.replaceAll(RegExp(r'(?<=[a-z])(?=[A-Z0-9])|(?<=\d)(?=[A-Z])'), ' ');
  return words[0].toUpperCase() + words.substring(1).toLowerCase();
}

/// `vaasal-savedplans/{uid}/savedplans/{id}`: floor plans and room designs kept by their owner.
class SavedPlan {
  SavedPlan(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get title => [data['title'], data['planname'], data['plantitle']].whereType<String>().firstWhere((s) => s.isNotEmpty, orElse: () => 'Saved plan');
  String get imageUrl {
    final images = data['imagearray'];
    final first = images is List ? images.firstOrNull : images;
    return first is String && first.isNotEmpty ? first : data['originalImageUrl'] as String? ?? '';
  }

  bool get isRoom => data['category'] == 'Room Design';

  /// Floor plans added to a property live in the same collection but belong to that property.
  bool get isPropertyPlan => data['planType'] == 'homeowner';
  int get savedAt => (data['cdate'] as num?)?.toInt() ?? int.tryParse(RegExp(r'\d{10,}').firstMatch(id)?[0] ?? '') ?? 0;
  int get version => (data['version'] as num?)?.toInt() ?? 0;

  String get ownerUid => data['ownerUid'] as String? ?? '';
  String get ownerEmail => (data['ownerEmail'] as String? ?? '').toLowerCase();
  String? get groupId => data['customPlanId'] == null || data['customPlanId'] == '' ? null : '${data['customPlanId']}';

  /// Emails of everyone invited, and of those who said yes.
  Set<String> get invited => _emails('collaborators');
  Set<String> get accepted => _emails('acceptedCollaborators');
  Set<String> _emails(String key) => {...?(data[key] as List?)?.whereType<String>().map((e) => e.toLowerCase())};
  int get groupTokens => (data['groupTokenPool'] as num?)?.toInt() ?? 0;

  /// Later versions point at the plan they came from.
  String get rootId => '${data['parentId'] ?? id}';

  Map<String, dynamic> get details {
    for (final v in [data['detailedcontent'], data['detailcontent'], PlanAnswer._map(data['desc'])]) {
      if (v is Map && v.isNotEmpty) return Map<String, dynamic>.from(v)..remove('plantitle');
    }
    return const {};
  }

  /// This plan as something Plan AI can draw changes to.
  FloorPlan toFloorPlan([PlanGroup? group]) {
    final d = {...?PlanAnswer._map(data['desc']), ...details};
    final floors = '${d['floorType'] ?? ''}'.toLowerCase(), facing = '${d['directionFacing'] ?? ''}'.trim().toUpperCase();
    final beds = _firstNumber(d['bedrooms']) ?? 3;
    return FloorPlan(
      id: id,
      imageUrl: imageUrl,
      kind: data['planType'] is String ? data['planType'] as String : 'generation',
      group: group,
      spec: PlanSpec(
        floors: floors.contains('+ 2') ? 3 : RegExp(r'\+ 1|multi|double|two|first').hasMatch(floors) ? 2 : 1,
        area: _firstNumber(d['builtupArea']) ?? 1500,
        bhk: beds >= 4 ? '4+' : '${beds.clamp(1, 3)}',
        facing: planFacings.contains(facing) ? facing : 'NORTH',
      ),
      details: details,
      changes: PlanAnswer._text(data['aiChanges']),
      suggestion: PlanAnswer._text(data['suggestedPrompt']),
    );
  }

  /// "2,450 sqft (228 sqm)" is 2450.
  static int? _firstNumber(Object? v) {
    final n = int.tryParse(RegExp(r'\d[\d,]*').firstMatch('${v ?? ''}')?[0]?.replaceAll(',', '') ?? '');
    return n == null || n == 0 ? null : n;
  }

  String get subtitle {
    if (isRoom) return 'Room design';
    final d = PlanAnswer._map(data['desc']) ?? details;
    final beds = '${d['bedrooms'] ?? ''}', facing = '${d['directionFacing'] ?? ''}', area = '${d['builtupArea'] ?? ''}';
    final parts = [if (beds.isNotEmpty) '$beds BHK', if (facing.isNotEmpty) '$facing facing', if (area.isNotEmpty) area];
    return parts.isEmpty ? 'Floor plan' : parts.join(' · ');
  }
}

/// Saved plans newest first, each group holding every version of one plan, latest version first.
List<List<SavedPlan>> groupVersions(Iterable<SavedPlan> plans) {
  final groups = <String, List<SavedPlan>>{};
  for (final p in plans) {
    groups.putIfAbsent(p.rootId, () => []).add(p);
  }
  int newest(SavedPlan a, SavedPlan b) => a.version != b.version ? b.version - a.version : b.savedAt - a.savedAt;
  return groups.values.map((g) => g..sort(newest)).toList()..sort((a, b) => b.first.savedAt - a.first.savedAt);
}

/// One line of `vaasal-users/{uid}/planai-history`.
class PlanHistory {
  PlanHistory(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String _text(String key) => data[key] is String ? data[key] as String : '';
  bool get isRoom => data['model'] == 'vimana' || _text('planName').startsWith('Vimana');
  String get imageUrl => _text('responseImageUrl');
  int get at => (data['timestamp'] as num?)?.toInt() ?? 0;
  String get action => switch (data['actionType']) {
        'alternative' => 'Another layout',
        'modify' => isRoom ? 'Restyled' : 'Changed',
        _ => isRoom ? 'New design' : 'New plan',
      };
  String get title => isRoom ? room.spec.title : plan.spec.title;

  static int _int(Object? v, int fallback) {
    final n = v is num ? v.round() : int.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^0-9]'), ''));
    return n != null && n > 0 ? n : fallback;
  }

  FloorPlan get plan {
    final details = PlanAnswer._map(data['detailedcontent']) ?? PlanAnswer._map(data['detailcontent']) ?? const {};
    final facing = _text('facingDirection').toUpperCase(), bhk = '${data['configuration'] ?? ''}';
    return FloorPlan(
      id: _text('planId').isEmpty ? id : _text('planId'),
      imageUrl: imageUrl,
      spec: PlanSpec(
        floors: _int(data['floors'], 1).clamp(1, 3),
        area: _int(data['totalArea'], 1500),
        bhk: planBedrooms.contains(bhk) ? bhk : '3',
        facing: planFacings.contains(facing) ? facing : 'NORTH',
      ),
      kind: switch (data['actionType']) { 'alternative' => 'alternative', 'modify' => 'modification', _ => 'generation' },
      details: details,
      description: _text('description'),
      changes: data['actionType'] == 'generate' ? '' : PlanAnswer._text(data['aiChanges']),
      suggestion: PlanAnswer._text(data['suggestedPrompt']),
      historyId: id,
    );
  }

  RoomDesign get room {
    final d = PlanAnswer._map(data['detailedcontent']) ?? const {};
    String pick(String key, String fallback) => d[key] is String && (d[key] as String).isNotEmpty ? d[key] as String : fallback;
    const base = RoomSpec();
    return RoomDesign(
      id: 'vimana_$at',
      imageUrl: imageUrl,
      beforeUrl: _text('inputImageUrl'),
      fromPhoto: d['referenceLabel'] != 'LAST RENDER',
      spec: RoomSpec(
          room: pick('roomType', base.room),
          style: pick('designStyle', base.style),
          palette: pick('palette', base.palette),
          lighting: pick('lighting', base.lighting),
          area: _int(d['area'] ?? data['totalArea'], base.area),
          budget: _int(d['budget'], base.budget),
          request: pick('prompt', '')),
      historyId: id,
    );
  }
}
