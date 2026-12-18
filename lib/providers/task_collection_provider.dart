import 'package:flutter_riverpod/flutter_riverpod.dart';

class TaskCollectionFilter {
  final String? group;
  final String state;
  final String query;
  const TaskCollectionFilter({
    this.group,
    this.state = 'open',
    this.query = '',
  });
}

final taskCollectionFilterProvider =
    NotifierProvider<TaskCollectionFilterNotifier, TaskCollectionFilter>(
      TaskCollectionFilterNotifier.new,
    );

class TaskCollectionFilterNotifier extends Notifier<TaskCollectionFilter> {
  @override
  TaskCollectionFilter build() => const TaskCollectionFilter();
  void select({String? group, String state = 'open', String query = ''}) =>
      this.state = TaskCollectionFilter(
        group: group,
        state: state,
        query: query,
      );
  void search(String query) => state = TaskCollectionFilter(
    group: state.group,
    state: state.state,
    query: query,
  );
}
