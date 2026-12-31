import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan.dart';
import 'package:vaasal_mobile/features/plan_ai/data/plan_repository.dart';
import 'package:vaasal_mobile/features/plan_ai/data/prompts.dart';
import 'package:vaasal_mobile/features/plan_ai/data/specs.dart';

void main() {
  final prompts = PlanPrompts.parse(File('assets/prompts/plan_ai.json').readAsStringSync());

  test("prompts are exactly what the web app sends", () {
    final cases = jsonDecode(File('test/fixtures/plan_prompts.json').readAsStringSync()) as List;
    for (final c in cases.cast<Map<String, dynamic>>()) {
      final i = c['input'] as Map<String, dynamic>;
      final built = switch (c['kind']) {
        'room' => prompts.room(
            RoomSpec(
                room: i['room'], style: i['style'], palette: i['palette'], lighting: i['lighting'], area: i['area'], budget: i['budget'], request: i['request']),
            change: i['change']),
        final kind => () {
            final spec = PlanSpec(floors: i['floors'], area: i['area'], bhk: i['bhk'], facing: i['facing'], vastu: i['vastu']);
            return switch (kind) {
              'plan' => prompts.plan(spec, variation: i['variation']),
              'describe' => prompts.describe(spec, spec.request, compare: i['compare']),
              _ => prompts.change(spec, imageUrl: i['image'], text: i['text'], marks: [
                  for (final p in i['pins'] as List? ?? const [])
                    PlanMark((p['x'] as num) / 100, (p['y'] as num) / 100, p['note'] as String),
                ]),
            };
          }(),
      };
      expect(built.length, c['length'], reason: '${c['kind']} $i');
      expect('${sha256.convert(utf8.encode(built))}', c['sha256'], reason: '${c['kind']} $i');
    }
  });

  test('typed text is never treated as part of the prompt template', () {
    expect(prompts.room(const RoomSpec(request: 'A {{style}} chair')), contains('"A {{style}} chair"'));
    expect(prompts.change(const PlanSpec(), imageUrl: 'u', text: 'Bigger hall', marks: const [PlanMark(.5, .5, 'Door')]),
        allOf(contains('General Request: Bigger hall'), contains('- Mark #1 at (X:50.0%, Y:50.0%): Door')));
  });

  test('reads every shape of answer the services give', () {
    expect(PlanAnswer.parse({'imageurl': 'https://a/b.png'}).image, 'https://a/b.png');
    expect(PlanAnswer.parse({'docs': [{'imagearray': ['https://a/c.png']}]}).image, 'https://a/c.png');
    expect(PlanAnswer.parse({'response': '/9j/4AAQ'}).image, 'data:image/jpeg;base64,/9j/4AAQ');
    expect(PlanAnswer.parse({'data': [{'b64_json': 'iVBORw0KGgoAAA'}]}).image, startsWith('data:image/png'));
    expect(PlanAnswer.parse({'success': false, 'message': 'nope'}).image, '');
    final fenced = PlanAnswer.parse({
      'response': '```json\n{"detailedcontent":{"bedrooms":3,"remarks":""},"description":{"bedrooms":3},"aiChanges":["Moved stairs","Wider hall"],"suggestedPrompt":"Add a balcony"}\n```',
    });
    expect(fenced.details['bedrooms'], 3);
    expect(fenced.changes, '• Moved stairs\n• Wider hall');
    expect(fenced.suggestion, 'Add a balcony');
    expect(fenced.description, '');
    expect(PlanAnswer.parse({'imageUrl': 'https://a/b.png', 'generatedText': 'A bright plan.'}).description, 'A bright plan.');
    expect(PlanAnswer.parse('not json').description, 'not json');
    expect(PlanAnswer.parse(null).image, '');
  });

  test('details read as plain labels and skip empty ones', () {
    expect(detailRows({'bedroom1Size': 'Large', 'builtupArea': '1500 sqft', 'remarks': ' ', 'drawingNumber': 'X', 'bedrooms': 3}),
        [('Bedroom 1 size', 'Large'), ('Bedrooms', '3'), ('Built-up area', '1500 sqft')]);
  });

  test('prices follow the admin settings, then the defaults', () {
    final prices = readPrices({
      'vihara-generate_floorplan': {'tokensConsumed': 40, 'isActive': true},
      'x1': {'tokensConsumed': '25', 'operationKey': 'modify_floorplan', 'aiBit': 'vihara'},
      'vimana-restyle_interior': {'tokensConsumed': 5, 'isActive': false},
      'vimana-generate_interior': {'tokensConsumed': 45},
    });
    expect(prices, {AiJob.newPlan: 40, AiJob.changePlan: 25, AiJob.newRoom: 45, AiJob.changeRoom: 30});
  });

  test('saved versions of one plan are kept together', () {
    final groups = groupVersions([
      SavedPlan('plan_1', {'cdate': 100, 'version': 1}),
      SavedPlan('plan_2', {'cdate': 300, 'version': 1}),
      SavedPlan('v2', {'cdate': 400, 'version': 2, 'parentId': 'plan_1'}),
    ]);
    expect(groups.map((g) => g.map((p) => p.id).toList()), [['v2', 'plan_1'], ['plan_2']]);
  });
}
