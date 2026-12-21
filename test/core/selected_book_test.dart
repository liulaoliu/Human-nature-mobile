import 'package:dlaoshi_app/core/selected_book.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSelectedBook', () {
    test('[Dart] 空 / 空白 -> null；正常书名去首尾空白', () {
      expect(parseSelectedBook(null), isNull);
      expect(parseSelectedBook(''), isNull);
      expect(parseSelectedBook('   '), isNull);
      expect(parseSelectedBook(' Book A '), 'Book A');
      expect(parseSelectedBook('单篇'), '单篇');
    });
  });

  group('resolveSelectedBook', () {
    test('[Dart] 上次选的书还在 -> 用它（优先于当前文章所在的书）', () {
      expect(
        resolveSelectedBook(
          saved: 'Book B',
          currentArticleBook: 'Book A',
          books: const ['Book A', 'Book B'],
        ),
        'Book B',
      );
    });

    test('[Dart] 上次选的书被删 / 是坏的 -> 跟着当前文章所在的书', () {
      expect(
        resolveSelectedBook(
          saved: 'Gone',
          currentArticleBook: 'Book A',
          books: const ['Book A', 'Book B'],
        ),
        'Book A',
      );
      expect(
        resolveSelectedBook(
          saved: null,
          currentArticleBook: 'Book A',
          books: const ['Book A', 'Book B'],
        ),
        'Book A',
      );
    });

    test('[Dart] 都没有但只剩一本书（含只有单篇）-> 直接选它', () {
      expect(
        resolveSelectedBook(saved: null, books: const ['单篇']),
        '单篇',
      );
      expect(
        resolveSelectedBook(saved: 'Gone', books: const ['Book A']),
        'Book A',
      );
    });

    test('[Dart] 多本书又没选过 / 空库 -> null（不退回显示全部）', () {
      expect(
        resolveSelectedBook(
          saved: null,
          currentArticleBook: null,
          books: const ['Book A', 'Book B', '单篇'],
        ),
        isNull,
      );
      expect(resolveSelectedBook(saved: null, books: const []), isNull);
    });

    test('[Dart] 当前文章所在书不在现有分组里 -> 不当候选', () {
      expect(
        resolveSelectedBook(
          saved: null,
          currentArticleBook: 'Gone',
          books: const ['Book A', 'Book B'],
        ),
        isNull,
      );
    });
  });
}
