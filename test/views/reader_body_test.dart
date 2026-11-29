// 精读正文的滚动条：右侧常驻，用来提示文章滚动进度（用户 2026-11-29 要求）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dlaoshi_app/models/document.dart';
import 'package:dlaoshi_app/views/reader_body.dart';

SavedArticle _longArticle() {
  const n = 40;
  return SavedArticle(
    id: 'a1',
    title: 'Long read',
    sentences: [
      for (var i = 0; i < n; i++)
        Sentence(
          id: 's$i',
          paraId: 'p$i',
          text: 'Sentence number $i keeps the page long enough to scroll.',
        ),
    ],
    paragraphs: [
      for (var i = 0; i < n; i++) Paragraph(id: 'p$i', sentenceIds: ['s$i']),
    ],
    updatedAt: '2026-11-29T00:00:00.000Z',
  );
}

void main() {
  testWidgets('ReaderBody：右侧滚动条常驻，位置跟着文章滚', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderBody(article: _longArticle(), selected: null),
        ),
      ),
    );

    final bar = tester.widget<Scrollbar>(
      find.byKey(const ValueKey<String>('reader-scrollbar')),
    );
    expect(bar.thumbVisibility, isTrue, reason: '滚动条要一直看得见，不能滚完就藏');

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    expect(position.maxScrollExtent, greaterThan(0), reason: '文章要够长才有进度可看');

    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    expect(position.pixels, greaterThan(0));
    expect(position.pixels, lessThan(position.maxScrollExtent));

    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(position.pixels, position.maxScrollExtent);
  });
}
