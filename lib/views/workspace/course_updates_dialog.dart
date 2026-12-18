import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../models/todo_task.dart';
import '../../providers/app_providers.dart';
import '../../services/course_update_service.dart';
import '../../services/local_data_service.dart';

Future<void> showCourseUpdates(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _CourseUpdatesDialog(),
);

class _CourseUpdatesDialog extends ConsumerStatefulWidget {
  const _CourseUpdatesDialog();
  @override
  ConsumerState<_CourseUpdatesDialog> createState() =>
      _CourseUpdatesDialogState();
}

class _CourseUpdatesDialogState extends ConsumerState<_CourseUpdatesDialog> {
  final input = TextEditingController();
  List<CourseUpdate>? preview;
  String? message;
  bool busy = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('核对课程更新'),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('导入核查后的课程更新，先查看变化再保存。完成状态、个人进度和排期会保留。'),
              const SizedBox(height: 8),
              const Text('这里不会自动连接课程平台。仅更新已有事项，日期仍以原平台为准。'),
              const SizedBox(height: 12),
              if (preview == null) ...[
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy ? null : _pick,
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('选择更新文件'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final todo
                    in ref
                        .watch(todoListProvider)
                        .where((t) => t.courseCode.isNotEmpty && !t.isArchived))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(todo.title),
                    subtitle: Text(
                      '${todo.context.informationStatus.label} · ${todo.context.verifiedAt == null ? '尚未记录核查日期' : '核查于 ${DateFormat('M/d').format(todo.context.verifiedAt!)}'}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final update = await showDialog<Map<String, dynamic>>(
                        context: context,
                        builder: (_) => _CourseFactEditor(todo: todo),
                      );
                      if (update == null || !mounted) return;
                      input.text = jsonEncode({
                        'updates': [update],
                      });
                      _preview();
                    },
                  ),
              ] else ...[
                Text('共 ${preview!.length} 项变化'),
                for (final update in preview!)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            update.before.title,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          for (final change in update.differences)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(change),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(message!),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        if (preview != null)
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    preview = null;
                    message = null;
                  }),
            child: const Text('返回修改'),
          ),
        if (preview != null)
          FilledButton(
            onPressed: busy ? null : _apply,
            child: Text(busy ? '保存中…' : '确认保存'),
          ),
      ],
    ),
  );

  Future<void> _pick() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (picked == null || !mounted) return;
      final file = picked.files.single;
      if (file.size > 1024 * 1024 || file.bytes == null) {
        throw const FormatException('请选择小于 1 MB 的更新文件');
      }
      input.text = utf8.decode(file.bytes!);
      _preview();
    } catch (_) {
      if (mounted) setState(() => message = '更新文件无法读取，请检查格式与大小。');
    }
  }

  void _preview() {
    try {
      final changes = CourseUpdateService.preview(
        input.text,
        ref.read(todoListProvider),
      );
      setState(() {
        message = changes.isEmpty ? '与当前记录相同，没有需要保存的变化。' : null;
        preview = changes.isEmpty ? null : changes;
      });
    } catch (error) {
      setState(() => message = '无法预览：$error');
    }
  }

  Future<void> _apply() async {
    setState(() {
      busy = true;
      message = null;
    });
    var saved = 0;
    try {
      final current = {
        for (final todo in ref.read(todoListProvider)) todo.id: todo,
      };
      final updates = <TodoTask>[];
      for (final update in preview!) {
        final todo = current[update.before.id];
        if (todo == null || update.conflictsWith(todo)) {
          throw StateError('预览后事项有变化，请返回重新预览');
        }
        updates.add(update.merge(todo, DateTime.now()));
      }
      await LocalDataService.exportBackup();
      if (!mounted) return;
      // Recheck after backup, which yields and could allow another edit.
      final latest = {
        for (final todo in ref.read(todoListProvider)) todo.id: todo,
      };
      for (final update in preview!) {
        final todo = latest[update.before.id];
        if (todo == null || update.conflictsWith(todo)) {
          throw StateError('事项已变化，请重新预览');
        }
      }
      for (final update in preview!) {
        final todo = ref
            .read(todoListProvider)
            .firstWhere((t) => t.id == update.before.id);
        await ref
            .read(todoListProvider.notifier)
            .saveTodo(update.merge(todo, DateTime.now()));
        saved++;
      }
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已更新 $saved 项课程信息，更新前已备份')));
      }
    } catch (error) {
      if (mounted) setState(() => message = '已保存 $saved 项，其余尚未保存：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class _CourseFactEditor extends StatefulWidget {
  final TodoTask todo;
  const _CourseFactEditor({required this.todo});
  @override
  State<_CourseFactEditor> createState() => _CourseFactEditorState();
}

class _CourseFactEditorState extends State<_CourseFactEditor> {
  late final title = TextEditingController(text: widget.todo.title);
  late final source = TextEditingController(
    text: widget.todo.context.sourceUrl,
  );
  late final note = TextEditingController(text: widget.todo.context.sourceNote);
  late DateTime? opening = widget.todo.opensAt;
  late DateTime? deadline = widget.todo.deadline;
  late InformationStatus status = widget.todo.context.informationStatus;
  bool checked = false;
  String? error;

  @override
  void dispose() {
    title.dispose();
    source.dispose();
    note.dispose();
    super.dispose();
  }

  Widget dateField(
    String label,
    DateTime? date,
    void Function(DateTime?) change,
  ) => Row(
    children: [
      Expanded(
        child: TextButton.icon(
          icon: const Icon(Icons.calendar_today_outlined, size: 16),
          label: Text(
            '$label：${date == null ? '未公布' : DateFormat('yyyy/M/d HH:mm').format(date)}',
          ),
          onPressed: () async {
            final day = await showDatePicker(
              context: context,
              firstDate: DateTime(2000),
              lastDate: DateTime(2200),
              initialDate: date ?? DateTime.now(),
            );
            if (day == null || !mounted) return;
            final time = await showTimePicker(
              context: context,
              initialTime: date == null
                  ? const TimeOfDay(hour: 23, minute: 59)
                  : TimeOfDay.fromDateTime(date),
            );
            if (time != null) {
              change(
                DateTime(day.year, day.month, day.day, time.hour, time.minute),
              );
            }
          },
        ),
      ),
      if (date != null)
        IconButton(
          tooltip: '清除$label',
          onPressed: () => change(null),
          icon: const Icon(Icons.close),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('核对课程信息'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: title,
              decoration: const InputDecoration(labelText: '事项名称'),
            ),
            const SizedBox(height: 12),
            dateField(
              '开放时间',
              opening,
              (value) => setState(() => opening = value),
            ),
            dateField(
              '截止时间',
              deadline,
              (value) => setState(() => deadline = value),
            ),
            DropdownButtonFormField<InformationStatus>(
              initialValue: status,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '确认程度'),
              items: InformationStatus.values
                  .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
                  .toList(),
              onChanged: (value) => setState(() => status = value!),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: source,
              decoration: const InputDecoration(labelText: '来源链接（可留空）'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: note,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: '来源说明 / 尚待确认的内容'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('我今天已核查这条信息'),
              value: checked,
              onChanged: (value) => setState(() => checked = value!),
            ),
            if (error != null) Text(error!),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final old = widget.todo;
          final factsChanged =
              title.text.trim() != old.title ||
              opening != old.opensAt ||
              deadline != old.deadline ||
              source.text.trim() != old.context.sourceUrl ||
              note.text.trim() != old.context.sourceNote ||
              status != old.context.informationStatus;
          if (status == InformationStatus.confirmed &&
              factsChanged &&
              !checked) {
            setState(() => error = '请先核查来源，再勾选今天已核查。');
            return;
          }
          Navigator.pop(context, <String, dynamic>{
            'id': old.id,
            'title': title.text.trim(),
            'opensAt': opening?.toIso8601String(),
            'deadline': deadline?.toIso8601String(),
            'informationStatus': status.name,
            'sourceUrl': source.text.trim(),
            'sourceNote': note.text.trim(),
            'verifiedAt': checked
                ? DateTime.now().toIso8601String()
                : old.context.verifiedAt?.toIso8601String(),
          });
        },
        child: const Text('查看变化'),
      ),
    ],
  );
}
