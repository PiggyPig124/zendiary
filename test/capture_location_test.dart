import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/ai_parsed_intent.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/services/ai_service.dart';

void main() {
  const source = '事件：明天中午11：30 提醒我吃饭+tiger 地点：YEUNG B5211';
  final now = DateTime(2026, 9, 9, 9);
  for (final location in [null, '', 'YEUNG B5211']) {
    test('model location $location survives normalization and storage', () {
      final intent = AIService.normalizeStudentIntent(
        AiParsedIntent(
          category: 'event',
          eventTime: DateTime(2026, 9, 10, 11, 30),
          location: location,
          aiSummary: '和tiger吃饭',
        ),
        sourceText: source,
        now: now,
      );
      final entry = AIService.applyAIIntent(
        DiaryEntry(id: 'test', content: source, timestamp: now),
        intent,
      );
      final restored = DiaryEntry.fromJson(entry.toJson());
      expect(restored.location, 'YEUNG B5211');
      expect(restored.eventTime, DateTime(2026, 9, 10, 11, 30));
      expect(restored.content, source);
    });
  }
  test('offline fallback preserves complete labelled location', () {
    final intent = AIService.parseLocalIntent(source, now)!;
    expect(intent.location, 'YEUNG B5211');
    expect(intent.aiSummary, '吃饭+tiger');
    expect(intent.eventTime, DateTime(2026, 9, 10, 11, 30));
  });
  test('model interpretation is preserved and no location is invented', () {
    for (final location in [null, 'YEUNG B5211 餐厅']) {
      final intent = AIService.normalizeStudentIntent(
        AiParsedIntent(category: 'event', location: location),
        sourceText: '明天11点半和tiger吃饭',
        now: now,
      );
      expect(intent.location, location);
    }
  });
}
