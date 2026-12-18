import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/workspace_action_service.dart';
import 'package:zendiary/models/change_record.dart';
import 'package:zendiary/views/reminder/reminder_editor.dart';
import 'package:zendiary/views/reminder/reminder_manager_view.dart';
import 'package:zendiary/views/workspace/item_reminders_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zendiary-reminder-ui-');
    Hive.init(directory.path);
    await Hive.openBox(DBService.settingsBoxName);
    await Hive.openBox(DBService.diaryBoxName);
    await Hive.openBox(DBService.todoBoxName);
    await Hive.openBox(DBService.noteBoxName);
    await Hive.openBox(DBService.reminderRuleBoxName);
  });

  tearDown(() async {
    await Hive.close();
    if (directory.existsSync()) await directory.delete(recursive: true);
  });

  Future<void> pumpManager(
    WidgetTester tester, {
    List<ReminderRule> initialRules = const [],
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          reminderRuleProvider.overrideWith(
            () => _MemoryReminderNotifier(initialRules),
          ),
          workspaceActionServiceProvider.overrideWith(
            (ref) => _FakeWorkspaceActionService(ref),
          ),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: const Scaffold(body: ReminderManagerView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> createReminderFromManager(
    WidgetTester tester,
    String title,
  ) async {
    await tester.tap(find.widgetWithText(FilledButton, '添加提醒').first);
    await tester.pumpAndSettle();
    final titleField = find
        .descendant(
          of: find.byType(ReminderEditor),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(titleField, title);
    final save = find.text('创建提醒');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
  }

  testWidgets('390 宽管理页可连续添加两条提醒而不覆盖', (tester) async {
    await pumpManager(tester);
    await createReminderFromManager(tester, '第一轮提醒');
    await createReminderFromManager(tester, '第二轮提醒');

    expect(find.text('第一轮提醒'), findsOneWidget);
    expect(find.text('第二轮提醒'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('管理页可以编辑、暂停和恢复同一条提醒', (tester) async {
    final rule = ReminderRule(
      id: 'manual-ui-rule',
      title: '原来的提醒',
      anchorTime: DateTime.now().add(const Duration(hours: 1)),
      advanceMinutes: const [0, 15],
    );
    await pumpManager(tester, initialRules: [rule]);
    expect(find.text('原来的提醒'), findsOneWidget);

    await tester.tap(find.byTooltip('更多操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('暂停提醒'));
    await tester.pumpAndSettle();
    expect(find.text('原来的提醒'), findsNothing);

    await tester.tap(find.textContaining('已暂停').first);
    await tester.pumpAndSettle();
    expect(find.text('原来的提醒'), findsOneWidget);
    await tester.tap(find.byTooltip('更多操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复提醒'));
    await tester.pumpAndSettle();
    expect(find.text('原来的提醒'), findsNothing);

    await tester.tap(find.textContaining('进行中').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('原来的提醒'));
    await tester.pumpAndSettle();
    final titleField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '提醒内容',
    );
    await tester.enterText(titleField, '改过的提醒');
    final save = find.text('保存提醒');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('改过的提醒'), findsOneWidget);
    expect(find.text('原来的提醒'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('事项详情可以新增第二轮提醒并保留第一轮', (tester) async {
    final todo = TodoTask(
      id: 'detail-manual-todo',
      title: '复习离散数学',
      createdAt: DateTime.now(),
      scheduledAt: DateTime.now().add(const Duration(hours: 1)),
    );
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          reminderRuleProvider.overrideWith(
            () => _MemoryReminderNotifier(const []),
          ),
          workspaceActionServiceProvider.overrideWith(
            (ref) => _FakeWorkspaceActionService(ref),
          ),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(
            body: ItemRemindersPanel(
              targetType: 'todo',
              targetId: todo.id,
              itemTitle: todo.title,
              defaultAnchorTime: todo.scheduledAt,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加提醒'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(ReminderEditor),
            matching: find.byType(TextField),
          )
          .first,
      '先看第一节',
    );
    final firstSave = find.text('创建提醒');
    await tester.ensureVisible(firstSave);
    await tester.tap(firstSave);
    await tester.pumpAndSettle();
    expect(find.text('先看第一节'), findsOneWidget);

    final addAgain = find.text('再加一次提醒');
    await tester.ensureVisible(addAgain);
    await tester.tap(addAgain);
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(ReminderEditor),
            matching: find.byType(TextField),
          )
          .first,
      '再看第二节',
    );
    final secondSave = find.text('创建提醒');
    await tester.ensureVisible(secondSave);
    await tester.tap(secondSave);
    await tester.pumpAndSettle();
    expect(find.text('先看第一节'), findsOneWidget);
    expect(find.text('再看第二节'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _MemoryReminderNotifier extends ReminderRuleNotifier {
  _MemoryReminderNotifier(this._initial);

  final List<ReminderRule> _initial;

  @override
  List<ReminderRule> build() => List<ReminderRule>.of(_initial);

  @override
  void addRule(ReminderRule rule) {
    state = [rule, ...state];
  }

  @override
  void updateRule(ReminderRule rule) {
    final index = state.indexWhere((item) => item.id == rule.id);
    if (index == -1) return;
    state = [...state.sublist(0, index), rule, ...state.sublist(index + 1)];
  }
}

class _FakeWorkspaceActionService extends WorkspaceActionService {
  _FakeWorkspaceActionService(super.ref);

  @override
  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> args, {
    ChangeSource source = ChangeSource.appAi,
  }) async {
    final notifier = ref.read(reminderRuleProvider.notifier);
    switch (name) {
      case 'create_reminder':
        final title = args['title']?.toString().trim() ?? '';
        final anchor = DateTime.tryParse(args['anchorTime']?.toString() ?? '');
        if (title.isEmpty || anchor == null) {
          return {'ok': false, 'error': 'invalid test reminder'};
        }
        final rule = ReminderRule(
          title: title,
          targetType: args['targetType']?.toString() ?? 'standalone',
          targetId: args['targetId']?.toString(),
          anchorTime: anchor,
          advanceMinutes: _intList(args['advanceMinutes']),
          scheduleType: args['scheduleType']?.toString() ?? 'once',
          scheduleInterval:
              int.tryParse(args['scheduleInterval']?.toString() ?? '') ?? 1,
          byDay: _intListOrNull(args['byDay']),
          byMonthDay: _intListOrNull(args['byMonthDay']),
          endDate: DateTime.tryParse(args['endDate']?.toString() ?? ''),
          status: args['status']?.toString() ?? 'active',
          disturbanceLevel: args['disturbanceLevel']?.toString() ?? 'normal',
          note: '自定义提醒',
        );
        notifier.addRule(rule);
        return {'ok': true, 'changeId': 'test-create'};
      case 'update_reminder':
        final id = args['id']?.toString();
        if (id == null) return {'ok': false, 'error': 'missing id'};
        final current = notifier.state.cast<ReminderRule?>().firstWhere(
          (rule) => rule?.id == id,
          orElse: () => null,
        );
        if (current == null) return {'ok': false, 'error': 'not found'};
        final updated = current.copyWith(
          title: args['title']?.toString(),
          targetType: args['targetType']?.toString(),
          targetId: args['targetId']?.toString(),
          clearTargetId:
              args.containsKey('targetId') && args['targetId'] == null,
          anchorTime: DateTime.tryParse(args['anchorTime']?.toString() ?? ''),
          advanceMinutes: args.containsKey('advanceMinutes')
              ? _intList(args['advanceMinutes'])
              : null,
          scheduleType: args['scheduleType']?.toString(),
          scheduleInterval: int.tryParse(
            args['scheduleInterval']?.toString() ?? '',
          ),
          byDay: _intListOrNull(args['byDay']),
          clearByDay: args.containsKey('byDay') && args['byDay'] == null,
          byMonthDay: _intListOrNull(args['byMonthDay']),
          clearByMonthDay:
              args.containsKey('byMonthDay') && args['byMonthDay'] == null,
          endDate: DateTime.tryParse(args['endDate']?.toString() ?? ''),
          clearEndDate: args.containsKey('endDate') && args['endDate'] == null,
          status: args['status']?.toString(),
          disturbanceLevel: args['disturbanceLevel']?.toString(),
        );
        notifier.updateRule(updated);
        return {'ok': true, 'changeId': 'test-update'};
      case 'archive_reminder':
        final id = args['id']?.toString();
        final current = notifier.state.cast<ReminderRule?>().firstWhere(
          (rule) => rule?.id == id,
          orElse: () => null,
        );
        if (current == null) return {'ok': false, 'error': 'not found'};
        notifier.updateRule(current.copyWith(status: 'archived'));
        return {'ok': true, 'changeId': 'test-archive'};
      default:
        return {'ok': false, 'error': 'unsupported test action'};
    }
  }

  static List<int> _intList(dynamic value) {
    if (value is! List) return const [];
    return value
        .map((item) => int.tryParse(item.toString()))
        .whereType<int>()
        .toSet()
        .toList();
  }

  static List<int>? _intListOrNull(dynamic value) {
    if (value == null) return null;
    final values = _intList(value);
    return values.isEmpty ? null : values;
  }
}
