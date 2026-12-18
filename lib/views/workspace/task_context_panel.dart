import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';
import '../../providers/app_providers.dart';
import '../../services/course_update_service.dart';
import 'task_context_summary.dart';

Future<void> openTaskResource(BuildContext context, String value) async {
  final web = CourseUpdateService.isWebUrl(value);
  final local =
      Platform.isWindows &&
      (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value) || value.startsWith(r'\\'));
  try {
    if (web || local) {
      final uri = web ? Uri.parse(value) : Uri.file(value, windows: true);
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    }
  } catch (_) {
    // A desktop file may be unavailable on a phone or after a move.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(web ? '链接暂时无法打开' : '此设备无法打开这个文件路径，可复制后查找'),
      action: SnackBarAction(
        label: '复制',
        onPressed: () {
          Clipboard.setData(ClipboardData(text: value));
        },
      ),
    ),
  );
}

class TaskContextPanel extends ConsumerWidget {
  final String todoId;
  final TaskContextSection section;
  const TaskContextPanel({
    super.key,
    required this.todoId,
    this.section = TaskContextSection.both,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todo = ref
        .watch(todoListProvider)
        .where((t) => t.id == todoId)
        .firstOrNull;
    if (todo == null) return const SizedBox.shrink();
    return TaskContextSummary(
      todo: todo,
      section: section,
      onProgress: () => _edit(context, ref, todo, false),
      onSource: () => _edit(context, ref, todo, true),
      onOpenResource: (value) => openTaskResource(context, value),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    TodoTask todo,
    bool source,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _ContextEditor(
        todo: todo,
        source: source,
        onSave: (result) async {
          final current = ref
              .read(todoListProvider)
              .where((t) => t.id == todo.id)
              .firstOrNull;
          if (current == null) throw StateError('事项已移除');
          final next = source
              ? current.context.copyWith(
                  course: result.course,
                  informationStatus: result.informationStatus,
                  verifiedAt: result.verifiedAt,
                  sourceUrl: result.sourceUrl,
                  sourceNote: result.sourceNote,
                )
              : current.context.copyWith(
                  progress: result.progress,
                  nextStep: result.nextStep,
                  resources: result.resources,
                  progressUpdatedAt: result.progressUpdatedAt,
                );
          await ref
              .read(todoListProvider.notifier)
              .saveTodo(current.copyWith(context: next));
        },
      ),
    );
    if (result != true || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(source ? '来源信息已保存' : '进度已保存，下次可以接着做')),
    );
  }
}

class _ContextEditor extends StatefulWidget {
  final TodoTask todo;
  final bool source;
  final Future<void> Function(TaskContext) onSave;
  const _ContextEditor({
    required this.todo,
    required this.source,
    required this.onSave,
  });
  @override
  State<_ContextEditor> createState() => _ContextEditorState();
}

class _ContextEditorState extends State<_ContextEditor> {
  late final progress = TextEditingController(
    text: widget.todo.context.progress,
  );
  late final nextStep = TextEditingController(
    text: widget.todo.context.nextStep,
  );
  late final resources = TextEditingController(
    text: widget.todo.context.resources.join('\n'),
  );
  late final course = TextEditingController(text: widget.todo.courseCode);
  late final url = TextEditingController(text: widget.todo.context.sourceUrl);
  late final note = TextEditingController(text: widget.todo.context.sourceNote);
  late InformationStatus status = widget.todo.context.informationStatus;
  bool checkedToday = false;
  String? error;
  bool saving = false;

  Future<void> save(TaskContext value) async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.onSave(value);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => error = '没有保存成功，输入已保留，请重试。');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      progress,
      nextStep,
      resources,
      course,
      url,
      note,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget field(
    TextEditingController controller,
    String label, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      controller: controller,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 6,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      title: Text(widget.source ? '来源与核查' : '记录进度'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.source
                ? [
                    field(course, '课程代码（可留空）'),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<InformationStatus>(
                      initialValue: status,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '确认程度'),
                      items: InformationStatus.values
                          .map(
                            (s) => DropdownMenuItem(
                              value: s,
                              child: Text(s.label),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => setState(() => status = value!),
                    ),
                    field(url, '来源链接（可留空）'),
                    field(note, '来源说明 / 尚待确认的内容', lines: 2),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('我今天已核查这条信息'),
                      value: checkedToday,
                      onChanged: (value) =>
                          setState(() => checkedToday = value!),
                    ),
                    if (widget.todo.context.verifiedAt != null)
                      Text(
                        '上次核查 ${DateFormat('yyyy/M/d').format(widget.todo.context.verifiedAt!)}',
                        style: ZenTheme.labelSmall,
                      ),
                    if (error != null)
                      Text(error!, style: const TextStyle(color: Colors.red)),
                  ]
                : [
                    field(progress, '上次做到哪里', lines: 2),
                    field(nextStep, '下次想接着做什么（可留空）', lines: 2),
                    field(resources, '材料链接或本机文件路径，每行一项', lines: 3),
                    const SizedBox(height: 8),
                    const Text('本机文件路径仅在存有该文件的设备上可打开。'),
                    if (error != null) Text(error!),
                  ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: saving
              ? null
              : () {
                  if (widget.source) {
                    if (url.text.trim().isNotEmpty &&
                        !CourseUpdateService.isWebUrl(url.text.trim())) {
                      setState(() => error = '来源链接请填写完整的 http 或 https 地址');
                      return;
                    }
                    final changed =
                        status != widget.todo.context.informationStatus ||
                        url.text.trim() != widget.todo.context.sourceUrl ||
                        note.text.trim() != widget.todo.context.sourceNote;
                    if (status == InformationStatus.confirmed &&
                        ((changed && !checkedToday) ||
                            (!checkedToday &&
                                widget.todo.context.verifiedAt == null) ||
                            (url.text.trim().isEmpty &&
                                note.text.trim().isEmpty))) {
                      setState(() => error = '标记已确认时，请填写来源并勾选今天已核查');
                      return;
                    }
                    save(
                      widget.todo.context.copyWith(
                        course: course.text.trim().toUpperCase(),
                        informationStatus: status,
                        sourceUrl: url.text.trim(),
                        sourceNote: note.text.trim(),
                        verifiedAt: checkedToday ? DateTime.now() : null,
                      ),
                    );
                  } else {
                    save(
                      widget.todo.context.copyWith(
                        progress: progress.text.trim(),
                        nextStep: nextStep.text.trim(),
                        resources: resources.text
                            .split('\n')
                            .map((s) => s.trim())
                            .where((s) => s.isNotEmpty)
                            .toSet()
                            .toList(),
                        progressUpdatedAt: DateTime.now(),
                      ),
                    );
                  }
                },
          child: Text(saving ? '保存中…' : '保存'),
        ),
      ],
    ),
  );
}
