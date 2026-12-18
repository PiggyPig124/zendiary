import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../models/reminder_rule.dart';
import '../../models/todo_task.dart';

/// A manual reminder form returns the same map shape accepted by the shared
/// workspace action service. Keeping the form free of provider writes means
/// an AI tool and a person use precisely the same mutation path.
class ReminderEditor extends StatefulWidget {
  final ReminderRule? initial;
  final String? fixedTargetType;
  final String? fixedTargetId;
  final String? fixedTargetLabel;
  final DateTime? defaultAnchorTime;
  final String? initialTitle;
  final List<TodoTask> todos;
  final List<DiaryEntry> events;

  const ReminderEditor({
    super.key,
    this.initial,
    this.fixedTargetType,
    this.fixedTargetId,
    this.fixedTargetLabel,
    this.defaultAnchorTime,
    this.initialTitle,
    this.todos = const [],
    this.events = const [],
  });

  @override
  State<ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends State<ReminderEditor> {
  late final TextEditingController _titleController;
  late final TextEditingController _intervalController;
  late final TextEditingController _customAdvanceController;
  late final TextEditingController _customMonthDaysController;
  late String _targetType;
  late String? _targetId;
  late String _scheduleType;
  late String _status;
  late String _disturbanceLevel;
  late DateTime _anchorTime;
  late Set<int> _advanceMinutes;
  late Set<int> _byDay;
  late Set<int> _byMonthDay;
  DateTime? _endDate;
  String? _error;

  ReminderRule? get _initial => widget.initial;
  bool get _targetIsFixed => widget.fixedTargetType != null;
  bool get _isEdit => _initial != null;

  @override
  void initState() {
    super.initState();
    final rule = _initial;
    _titleController = TextEditingController(
      text: rule?.title ?? widget.initialTitle ?? '',
    );
    _intervalController = TextEditingController(
      text: '${rule?.scheduleInterval ?? 1}',
    );
    _customAdvanceController = TextEditingController();
    _customMonthDaysController = TextEditingController();
    final requestedTarget =
        widget.fixedTargetType ?? rule?.targetType ?? 'standalone';
    _targetType =
        const {'standalone', 'todo', 'event'}.contains(requestedTarget)
        ? requestedTarget
        : 'standalone';
    _targetId = widget.fixedTargetId ?? rule?.targetId;
    _scheduleType = rule?.scheduleType ?? 'once';
    _status = rule == null
        ? 'active'
        : const {'active', 'paused', 'archived'}.contains(rule.status)
        ? rule.status
        : 'paused';
    _disturbanceLevel = rule?.disturbanceLevel == 'silent'
        ? 'silent'
        : 'normal';
    _anchorTime =
        rule?.anchorTime ??
        widget.defaultAnchorTime ??
        _nextRoundedHour(DateTime.now());
    _advanceMinutes =
        (rule?.advanceMinutes.isNotEmpty == true
                ? rule!.advanceMinutes
                : const [0])
            .where((value) => value >= 0)
            .toSet();
    if (_advanceMinutes.isEmpty) _advanceMinutes.add(0);
    _byDay =
        (rule?.byDay?.isNotEmpty == true
                ? rule!.byDay!
                : <int>[_anchorTime.weekday])
            .where((value) => value >= 1 && value <= 7)
            .toSet();
    if (_byDay.isEmpty) _byDay.add(_anchorTime.weekday);
    _byMonthDay =
        (rule?.byMonthDay?.isNotEmpty == true
                ? rule!.byMonthDay!
                : <int>[_anchorTime.day])
            .where((value) => value >= 1 && value <= 31)
            .toSet();
    if (_byMonthDay.isEmpty) _byMonthDay.add(_anchorTime.day);
    _endDate = rule?.endDate;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _intervalController.dispose();
    _customAdvanceController.dispose();
    _customMonthDaysController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundCanvas,
      child: SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _isEdit ? '编辑提醒' : '添加提醒',
                        style: ZenTheme.headingDialog,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Text(
                  _isEdit ? '保留原提醒并调整它的时间或重复方式。' : '把要记住的事交给 ZenDiary。',
                  style: ZenTheme.emptyStateSub,
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _titleController,
                  autofocus: !_isEdit,
                  maxLines: 2,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: '提醒内容',
                    hintText: '例如：开始看 CB2100 录播',
                  ),
                ),
                const SizedBox(height: 12),
                _buildTargetFields(),
                const SizedBox(height: 14),
                _SectionLabel(
                  title: '什么时候提醒',
                  subtitle: '先定一个清楚的发生时间，再决定是否重复。',
                ),
                const SizedBox(height: 8),
                _DateTimeButton(
                  value: _anchorTime,
                  label: '发生时间',
                  onPressed: _pickAnchorTime,
                ),
                const SizedBox(height: 12),
                _ChoiceRow(
                  label: '重复',
                  values: const {
                    'once': '单次',
                    'daily': '每天',
                    'weekly': '每周',
                    'every_n_days': '间隔天',
                    'monthly': '每月',
                  },
                  selected: _scheduleType,
                  onChanged: (value) => setState(() => _scheduleType = value),
                ),
                if (_scheduleType == 'weekly') ...[
                  const SizedBox(height: 12),
                  _WeekdayPicker(
                    selectedDays: _byDay,
                    onChanged: (days) => setState(() => _byDay = days),
                  ),
                ],
                if (_scheduleType == 'every_n_days') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _intervalController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '每几天一次',
                      suffixText: '天',
                    ),
                  ),
                ],
                if (_scheduleType == 'monthly') ...[
                  const SizedBox(height: 12),
                  _MonthDayPicker(
                    selectedDays: _byMonthDay,
                    onChanged: (days) => setState(() => _byMonthDay = days),
                    controller: _customMonthDaysController,
                    onAddCustom: _addCustomMonthDays,
                  ),
                ],
                if (_scheduleType != 'once') ...[
                  const SizedBox(height: 12),
                  _DateButton(
                    value: _endDate,
                    label: '重复到期（可选）',
                    onPressed: _pickEndDate,
                    onClear: _endDate == null
                        ? null
                        : () => setState(() => _endDate = null),
                  ),
                ],
                const SizedBox(height: 14),
                _SectionLabel(title: '提前提醒', subtitle: '可以同时选择多个时间点；到点提醒始终保留。'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in const [
                      (0, '到点'),
                      (5, '5 分钟'),
                      (15, '15 分钟'),
                      (30, '30 分钟'),
                      (60, '1 小时'),
                      (1440, '1 天'),
                    ])
                      FilterChip(
                        label: Text(item.$2),
                        selected: _advanceMinutes.contains(item.$1),
                        onSelected: (_) => _toggleAdvance(item.$1),
                        selectedColor: ZenTheme.interactivePressed,
                        labelStyle: ZenTheme.chipText,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customAdvanceController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '自定义提前分钟数',
                        ),
                        onSubmitted: (_) => _addCustomAdvance(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _addCustomAdvance,
                      child: const Text('加入'),
                    ),
                  ],
                ),
                if (_advanceMinutes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: (_advanceMinutes.toList()..sort()).map((value) {
                      return InputChip(
                        label: Text(_advanceLabel(value)),
                        onDeleted: _advanceMinutes.length <= 1
                            ? null
                            : () => _toggleAdvance(value),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 14),
                _SectionLabel(title: '提醒状态', subtitle: '暂停后仍会保留，随时可以恢复。'),
                const SizedBox(height: 6),
                _ChoiceRow(
                  label: '状态',
                  values: const {
                    'active': '启用',
                    'paused': '暂停',
                    'archived': '已归档',
                  },
                  selected: _status,
                  onChanged: (value) => setState(() => _status = value),
                ),
                const SizedBox(height: 12),
                _ChoiceRow(
                  label: '打扰程度',
                  values: const {'normal': '温和', 'silent': '静默'},
                  selected: _disturbanceLevel,
                  onChanged: (value) =>
                      setState(() => _disturbanceLevel = value),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: const TextStyle(color: ZenTheme.statusOverdue),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _submit,
                    icon: Icon(
                      _isEdit ? Icons.check : Icons.add_alert_outlined,
                    ),
                    label: Text(_isEdit ? '保存提醒' : '创建提醒'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(40, 40),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTargetFields() {
    if (_targetIsFixed) {
      return InputDecorator(
        decoration: const InputDecoration(labelText: '关联事项'),
        child: Text(_targetLabel(_targetType, _targetId)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _targetType,
          decoration: const InputDecoration(labelText: '提醒对象'),
          items: const [
            DropdownMenuItem(value: 'standalone', child: Text('独立提醒')),
            DropdownMenuItem(value: 'todo', child: Text('关联待办')),
            DropdownMenuItem(value: 'event', child: Text('关联事件')),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              _targetType = value;
              _targetId = null;
            });
          },
        ),
        if (_targetType != 'standalone') ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _validTargetId ? _targetId : null,
            decoration: InputDecoration(
              labelText: _targetType == 'todo' ? '选择待办' : '选择事件',
            ),
            items: _targetItems
                .map(
                  (item) => DropdownMenuItem<String>(
                    value: item.$1,
                    child: Text(item.$2, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() => _targetId = value),
          ),
        ],
      ],
    );
  }

  bool get _validTargetId => _targetItems.any((item) => item.$1 == _targetId);

  List<(String, String)> get _targetItems {
    if (_targetType == 'todo') {
      return widget.todos
          .where((todo) => !todo.isArchived)
          .map((todo) => (todo.id, todo.title))
          .toList();
    }
    if (_targetType == 'event') {
      return widget.events
          .where((event) => !event.isArchived)
          .map((event) => (event.id, eventDisplayLabel(event)))
          .toList();
    }
    return const [];
  }

  String _targetLabel(String type, String? id) {
    if (type == 'standalone') return '独立提醒';
    if (_targetIsFixed && widget.fixedTargetLabel != null) {
      return widget.fixedTargetLabel!;
    }
    if (id == null) return type == 'todo' ? '未选择待办' : '未选择事件';
    for (final item in _targetItems) {
      if (item.$1 == id) return item.$2;
    }
    return id;
  }

  void _toggleAdvance(int minutes) {
    setState(() {
      if (_advanceMinutes.contains(minutes)) {
        if (_advanceMinutes.length > 1) _advanceMinutes.remove(minutes);
      } else {
        _advanceMinutes.add(minutes);
      }
    });
  }

  void _addCustomAdvance() {
    final minutes = int.tryParse(_customAdvanceController.text.trim());
    if (minutes == null || minutes < 0) {
      setState(() => _error = '提前分钟数需要是 0 或更大的整数。');
      return;
    }
    setState(() {
      _advanceMinutes.add(minutes);
      _customAdvanceController.clear();
      _error = null;
    });
  }

  void _addCustomMonthDays() {
    final values = _customMonthDaysController.text
        .split(RegExp(r'[,，\s]+'))
        .map(int.tryParse)
        .whereType<int>()
        .where((value) => value >= 1 && value <= 31)
        .toSet();
    if (values.isEmpty) {
      setState(() => _error = '月份日期请输入 1 到 31。');
      return;
    }
    setState(() {
      _byMonthDay.addAll(values);
      _customMonthDaysController.clear();
      _error = null;
    });
  }

  Future<void> _pickAnchorTime() async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: _safePickerDate(_anchorTime),
      helpText: '选择发生日期',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_anchorTime),
      helpText: '选择发生时间',
    );
    if (time == null || !mounted) return;
    setState(() {
      _anchorTime = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      if (_scheduleType == 'weekly' && _byDay.isEmpty) {
        _byDay.add(_anchorTime.weekday);
      }
      if (_scheduleType == 'monthly' && _byMonthDay.isEmpty) {
        _byMonthDay.add(_anchorTime.day);
      }
    });
  }

  Future<void> _pickEndDate() async {
    final initial = _endDate ?? _anchorTime;
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(_anchorTime.year, _anchorTime.month, _anchorTime.day),
      lastDate: DateTime(2100),
      initialDate: _safePickerDate(initial),
      helpText: '选择重复截止日期',
    );
    if (date == null || !mounted) return;
    setState(
      () => _endDate = DateTime(date.year, date.month, date.day, 23, 59),
    );
  }

  void _submit() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = '先写下这次提醒要记住的事。');
      return;
    }
    if (_targetType != 'standalone' && _targetId == null) {
      setState(() => _error = '请选择要关联的事项。');
      return;
    }
    final interval = int.tryParse(_intervalController.text.trim()) ?? 1;
    if (_scheduleType == 'every_n_days' && interval < 1) {
      setState(() => _error = '间隔天数至少是 1。');
      return;
    }
    if (_scheduleType == 'weekly' && _byDay.isEmpty) {
      setState(() => _error = '至少选择一个星期几。');
      return;
    }
    final monthDays = _scheduleType == 'monthly'
        ? (_byMonthDay.isEmpty ? {_anchorTime.day} : _byMonthDay)
        : <int>{};
    final values = <String, dynamic>{
      if (_initial != null) 'id': _initial!.id,
      'title': title,
      'targetType': _targetType,
      'targetId': _targetType == 'standalone' ? null : _targetId,
      'anchorTime': _anchorTime.toIso8601String(),
      'advanceMinutes': (_advanceMinutes.toList()..sort()),
      'scheduleType': _scheduleType,
      'scheduleInterval': interval,
      'byDay': _scheduleType == 'weekly' ? (_byDay.toList()..sort()) : null,
      'byMonthDay': _scheduleType == 'monthly'
          ? (monthDays.toList()..sort())
          : null,
      'endDate': _scheduleType == 'once' ? null : _endDate?.toIso8601String(),
      'status': _status,
      'disturbanceLevel': _disturbanceLevel,
    };
    Navigator.pop(context, values);
  }

  static DateTime _nextRoundedHour(DateTime value) =>
      DateTime(value.year, value.month, value.day, value.hour + 1);

  static DateTime _safePickerDate(DateTime value) {
    final min = DateTime(2020);
    final max = DateTime(2100, 12, 31);
    if (value.isBefore(min)) return min;
    if (value.isAfter(max)) return max;
    return DateTime(value.year, value.month, value.day);
  }
}

class _SectionLabel extends StatelessWidget {
  final String title;
  final String subtitle;

  const _SectionLabel({required this.title, this.subtitle = ''});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: ZenTheme.headingSection),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(subtitle, style: ZenTheme.emptyStateSub),
        ],
      ],
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  final String label;
  final Map<String, String> values;
  final String selected;
  final ValueChanged<String> onChanged;

  const _ChoiceRow({
    required this.label,
    required this.values,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: ZenTheme.labelMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: values.entries
              .map(
                (entry) => ChoiceChip(
                  label: Text(entry.value),
                  selected: selected == entry.key,
                  onSelected: (_) => onChanged(entry.key),
                  selectedColor: ZenTheme.interactivePressed,
                  labelStyle: ZenTheme.chipText,
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _DateTimeButton extends StatelessWidget {
  final DateTime value;
  final String label;
  final VoidCallback onPressed;

  const _DateTimeButton({
    required this.value,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.schedule_outlined),
        label: Align(
          alignment: Alignment.centerLeft,
          child: Text('$label · ${DateFormat('M月d日 HH:mm').format(value)}'),
        ),
      ),
    );
  }
}

class _DateButton extends StatelessWidget {
  final DateTime? value;
  final String label;
  final VoidCallback onPressed;
  final VoidCallback? onClear;

  const _DateButton({
    required this.value,
    required this.label,
    required this.onPressed,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.event_repeat_outlined),
            label: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                value == null
                    ? label
                    : '$label · ${DateFormat('yyyy年M月d日').format(value!)}',
              ),
            ),
          ),
        ),
        if (onClear != null)
          IconButton(
            tooltip: '清除日期',
            onPressed: onClear,
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }
}

class _WeekdayPicker extends StatelessWidget {
  final Set<int> selectedDays;
  final ValueChanged<Set<int>> onChanged;

  const _WeekdayPicker({required this.selectedDays, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    const labels = ['一', '二', '三', '四', '五', '六', '日'];
    return Wrap(
      spacing: 6,
      children: [
        for (var index = 0; index < labels.length; index++)
          FilterChip(
            label: Text('周${labels[index]}'),
            selected: selectedDays.contains(index + 1),
            onSelected: (_) {
              final next = {...selectedDays};
              if (!next.add(index + 1)) next.remove(index + 1);
              onChanged(next);
            },
            selectedColor: ZenTheme.interactivePressed,
            labelStyle: ZenTheme.chipText,
          ),
      ],
    );
  }
}

class _MonthDayPicker extends StatelessWidget {
  final Set<int> selectedDays;
  final ValueChanged<Set<int>> onChanged;
  final TextEditingController controller;
  final VoidCallback onAddCustom;

  const _MonthDayPicker({
    required this.selectedDays,
    required this.onChanged,
    required this.controller,
    required this.onAddCustom,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('每月哪一天', style: ZenTheme.labelMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final day in const [1, 5, 10, 15, 20, 25, 28])
              FilterChip(
                label: Text('$day 号'),
                selected: selectedDays.contains(day),
                onSelected: (_) {
                  final next = {...selectedDays};
                  if (!next.add(day)) next.remove(day);
                  onChanged(next);
                },
                selectedColor: ZenTheme.interactivePressed,
                labelStyle: ZenTheme.chipText,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '其他日期（如 3,18）'),
                onSubmitted: (_) => onAddCustom(),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: onAddCustom, child: const Text('加入')),
          ],
        ),
      ],
    );
  }
}

String _advanceLabel(int minutes) {
  if (minutes == 0) return '到点';
  if (minutes % 1440 == 0) return '提前 ${minutes ~/ 1440} 天';
  if (minutes % 60 == 0) return '提前 ${minutes ~/ 60} 小时';
  return '提前 $minutes 分钟';
}

String eventDisplayLabel(DiaryEntry event) {
  final title = event.aiSummary?.trim();
  if (title != null && title.isNotEmpty) return title;
  return event.content.trim().isEmpty ? '未命名事件' : event.content.trim();
}
