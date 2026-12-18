import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/sync_service.dart';

final syncStatusProvider = NotifierProvider<SyncStatusNotifier, SyncStatus>(
  SyncStatusNotifier.new,
);

class SyncStatusNotifier extends Notifier<SyncStatus> {
  @override
  SyncStatus build() {
    final engine = SyncService.instance;
    final subscription = engine?.events.listen((status) => state = status);
    ref.onDispose(() => unawaited(subscription?.cancel()));
    return engine?.status ?? const SyncStatus();
  }
}
