import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/views/common/multi_select_bar.dart';
import 'package:zendiary/views/common/page_header.dart';

void main() {
  testWidgets('selection actions remain visible with enlarged phone text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: ZenTheme.lightTheme,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: MultiSelectBar(
                count: 12,
                onCancel: () => cancelled = true,
                actions: [
                  TextButton(onPressed: () {}, child: const Text('归档')),
                  TextButton(onPressed: () {}, child: const Text('移动到笔记')),
                  TextButton(onPressed: () {}, child: const Text('删除')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final label in ['归档', '移动到笔记', '删除', '取消']) {
      expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(390));
    }
    await tester.tap(find.text('取消'));
    expect(cancelled, true);
  });
  testWidgets('page header keeps long title and actions at enlarged font', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ZenTheme.lightTheme,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Scaffold(
            body: PageHeader(
              title: '本周课堂笔记',
              trailing: Wrap(
                children: [
                  TextButton(onPressed: () {}, child: const Text('查看归档')),
                  TextButton(onPressed: () {}, child: const Text('新建笔记')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('新建笔记').hitTestable(), findsOneWidget);
  });
}
