import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/chat_message.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/services/ai_chat_service.dart';
import 'package:zendiary/views/chat/chat_view.dart';
import 'package:zendiary/views/settings/settings_view.dart';

class _SettingsNotifier extends AISettingsNotifier {
  _SettingsNotifier(this.value);
  final AISettings value;

  @override
  AISettings build() => value;
}

class _Transport implements AIChatTransport {
  const _Transport();
  @override
  Future<Map<String, dynamic>> complete({
    required AISettings settings,
    required Map<String, dynamic> body,
    ChatCancellationToken? cancellation,
  }) async => {
    'choices': [
      {
        'message': {'role': 'assistant', 'content': '我已经看到了这条消息。'},
      },
    ],
  };
}

class _Tools implements AIChatToolExecutor {
  const _Tools();
  @override
  List<Map<String, dynamic>> get toolDefinitions => const [];

  @override
  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> arguments,
  ) async => {'ok': true, 'summary': '完成'};

  @override
  Future<Map<String, dynamic>> undo(String changeId) async => {'ok': true};
}

class _FailingStore extends MemoryChatHistoryStore {
  @override
  Future<void> saveSessions(List<ChatSession> value) async {
    throw StateError('synthetic storage failure');
  }
}

class _ExplodingChatService extends AIChatService {
  _ExplodingChatService() : super(transport: const _Transport());

  @override
  Future<ChatRunResult> send({
    required ChatSession session,
    required String userText,
    required AISettings settings,
    required AIChatToolExecutor tools,
    ChatCancellationToken? cancellation,
    Future<void> Function(List<ChatMessage> messages)? onProgress,
  }) async {
    throw StateError('synthetic provider failure');
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required AISettings settings,
  MemoryChatHistoryStore? store,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        aiSettingsProvider.overrideWith(() => _SettingsNotifier(settings)),
        chatHistoryStoreProvider.overrideWithValue(
          store ?? MemoryChatHistoryStore(),
        ),
        chatTransportProvider.overrideWithValue(const _Transport()),
        chatToolExecutorProvider.overrideWithValue(const _Tools()),
      ],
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

  testWidgets('shows a calm settings entry when AI is not configured', (
    tester,
  ) async {
    await _pump(tester, settings: const AISettings());

    expect(find.text('想整理什么，直接告诉我'), findsOneWidget);
    expect(find.text('去设置 AI'), findsOneWidget);
    expect(find.text('告诉我你想安排、查询或修改什么…'), findsOneWidget);
  });

  testWidgets('sends a natural language message and keeps it in the chat', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: const AISettings(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'test-key',
        modelName: 'test-model',
        enabled: true,
      ),
    );

    await tester.enterText(find.byType(TextField), '帮我看看今天的安排');
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('帮我看看今天的安排').first, findsOneWidget);
    expect(find.text('我已经看到了这条消息。'), findsOneWidget);
  });

  testWidgets('Enter sends a message from the composer', (tester) async {
    await _pump(
      tester,
      settings: const AISettings(
        baseUrl: 'https://provider.example/v1',
        apiKey: 'test-key',
        modelName: 'test-model',
        enabled: true,
      ),
    );

    final field = find.byType(TextField);
    await tester.enterText(field, '第一行');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.text('第一行').first, findsOneWidget);
    expect(find.text('我已经看到了这条消息。'), findsOneWidget);
  });

  testWidgets('restores persisted sessions and can start another one', (
    tester,
  ) async {
    final store = MemoryChatHistoryStore([
      ChatSession(id: 'saved', title: '复习安排'),
    ]);
    await _pump(tester, settings: const AISettings(), store: store);

    expect(find.text('复习安排'), findsOneWidget);
    await tester.tap(find.text('新建对话'));
    await tester.pump();
    expect(find.text('还没有对话'), findsNothing);
    expect(store.sessions.length, 2);
  });

  testWidgets(
    'desktop history with messages has a real Material tile surface',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryChatHistoryStore([
        ChatSession(
          id: 'history-1',
          title: '今天的安排',
          messages: [ChatMessage.user(content: '列出今天的安排')],
        ),
        ChatSession(
          id: 'history-2',
          title: '课程提醒',
          messages: [ChatMessage.user(content: '添加课程提醒')],
        ),
      ]);
      await _pump(tester, settings: const AISettings(), store: store);

      expect(find.text('今天的安排'), findsOneWidget);
      expect(find.text('课程提醒'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps the latest chat in memory when history persistence fails',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          aiSettingsProvider.overrideWith(
            () => _SettingsNotifier(
              const AISettings(
                baseUrl: 'https://provider.example/v1',
                apiKey: 'test-key',
                modelName: 'test-model',
                enabled: true,
              ),
            ),
          ),
          chatHistoryStoreProvider.overrideWithValue(_FailingStore()),
          chatTransportProvider.overrideWithValue(const _Transport()),
          chatToolExecutorProvider.overrideWithValue(const _Tools()),
        ],
      );
      addTearDown(container.dispose);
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
      await tester.enterText(find.byType(TextField), '保留这条消息');
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      final chatState = container.read(chatControllerProvider);
      expect(chatState.busy, isFalse);
      expect(
        chatState.activeSession?.messages.map((message) => message.content),
        ['保留这条消息', '我已经看到了这条消息。'],
      );
      expect(find.textContaining('聊天记录暂时没有保存成功'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps progress when the provider throws and history also fails',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          aiSettingsProvider.overrideWith(
            () => _SettingsNotifier(
              const AISettings(
                baseUrl: 'https://provider.example/v1',
                apiKey: 'test-key',
                modelName: 'test-model',
                enabled: true,
              ),
            ),
          ),
          chatHistoryStoreProvider.overrideWithValue(_FailingStore()),
          aiChatServiceProvider.overrideWithValue(_ExplodingChatService()),
          chatToolExecutorProvider.overrideWithValue(const _Tools()),
        ],
      );
      addTearDown(container.dispose);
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
      await tester.enterText(find.byType(TextField), '保留失败前的输入');
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      final chatState = container.read(chatControllerProvider);
      expect(chatState.busy, isFalse);
      expect(chatState.activeSession?.messages.single.content, '保留失败前的输入');
      expect(find.textContaining('聊天记录暂时没有保存成功'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
