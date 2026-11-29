import 'package:dotbot/agent/planner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('extracts JSON from a model reply with chatter and fences', () {
    const reply = 'Sure! Here it is:\n```json\n{"title":"Weekly job hunt","tasks":[{"title":"Search"}]}\n```';
    final j = Planner.extractJson(reply);
    expect(j?['title'], 'Weekly job hunt');
    expect((j?['tasks'] as List).length, 1);
  });

  test('returns null when there is no JSON', () {
    expect(Planner.extractJson('no json here'), isNull);
  });
}
