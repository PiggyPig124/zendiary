import 'dart:io';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/providers/chat_provider.dart';

class _FailingCaptureStore extends MemoryChatHistoryStore {
  @override
  Future<void> saveSessions(List<ChatSession> sessions) async {
    throw StateError('disk full');
  }
}

void main() {
  test('inbox provenance remains available beyond fifty captures', () async {
    final dir = await Directory.systemTemp.createTemp('zen-trace-history-');
    Hive.init(dir.path);
    await Hive.openBox(DBService.settingsBoxName);
    try {
      final store = HiveChatHistoryStore();
      await store.saveSessions(
        List.generate(60, (i) => ChatSession(id: 'inbox:$i', title: '记录 $i')),
      );
      expect(store.loadSessions(), hasLength(60));
      await Hive.close();
      await Hive.openBox(DBService.settingsBoxName);
      expect(store.loadSessions(), hasLength(60));
    } finally {
      await Hive.close();
      await dir.delete(recursive: true);
    }
  });
  test(
    'capture stores source and editable records without repeating actions',
    () async {
      final store = MemoryChatHistoryStore([
        ChatSession(id: 'existing', title: '原对话'),
      ]);
      final container = ProviderContainer(
        overrides: [chatHistoryStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final controller = container.read(chatControllerProvider.notifier);
      final id = await controller.recordCapture(
        sourceId: 'source',
        sourceText: '明天交报告',
        reply: '已保存待办',
        items: [
          {'type': 'todo', 'id': 'todo-1', 'title': '交报告'},
        ],
      );
      expect(
        container.read(chatControllerProvider).activeSessionId,
        'existing',
      );
      final capture = store.loadSessions().firstWhere((s) => s.id == id);
      expect(capture.messages.first.content, '明天交报告');
      expect(capture.messages.last.toolResult?['data']['id'], 'todo-1');
      // Local records are assistant context, never an orphan tool response.
      expect(capture.messages.last.toApiJson()['role'], 'assistant');
      expect(
        capture.messages.last.toApiJson().containsKey('tool_call_id'),
        false,
      );
      await controller.recordCapture(
        sourceId: 'source',
        sourceText: '明天交报告',
        reply: '已保存待办',
        activate: true,
      );
      expect(store.loadSessions().where((s) => s.id == id), hasLength(1));
      expect(container.read(chatControllerProvider).activeSessionId, id);
      await controller.appendCaptureReply(id, '已确认提醒');
      expect(
        store
            .loadSessions()
            .firstWhere((s) => s.id == id)
            .messages
            .last
            .content,
        '已确认提醒',
      );
      final restored = ProviderContainer(
        overrides: [chatHistoryStoreProvider.overrideWithValue(store)],
      );
      addTearDown(restored.dispose);
      expect(
        restored
            .read(chatControllerProvider)
            .sessions
            .first
            .messages
            .first
            .content,
        '明天交报告',
      );
    },
  );
  test(
    'history write failure keeps source in memory and surfaces an error',
    () async {
      final container = ProviderContainer(
        overrides: [
          chatHistoryStoreProvider.overrideWithValue(_FailingCaptureStore()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(chatControllerProvider.notifier)
          .recordCapture(
            sourceId: 'a',
            sourceText: '带书',
            reply: '已保存',
            activate: true,
          );
      expect(
        container
            .read(chatControllerProvider)
            .activeSession
            ?.messages
            .first
            .content,
        '带书',
      );
      expect(container.read(chatControllerProvider).error, contains('没有保存成功'));
    },
  );
}
