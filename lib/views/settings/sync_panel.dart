import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/theme/zen_theme.dart';
import '../../providers/sync_provider.dart';
import '../../services/sync_models.dart';
import '../../services/sync_service.dart';

String syncLabel(SyncStatus status) {
  if (!status.connected) return '连接自己的其他设备';
  if (status.running) return '正在同步';
  if (status.conflicts > 0) return '${status.conflicts} 处改动需要核对';
  if (status.error != null) {
    return status.pendingUploads > 0
        ? '暂未同步 · ${status.pendingUploads} 项待传'
        : '暂未同步 · 本机改动已保留';
  }
  if (status.deferred) return '编辑中 · 返回列表后接收更新';
  if (status.pendingUploads > 0) return '待上传 ${status.pendingUploads} 项';
  return status.lastSuccess == null
      ? '等待首次同步'
      : '已同步 ${DateFormat('HH:mm').format(status.lastSuccess!.toLocal())} · 两端一致';
}

Future<void> showDeviceSync(BuildContext context) async {
  SyncService.settingsOverlays++;
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 680),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            24 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: const SyncPanel(),
        ),
      ),
    );
  } finally {
    SyncService.settingsOverlays--;
    SyncService.instance?.requestSync();
  }
}

class SyncPanel extends ConsumerStatefulWidget {
  const SyncPanel({super.key});
  @override
  ConsumerState<SyncPanel> createState() => _SyncPanelState();
}

class _SyncPanelState extends ConsumerState<SyncPanel> {
  final code = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException
              ? e.message
              : '操作未完成，请检查连接码和网络，本机数据已保留。',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(syncStatusProvider), engine = SyncService.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('设备同步', style: ZenTheme.headingSection),
        const SizedBox(height: 10),
        Text(syncLabel(status), style: ZenTheme.bodyMain),
        const SizedBox(height: 8),
        Text(
          '同步事项、日程、笔记和提醒。断网仍可使用，重新连接后补传。本机的 AI 密钥、聊天和文件内容不上传。',
          style: ZenTheme.labelSmall,
        ),
        if (status.connected) ...[
          const SizedBox(height: 12),
          Text(
            Uri.tryParse(engine?.connection?.endpoint ?? '')?.authority ?? '',
            style: ZenTheme.labelSmall,
          ),
          if (status.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                status.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.icon(
                onPressed: busy || status.running
                    ? null
                    : () => perform(() async {
                        await engine?.syncNow();
                      }),
                icon: const Icon(Icons.sync, size: 18),
                label: const Text('立即同步'),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => perform(() async {
                        if (engine?.connection == null) return;
                        await Clipboard.setData(
                          ClipboardData(text: engine!.connection!.code),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('连接码已复制，可在另一台设备的“设备同步”中粘贴。'),
                            ),
                          );
                        }
                      }),
                child: const Text('复制连接码'),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('断开这台设备？'),
                            content: const Text(
                              '本机和服务器上的内容都会保留；这台设备之后的修改将不再同步。',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('取消'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('断开'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          await perform(() async {
                            await engine?.disconnect();
                          });
                        }
                      },
                child: const Text('断开连接'),
              ),
            ],
          ),
          Text(
            '连接码可访问你的数据，只用于自己的设备。手机通常在打开应用或切回应用后同步。',
            style: ZenTheme.labelSmall,
          ),
        ] else ...[
          const SizedBox(height: 12),
          TextField(
            controller: code,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '连接码',
              hintText: '从已连接设备复制连接码',
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: busy
                    ? null
                    : () => perform(() async {
                        if (engine == null) throw StateError('同步服务尚未初始化');
                        await engine.connect(
                          SyncConnection.fromCode(code.text),
                        );
                        code.clear();
                        await engine.syncNow();
                      }),
                child: Text(busy ? '连接中…' : '连接并合并数据'),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        final value = await Clipboard.getData('text/plain');
                        if (mounted) code.text = value?.text ?? '';
                      },
                child: const Text('粘贴连接码'),
              ),
            ],
          ),
          Text('首次连接会合并现有数据；相同事项有不同改动时，会保留两边供你核对。', style: ZenTheme.labelSmall),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (engine != null)
          for (final entry in engine.conflicts.entries) ...[
            const Divider(height: 28),
            _ConflictCard(
              value: jsonMap(entry.value),
              onResolve: (local) =>
                  perform(() => engine.resolve(entry.key, useLocal: local)),
              enabled: !busy,
            ),
          ],
      ],
    );
  }
}

class _ConflictCard extends StatelessWidget {
  final Map<String, dynamic> value;
  final Future<void> Function(bool) onResolve;
  final bool enabled;
  const _ConflictCard({
    required this.value,
    required this.onResolve,
    required this.enabled,
  });
  String describe(dynamic raw) {
    if (raw == null) return '已删除';
    final data = jsonMap(raw);
    final title =
        (data['title'] ?? data['aiSummary'] ?? data['content'] ?? '事项')
            .toString();
    final text = [
      title.length > 220 ? '${title.substring(0, 220)}…' : title,
      if (data.containsKey('isCompleted'))
        data['isArchived'] == true
            ? '已关闭'
            : data['isCompleted'] == true
            ? '已完成'
            : '未完成',
      if ((data['context'] as Map?)?['progress'] case final String progress
          when progress.isNotEmpty)
        '进度：$progress',
    ].join('\n');
    return text;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('两台设备的改动不同', style: ZenTheme.headingSection),
      const SizedBox(height: 8),
      Text(
        '本机：${describe(value['local'])}\n\n云端：${describe((value['remote'] as Map)['data'])}',
        style: ZenTheme.bodyMain,
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('查看完整差异'),
        children: [
          SelectableText(
            const JsonEncoder.withIndent('  ').convert({
              '本机': value['local'],
              '云端': (value['remote'] as Map)['data'],
            }),
            style: ZenTheme.labelSmall,
          ),
        ],
      ),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: enabled ? () => onResolve(true) : null,
            child: const Text('保留本机版本'),
          ),
          OutlinedButton(
            onPressed: enabled ? () => onResolve(false) : null,
            child: const Text('采用云端版本'),
          ),
        ],
      ),
      Text('替换前保留本地备份；服务器也保留修改历史。', style: ZenTheme.labelSmall),
    ],
  );
}
