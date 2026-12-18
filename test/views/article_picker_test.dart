// 文章选择器：按书分组、可收起、搜索时强制展开（对齐 Web ArticlePicker）。
import 'package:dlaoshi_app/data/repositories/article_repository.dart';
import 'package:dlaoshi_app/views/article_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ArticleRow _row(
  String id, {
  String? book,
  String? title,
  String? createdAt,
}) =>
    ArticleRow(
      id: id,
      title: title ?? id,
      book: book,
      createdAt: createdAt,
      updatedAt: createdAt ?? '2026-10-20T00:00:00.000Z',
    );

Widget _app(List<ArticleRow> articles) => MaterialApp(
      home: Scaffold(
        body: ArticlePickerSheet(articles: articles, currentId: 'a1'),
      ),
    );

void main() {
  final rows = [
    _row('loose2', title: 'Loose Two', createdAt: '2026-10-02T00:00:00.000Z'),
    _row('z1', book: 'Book Z', title: 'Zeta', createdAt: '2026-10-01T00:00:00.000Z'),
    _row('a2', book: 'Book A', title: 'Alpha Two', createdAt: '2026-10-02T00:00:00.000Z'),
    _row('a1', book: 'Book A', title: 'Alpha One', createdAt: '2026-10-01T00:00:00.000Z'),
    _row('loose1', title: 'Loose One', createdAt: '2026-10-01T00:00:00.000Z'),
  ];

  testWidgets('[Dart] 按书分组：书名排序、单篇最后、书组默认收起、单篇固定展开',
      (tester) async {
    await tester.pumpWidget(_app(rows));

    expect(find.text('📖 Book A（2）'), findsOneWidget);
    expect(find.text('📖 Book Z（1）'), findsOneWidget);
    expect(find.text('单篇（2）'), findsOneWidget);
    expect(find.text('📖 单篇（2）'), findsNothing);

    final yA = tester.getTopLeft(find.text('📖 Book A（2）')).dy;
    final yZ = tester.getTopLeft(find.text('📖 Book Z（1）')).dy;
    final ySingle = tester.getTopLeft(find.text('单篇（2）')).dy;
    expect(yA, lessThan(yZ));
    expect(yZ, lessThan(ySingle));

    // 书分组默认收起；单篇固定展开。
    expect(find.text('Alpha One'), findsNothing);
    expect(find.text('Alpha Two'), findsNothing);
    expect(find.text('Zeta'), findsNothing);
    expect(find.text('Loose One'), findsOneWidget);
    expect(find.text('Loose Two'), findsOneWidget);
  });

  testWidgets('[Dart] 书组点标题展开 / 收起；单篇固定展开不可收', (tester) async {
    await tester.pumpWidget(_app(rows));

    await tester.tap(find.byKey(const ValueKey('pick-group-Book A')));
    await tester.pump();
    expect(find.text('Alpha One'), findsOneWidget);
    expect(find.text('Alpha Two'), findsOneWidget);
    expect(find.text('Zeta'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Alpha One')).dy,
      lessThan(tester.getTopLeft(find.text('Alpha Two')).dy),
    );

    await tester.tap(find.byKey(const ValueKey('pick-group-Book A')));
    await tester.pump();
    expect(find.text('Alpha One'), findsNothing);
    expect(find.text('Alpha Two'), findsNothing);
    expect(find.text('📖 Book A（2）'), findsOneWidget);
    expect(find.text('Loose One'), findsOneWidget);

    // 单篇没有收起语义：点了也还在。
    await tester.tap(find.byKey(const ValueKey('pick-group-单篇')));
    await tester.pump();
    expect(find.text('Loose One'), findsOneWidget);
    expect(find.text('Loose Two'), findsOneWidget);
  });

  testWidgets('[Dart] 搜索时强制展开所有分组，清空后恢复原收起状态', (tester) async {
    await tester.pumpWidget(_app(rows));

    await tester.tap(find.byKey(const ValueKey('pick-group-Book Z')));
    await tester.pump();
    expect(find.text('Zeta'), findsOneWidget);
    expect(find.text('Alpha One'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Alpha');
    await tester.pump();
    expect(find.text('Alpha One'), findsOneWidget);
    expect(find.text('Alpha Two'), findsOneWidget);
    expect(find.text('Zeta'), findsNothing);
    expect(find.text('📖 Book A（2）'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('Alpha One'), findsNothing);
    expect(find.text('Zeta'), findsOneWidget);
  });
}
