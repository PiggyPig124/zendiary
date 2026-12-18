import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/workspace_repository.dart';
import '../models/notebook_entry.dart';

final notebookListProvider =
    NotifierProvider<NotebookListNotifier, List<NotebookEntry>>(
      NotebookListNotifier.new,
    );

class NotebookListNotifier extends Notifier<List<NotebookEntry>>
    with WorkspaceListState<NotebookEntry> {
  @override
  String recordId(NotebookEntry row) => row.id;

  @override
  List<NotebookEntry> readStoredRows() {
    final box = repo.noteBox;
    final List<NotebookEntry> entries = [];
    for (var value in box.values) {
      if (value is Map) {
        entries.add(NotebookEntry.fromJson(value));
      }
    }
    // 按修改时间倒序排列
    entries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return entries;
  }

  void addNote(NotebookEntry entry) => repo.runGuardedWrite('create', () {
    workspaceState = [entry, ...state.where((note) => note.id != entry.id)];
    repo.putNote(entry);
  });

  /// Used when another record will be removed after creating this note.
  /// Publish only after storage succeeds, so the source can remain recoverable.
  Future<void> addNotePersisted(NotebookEntry entry) =>
      repo.manualWrite('create', () async {
        await repo.putNote(entry);
        workspaceState = [entry, ...state.where((note) => note.id != entry.id)];
      });

  void updateNote(NotebookEntry entry) => repo.runGuardedWrite('update', () {
    final idx = state.indexWhere((e) => e.id == entry.id);
    if (idx == -1) return;
    workspaceState = [
      ...state.sublist(0, idx),
      entry,
      ...state.sublist(idx + 1),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    repo.putNote(entry);
  });

  void archiveNote(String id, {bool archived = true}) =>
      repo.runGuardedWrite('archive', () {
        final note = state.cast<NotebookEntry?>().firstWhere(
          (item) => item?.id == id,
          orElse: () => null,
        );
        if (note == null) return;
        updateNote(note.copyWith(isArchived: archived));
      });

  void deleteNote(String id) => repo.runGuardedWrite('delete', () {
    workspaceState = state.where((e) => e.id != id).toList();
    repo.deleteNote(id);
  });
}
