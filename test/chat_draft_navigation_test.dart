import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/views/chat/chat_view.dart';
import 'package:zendiary/views/settings/settings_view.dart';

class _SettingsNotifier extends AISettingsNotifier {
  _SettingsNotifier(this.value);
  final AISettings value;

  @override
  AISettings build() => value;
}

Future<void> _pumpChat(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ZenTheme.lightTheme,
        home: const Scaffold(body: ChatView()),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('keeps drafts per session across navigation recreation', (
    tester,
  ) async {
    final now = DateTime(2026, 1, 2);
    final store = MemoryChatHistoryStore([
      ChatSession(
        id: 'draft-session-a',
        title: '会话 A',
        createdAt: now,
        updatedAt: now,
      ),
      ChatSession(
        id: 'draft-session-b',
        title: '会话 B',
        createdAt: now,
        updatedAt: now.subtract(const Duration(minutes: 1)),
      ),
    ]);
    final container = ProviderContainer(
      overrides: [
        chatHistoryStoreProvider.overrideWithValue(store),
        aiSettingsProvider.overrideWith(
          () => _SettingsNotifier(const AISettings()),
        ),
      ],
    );
    addTearDown(container.dispose);

    await _pumpChat(tester, container);
    await tester.enterText(find.byType(TextField), '会话 A 的未发送内容');

    await tester.tap(find.text('会话 B'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );

    await tester.enterText(find.byType(TextField), '会话 B 的未发送内容');
    await tester.tap(find.text('会话 A'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '会话 A 的未发送内容',
    );

    // MainLayout removes ChatView when another page is selected. Recreate it
    // with the same provider container to model returning from 今天.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await _pumpChat(tester, container);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '会话 A 的未发送内容',
    );
  });

  testWidgets('keeps a draft before the first chat session exists', (
    tester,
  ) async {
    final store = MemoryChatHistoryStore();
    final container = ProviderContainer(
      overrides: [
        chatHistoryStoreProvider.overrideWithValue(store),
        aiSettingsProvider.overrideWith(
          () => _SettingsNotifier(const AISettings()),
        ),
      ],
    );
    addTearDown(container.dispose);

    await _pumpChat(tester, container);
    await tester.enterText(find.byType(TextField), '尚未创建会话的草稿');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await _pumpChat(tester, container);

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '尚未创建会话的草稿',
    );
  });

  testWidgets('does not resurrect a deleted draft after sending', (
    tester,
  ) async {
    final now = DateTime(2026, 1, 2);
    final store = MemoryChatHistoryStore([
      ChatSession(
        id: 'deleted-draft-session',
        title: '待删除会话',
        createdAt: now,
        updatedAt: now,
      ),
    ]);
    final container = ProviderContainer(
      overrides: [
        chatHistoryStoreProvider.overrideWithValue(store),
        aiSettingsProvider.overrideWith(
          () => _SettingsNotifier(const AISettings()),
        ),
      ],
    );
    addTearDown(container.dispose);

    await _pumpChat(tester, container);
    await tester.enterText(find.byType(TextField), '待删除草稿');
    await tester.tap(find.byTooltip('删除对话'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );

    await tester.enterText(find.byType(TextField), '发送后的新消息');
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await _pumpChat(tester, container);

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });
}
