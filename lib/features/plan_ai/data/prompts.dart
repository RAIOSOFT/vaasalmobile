import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'specs.dart';

/// The prompts and option lists of the web app, copied by `tool/plan_prompts.mjs`.
final promptsProvider = FutureProvider<PlanPrompts>(
    (ref) async => PlanPrompts.parse(await rootBundle.loadString('assets/prompts/plan_ai.json')));

typedef RoomStyle = ({String name, String image});
typedef RoomPalette = ({String name, List<Color> colors});
typedef SampleRoom = ({String title, String room, String image});

class PlanPrompts {
  PlanPrompts._(this._templates, this._rooms, this._styles, Map<String, dynamic> options)
      : styles = [for (final s in options['styles'] as List) (name: s['name'] as String, image: s['image'] as String)],
        palettes = [
          for (final p in options['palettes'] as List)
            (
              name: p['name'] as String,
              colors: [for (final c in p['colors'] as List) Color(0xFF000000 | int.parse((c as String).substring(1), radix: 16))]
            ),
        ],
        lighting = List<String>.from(options['lighting'] as List),
        ideas = List<String>.from(options['ideas'] as List),
        samples = [
          for (final s in options['samples'] as List)
            (title: s['title'] as String, room: s['room'] as String, image: s['image'] as String),
        ];

  factory PlanPrompts.parse(String source) {
    final data = jsonDecode(source) as Map<String, dynamic>;
    Map<String, String> texts(String key) => Map<String, String>.from(data[key] as Map);
    return PlanPrompts._(texts('templates'), texts('rooms'), texts('styles'), data['options'] as Map<String, dynamic>);
  }

  final Map<String, String> _templates;
  final Map<String, String> _rooms;
  final Map<String, String> _styles;
  final List<RoomStyle> styles;
  final List<RoomPalette> palettes;
  final List<String> lighting;
  final List<SampleRoom> samples;

  /// Quick suggestions for changing a room.
  final List<String> ideas;

  List<String> get rooms => _rooms.keys.toList();

  static final _slot = RegExp(r'\{\{(\w+)\}\}');

  /// Fills the slots in one pass, so text a person typed is never read as a slot itself.
  String _fill(String template, Map<String, String> slots) =>
      _templates[template]!.replaceAllMapped(_slot, (m) => slots[m[1]]!);

  String _vastu(PlanSpec spec, {required bool change, String text = ''}) {
    final kind = change ? 'change' : 'new';
    if (!spec.vastu) return _templates['free-$kind']!;
    // "…make it east facing" in a request wins over the form.
    final asked = RegExp(r'(north-east|north-west|south-east|south-west|north|south|east|west)[\s-]*facing', caseSensitive: false)
        .firstMatch(text)?[1];
    return _templates['vastu-$kind-${(asked ?? spec.facing).toUpperCase()}']!;
  }

  /// A new plan, or with [variation] a different layout of an existing one.
  String plan(PlanSpec spec, {bool variation = false}) =>
      _fill('plan-${spec.floors}-${variation ? 'variation' : 'new'}-${spec.vastu ? 'vastu' : 'free'}', {
        'area': '${spec.area}',
        'sqm': '${(spec.area * 0.092903).round()}',
        'facing': spec.facingLabel,
        'bedrooms': spec.bhk.replaceAll('+', ''),
        'request': spec.request,
        'vastu': _vastu(spec, change: false),
      });

  /// Changes to an existing plan: numbered marks on the picture, a general request, or both.
  String change(PlanSpec spec, {required String imageUrl, String text = '', List<PlanMark> marks = const []}) {
    final request = 'General Request: $text\n\n${_templates['change-rules']!}';
    final lines = [
      for (final (i, m) in marks.indexed)
        '- Mark #${i + 1} at (X:${(m.x * 100).toStringAsFixed(1)}%, Y:${(m.y * 100).toStringAsFixed(1)}%): '
            '${m.note.trim().isEmpty ? 'Specified location' : m.note.trim()}\n',
    ].join();
    return _fill('change', {
      'image': imageUrl,
      'vastu': _vastu(spec, change: true, text: text),
      'instructions': marks.isEmpty
          ? 'User request: "$request"\n\nINSTRUCTION: Modify the floor plan to implement this change.'
          // The web drops the general request when there are marks; here both are sent.
          : '${text.isEmpty ? '' : 'General Request: $text\n\n'}AREA-SPECIFIC MODIFICATIONS:\n$lines'
              '\nINSTRUCTION: Locate the rooms at these coordinates. Modify ONLY these specific rooms as requested. Keep everything else identical.',
    });
  }

  /// Asks for the room sizes and other details of a finished plan, as JSON.
  String describe(PlanSpec spec, String request, {required bool compare}) =>
      _fill('describe-${compare ? 'compare' : 'single'}-${spec.vastu ? 'vastu' : 'free'}', {'request': request});

  /// A room design. With [change] the picture sent is an earlier render to adjust.
  String room(RoomSpec spec, {bool change = false}) {
    final request = spec.request.trim();
    return _fill(change ? 'room-change' : (request.isEmpty ? 'room-plain' : 'room-request'), {
      'request': request.isEmpty ? 'Refine and elevate the interior styling, lighting, and materials.' : request,
      'room': spec.room,
      'ROOM': spec.room.toUpperCase(),
      'style': spec.style,
      'palette': spec.palette,
      'lighting': spec.lighting,
      'area': '${spec.area}',
      'budget': '${spec.budget}',
      'roomText': _rooms[spec.room]!,
      'styleText': _styles[spec.style]!,
    });
  }
}
