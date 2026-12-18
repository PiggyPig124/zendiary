import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import '../core/database/db_service.dart';
import '../models/change_record.dart';
import '../services/change_log_service.dart';

final changeLogRevisionProvider =
    NotifierProvider<ChangeLogRevisionNotifier, int>(
      ChangeLogRevisionNotifier.new,
    );

class ChangeLogRevisionNotifier extends Notifier<int> {
  @override
  int build() {
    if (!Hive.isBoxOpen(DBService.settingsBoxName)) return 0;
    final subscription = Hive.box(
      DBService.settingsBoxName,
    ).watch(key: ChangeLogService.storageKey).listen((_) => state++);
    ref.onDispose(subscription.cancel);
    return 0;
  }
}

final changeLogProvider = Provider<List<ChangeLogEntry>>((ref) {
  ref.watch(changeLogRevisionProvider);
  if (!Hive.isBoxOpen(DBService.settingsBoxName)) return [];
  return ChangeLogService.readAll(Hive.box(DBService.settingsBoxName));
});
