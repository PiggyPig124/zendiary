import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/change_record.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/notebook_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/change_log_provider.dart';
import 'package:zendiary/providers/notebook_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/change_log_service.dart';
import 'package:zendiary/services/sync_models.dart';
import 'package:zendiary/services/sync_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';
import 'package:zendiary/services/workspace_repository.dart';

/// Holds each stage independently, so a missing await cannot pass just because
/// the real filesystem happened to be fast.
class _ControlledBox implements Box<dynamic> {
  final Box backing;
  final calls = <String>[];
  Completer<void>? writeGate, flushGate;
  bool failPut = false;
  bool failNextFlush = false;
  _ControlledBox(this.backing);

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      backing.get(key, defaultValue: defaultValue);
  @override
  Iterable<dynamic> get values => backing.values;

  @override
  Future<void> put(dynamic key, dynamic value) async {
    calls.add('put');
    await writeGate?.future;
    if (failPut) throw StateError('simulated disk failure');
    await backing.put(key, value);
  }

  @override
  Future<void> delete(dynamic key) async {
    calls.add('delete');
    await writeGate?.future;
    await backing.delete(key);
  }

  @override
  Future<void> flush() async {
    calls.add('flush');
    if (failNextFlush) {
      failNextFlush = false;
      throw StateError('flush failed');
    }
    await flushGate?.future;
    await backing.flush();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory directory;
  late ProviderContainer container;
  late Box settings;
  late WorkspaceRepository repo;
  late WorkspaceActionService actions;

  void bind({_ControlledBox? todos, _ControlledBox? reminders}) {
    container = ProviderContainer(
      overrides: [
        workspaceRepositoryProvider.overrideWith(
          (ref) =>
              WorkspaceRepository(ref, todoBox: todos, reminderBox: reminders),
        ),
      ],
    );
    repo = container.read(workspaceRepositoryProvider);
    actions = container.read(workspaceActionServiceProvider);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-phase1-test-');
    Hive.init(directory.path);
    for (final name in {
      ...syncBoxes,
      DBService.settingsBoxName,
      syncStateBoxName,
    }) {
      await Hive.openBox(name);
    }
    settings = Hive.box(DBService.settingsBoxName);
    bind();
  });
  tearDown(() async {
    await repo.drainPendingWrites();
    container.dispose();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  List<ChangeLogEntry> history() => ChangeLogService.readAll(settings);
  TodoTask todo(String id) =>
      TodoTask(id: id, title: 'Task $id', createdAt: DateTime(2026, 12, 1));

  test('two failed saves of one row do not resurrect an optimistic edit', () async {
    final original = todo('one');
    await repo.putTodo(original);
    container.dispose();
    final failingHistory = _ControlledBox(settings)..failPut=true;
    container = ProviderContainer(overrides:[
      workspaceRepositoryProvider.overrideWith((ref)=>WorkspaceRepository(ref,settingsBox:failingHistory)),
    ]);
    repo=container.read(workspaceRepositoryProvider);
    final notifier=container.read(todoListProvider.notifier);
    notifier.editTitle(original.id,'first');
    notifier.editTitle(original.id,'second');
    await repo.drainPendingWrites();
    expect(container.read(todoListProvider).single.title,original.title);
    expect(repo.todoBox.get(original.id),original.toJson());
    expect(history(),isEmpty);
  });

  test(
    'concurrent history writers preserve both entries and compensate a failed flush',
    () async {
      final controlled = _ControlledBox(settings)..writeGate = Completer();
      final writes = [
        for (final source in [ChangeSource.sync, ChangeSource.manual])
          ChangeLogService.append(
            settingsBox: controlled,
            source: source,
            operation: 'update',
            type: 'note',
            id: source.wireName,
            records: [],
            summary: source.label,
          ),
      ];
      controlled.writeGate!.complete();
      await Future.wait(writes);
      expect(history().map((e) => e.source), [
        ChangeSource.manual,
        ChangeSource.sync,
      ]);
      container.dispose();
      controlled.failNextFlush = true;
      container = ProviderContainer(
        overrides: [
          workspaceRepositoryProvider.overrideWith(
            (ref) => WorkspaceRepository(ref, settingsBox: controlled),
          ),
        ],
      );
      repo = container.read(workspaceRepositoryProvider);
      final task = container
          .read(todoListProvider.notifier)
          .addTodo('will roll back');
      await repo.drainPendingWrites();
      expect(history(), hasLength(2));
      expect(container.read(todoListProvider), isEmpty);
      expect(repo.todoBox.get(task.id), isNull);
      expect(container.read(lastWriteErrorProvider), contains('flush failed'));
    },
  );

  test(
    'source scopes survive await, nest, and do not leak to other callers',
    () async {
      final resume = Completer<void>();
      final outer = repo.runInActionScope(ChangeSource.agentCli, () async {
        await resume.future;
        expect(repo.currentActionSource, ChangeSource.agentCli);
        repo.runSyncInActionScope(ChangeSource.sync, () {
          expect(repo.currentActionSource, ChangeSource.sync);
        });
        expect(repo.currentActionSource, ChangeSource.agentCli);
      });
      expect(repo.isInActionScope, false);
      resume.complete();
      await outer;
      expect(repo.currentActionSource, isNull);
    },
  );

  test(
    'put and delete wait for both the write and the requested flush',
    () async {
      container.dispose();
      final box = _ControlledBox(Hive.box(DBService.todoBoxName));
      bind(todos: box);
      for (final operation in ['put', 'delete']) {
        box.calls.clear();
        box.writeGate = Completer();
        box.flushGate = Completer();
        var done = false;
        final write =
            (operation == 'put'
                    ? repo.putTodo(todo('1'), flush: true)
                    : repo.deleteTodo('1', flush: true))
                .then((_) => done = true);
        expect(box.calls, [operation]);
        expect(done, isFalse);
        box.writeGate!.complete();
        while (!box.calls.contains('flush')) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(done, isFalse);
        box.flushGate!.complete();
        await write;
        expect(done, isTrue);
      }
    },
  );

  test(
    'failed child write rolls back optimistic task, rule and durable task',
    () async {
      container.dispose();
      final reminders = _ControlledBox(Hive.box(DBService.reminderRuleBoxName))
        ..failPut = true;
      bind(reminders: reminders);
      final task = container
          .read(todoListProvider.notifier)
          .addTodo('draft', deadline: DateTime(2026, 12, 15));
      expect(container.read(todoListProvider).single.id, task.id);
      await repo.drainPendingWrites();
      expect(container.read(todoListProvider), isEmpty);
      expect(container.read(reminderRuleProvider), isEmpty);
      expect(repo.todoBox.get(task.id), isNull);
      expect(
        container.read(lastWriteErrorProvider),
        contains('simulated disk failure'),
      );
      expect(history(), isEmpty);
    },
  );

  test(
    'awaited save rejects a failed disk write without changing the task',
    () async {
      final original = todo('one');
      await repo.putTodo(original);
      container.dispose();
      bind(
        todos: _ControlledBox(Hive.box(DBService.todoBoxName))..failPut = true,
      );
      await expectLater(
        container
            .read(todoListProvider.notifier)
            .saveTodo(original.copyWith(title: 'lost')),
        throwsStateError,
      );
      expect(container.read(todoListProvider).single.title, original.title);
      expect(
        container.read(lastWriteErrorProvider),
        contains('simulated disk failure'),
      );
      expect(history(), isEmpty);
    },
  );

  test(
    'sources round trip, filter and default legacy rows to app_ai',
    () async {
      for (final source in ChangeSource.values) {
        await ChangeLogService.append(
          settingsBox: settings,
          source: source,
          operation: 'update',
          type: 'todo',
          id: source.wireName,
          records: [],
          summary: source.label,
        );
      }
      final legacy = history().first.toJson()
        ..remove('source')
        ..['id'] = 'legacy';
      await settings.put(ChangeLogService.storageKey, [
        legacy,
        ...history().map((e) => e.toJson()),
      ]);
      await settings.close();
      settings = await Hive.openBox(DBService.settingsBoxName);
      expect(history().first.source, ChangeSource.appAi);
      expect(ChangeSource.fromWire('unknown'), ChangeSource.appAi);
      for (final source in ChangeSource.values) {
        final rows = ChangeLogService.list(
          settingsBox: settings,
          source: source,
        );
        expect(rows.length, source == ChangeSource.appAi ? 2 : 1);
        expect(rows.last.id, source.wireName);
      }
      expect(
        ChangeLogService.list(settingsBox: settings, limit: 1).single.id,
        'legacy',
      );
    },
  );

  test(
    'history is bounded and its provider reacts only to change log writes',
    () async {
      final revision = container.read(changeLogRevisionProvider);
      expect(container.read(changeLogProvider), isEmpty);
      await settings.put('unrelated', true);
      expect(container.read(changeLogRevisionProvider), revision);
      final sample = await ChangeLogService.append(
        settingsBox: settings,
        source: ChangeSource.manual,
        operation: 'update',
        type: 'note',
        id: 'seed',
        records: [],
        summary: 'seed',
      );
      await ChangeLogService.writeAll(
        settings,
        List.filled(ChangeLogService.maxEntries, sample),
      );
      final latest = await ChangeLogService.append(
        settingsBox: settings,
        source: ChangeSource.sync,
        operation: 'sync',
        type: 'todo',
        id: 'new',
        records: [],
        summary: 'new',
      );
      expect(container.read(changeLogProvider).first.changeId, latest.changeId);
      expect(history(), hasLength(200));
      container.dispose();
      await settings.close();
      bind();
      expect(container.read(changeLogProvider), isEmpty);
    },
  );

  test(
    'manual edits group reminders; a deleted task and its source can be restored',
    () async {
      final todos = container.read(todoListProvider.notifier);
      final draft = DiaryEntry(
        id: 'draft',
        content: 'capture',
        timestamp: DateTime(2026),
      );
      await repo.putDiary(draft);
      final task = todos.addTodo(
        'work',
        sourceEntryId: draft.id,
        opensAt: DateTime(2026, 12, 2),
        deadline: DateTime(2026, 12, 3),
      );
      await repo.drainPendingWrites();
      expect(history().single.records.map((r) => r.type), [
        'todo',
        'reminder',
        'reminder',
      ]);
      todos.editTitle(task.id, 'changed');
      await repo.drainPendingWrites();
      expect(history(), hasLength(2));
      expect(history().first.records, hasLength(3));
      await todos.deleteTodoPersisted(task.id);
      expect(history(), hasLength(3));
      final deletion = history().first;
      expect(deletion.source, ChangeSource.manual);
      expect(deletion.after, isNull);
      expect(deletion.records.map((r) => r.type), contains('draft'));
      expect((await actions.undo(deletion.changeId))['ok'], true);
      expect(container.read(todoListProvider).single.title, 'changed');
      expect(container.read(allEntriesProvider).single.id, 'draft');
      expect(
        container.read(reminderRuleProvider).every((r) => r.isActive),
        true,
      );
      expect(history(), hasLength(3));
      expect(history().first.undoneAt, isNotNull);
    },
  );

  test(
    'standalone notebook, diary and reminder deletions undo without another entry',
    () async {
      final notes = container.read(notebookListProvider.notifier);
      final diaries = container.read(allEntriesProvider.notifier);
      final reminders = container.read(reminderRuleProvider.notifier);
      final note = NotebookEntry(id: 'notebook', title: 'title');
      await notes.addNotePersisted(note);
      final event = diaries.addEvent('class', DateTime(2026, 12, 10))!;
      final rule = ReminderRule(
        id: 'rule',
        title: 'notice',
        targetType: 'custom',
      );
      reminders.addRule(rule);
      await repo.drainPendingWrites();
      expect(history(), hasLength(3));
      final removals = <void Function()>[
        () => notes.deleteNote(note.id),
        () => diaries.deleteEntry(event.id),
        () => reminders.deleteRule(rule.id),
      ];
      for (final remove in removals) {
        final count = history().length;
        remove();
        await repo.drainPendingWrites();
        final entry = history().first;
        expect(entry.source, ChangeSource.manual);
        expect(entry.records, hasLength(1));
        expect(entry.after, isNull);
        expect((await actions.undo(entry.changeId))['ok'], true);
        expect(history(), hasLength(count + 1));
      }
      expect(
        container.read(notebookListProvider).single.toJson(),
        note.toJson(),
      );
      expect(
        container.read(allEntriesProvider).single.toJson(),
        event.toJson(),
      );
      expect(
        container.read(reminderRuleProvider).single.toJson(),
        rule.toJson(),
      );
    },
  );

  for (final source in [ChangeSource.appAi, ChangeSource.agentCli]) {
    test(
      '${source.wireName} tool execution and undo create no extra manual edits',
      () async {
        final reply = await actions.execute('create_item', {
          'type': 'todo',
          'title': 'created',
          'deadline': '2026-12-25T12:00:00',
        }, source: source);
        expect(reply['ok'], true);
        final change = history().single;
        expect(change.source, source);
        expect(change.records, hasLength(2));
        final listed = await actions.execute('list_changes', {
          'source': source.wireName,
        });
        final row = (listed['data'] as List).single;
        expect(row['source'], source.wireName);
        expect(row['sourceLabel'], source.label);
        expect(
          (await actions.execute('list_changes', {'source': 'manual'}))['data'],
          isEmpty,
        );
        expect((await actions.undo(change.changeId))['ok'], true);
        expect(container.read(todoListProvider).single.isArchived, true);
        expect(history().single.undone, true);
      },
    );
  }

  test(
    'undo refuses the whole change when only a related reminder changed',
    () async {
      final task = todo('t').copyWith(deadline: DateTime(2026, 12, 17));
      await container.read(todoListProvider.notifier).createTodo(task);
      final first = history().single;
      container
          .read(reminderRuleProvider.notifier)
          .disableRule(container.read(reminderRuleProvider).single.id);
      expect((await actions.undo(first.changeId))['ok'], false);
      expect(container.read(todoListProvider).single.isArchived, false);
      expect(history().last.undone, false);
    },
  );

  test(
    'recovery logs only applied differences and sync undo restores deleted data',
    () async {
      final original = todo('deleted');
      final changed = todo('changed locally');
      final same = todo('unchanged');
      await repo.putTodos([original, changed, same]);
      final notes = NotebookEntry(id: 'new', title: 'remote note').toJson();
      final stateBox = Hive.box(syncStateBoxName);
      Map<String, dynamic> row(String box, String id, dynamic value) => {
        'box': box,
        'id': id,
        'data': value,
      };
      final changes = [
        (
          row(DBService.todoBoxName, original.id, original.toJson()),
          row(DBService.todoBoxName, original.id, null),
        ),
        (
          row(DBService.todoBoxName, changed.id, null),
          row(DBService.todoBoxName, changed.id, original.toJson()),
        ),
        (
          row(DBService.todoBoxName, same.id, same.toJson()),
          row(DBService.todoBoxName, same.id, same.toJson()),
        ),
        (
          row(DBService.noteBoxName, 'new', null),
          row(DBService.noteBoxName, 'new', notes),
        ),
      ];
      await stateBox.put('journal', {
        'before': {for (final pair in changes) pair.$1['id']: pair.$1},
        'after': {for (final pair in changes) pair.$2['id']: pair.$2},
        'state': <String, dynamic>{},
      });
      final sync = SyncService(
        boxes: {for (final name in syncBoxes) name: Hive.box(name)},
        stateBox: stateBox,
        onRecordsApplied: (records) async {
          expect(records.map((r) => r['id']), ['deleted', 'new']);
          await recordSyncChanges(settings, records);
        },
      );
      await sync.recover();
      await sync.recover();
      final entry = history().single;
      expect(entry.source, ChangeSource.sync);
      expect(entry.records, hasLength(2));
      expect(repo.todoBox.get(original.id), isNull);
      expect((await actions.undo(entry.changeId))['ok'], true);
      expect(repo.todoBox.get(original.id), original.toJson());
      expect(repo.todoBox.get(changed.id), changed.toJson());
      expect(container.read(notebookListProvider).single.isArchived, true);
      expect(history().single.undone, true);
    },
  );
}
