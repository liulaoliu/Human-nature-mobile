// 选择书籍面板：列出所有书（PDF）与「单篇」，选中返回组名。
import 'package:dlaoshi_app/core/article_order.dart';
import 'package:dlaoshi_app/views/book_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ArticleRow _row(String id, {String? book, String? createdAt}) => ArticleRow(
      id: id,
      title: id,
      book: book,
      createdAt: createdAt,
      updatedAt: createdAt ?? '2026-10-20T00:00:00.000Z',
    );

void main() {
  final rows = [
    _row('loose2', createdAt: '2026-10-02T00:00:00.000Z'),
    _row('z1', book: 'Book Z', createdAt: '2026-10-01T00:00:00.000Z'),
    _row('a2', book: 'Book A', createdAt: '2026-10-02T00:00:00.000Z'),
    _row('a1', book: 'Book A', createdAt: '2026-10-01T00:00:00.000Z'),
    _row('loose1', createdAt: '2026-10-01T00:00:00.000Z'),
  ];

  testWidgets('[Dart] 列出所有书与「单篇」：书名排序、单篇最后、显示篇数', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BookPickerSheet(articles: rows, currentBook: 'Book A'),
      ),
    ));

    expect(find.text('选择书籍'), findsOneWidget);
    expect(find.text('共 3 本'), findsOneWidget);

    final yA = tester.getTopLeft(find.text('Book A')).dy;
    final yZ = tester.getTopLeft(find.text('Book Z')).dy;
    final ySingle = tester.getTopLeft(find.text('单篇')).dy;
    expect(yA, lessThan(yZ));
    expect(yZ, lessThan(ySingle));

    expect(find.text('2 篇'), findsNWidgets(2));
    expect(find.text('1 篇'), findsOneWidget);

    // 当前书打勾，别的行没有。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('pick-book-Book A')),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('pick-book-Book Z')),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsNothing,
    );
  });

  testWidgets('[Dart] 点一本书返回它的组名（书名 / 单篇）', (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await pickBook(
                context,
                articles: rows,
                currentBook: 'Book A',
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('选择书籍'), findsOneWidget);
    expect(find.text('Book A'), findsOneWidget);
    expect(find.text('Book Z'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pick-book-Book Z')));
    await tester.pumpAndSettle();
    expect(picked, 'Book Z');

    // 再开一次选「单篇」。
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-book-单篇')));
    await tester.pumpAndSettle();
    expect(picked, singleArticleGroup);
  });

  testWidgets('[Dart] 没有文章时给出空提示', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: BookPickerSheet(articles: [])),
    ));
    expect(find.text('还没有导入任何书。'), findsOneWidget);
  });
}
