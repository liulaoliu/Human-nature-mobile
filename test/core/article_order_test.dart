import 'package:dlaoshi_app/core/article_order.dart';
import 'package:flutter_test/flutter_test.dart';

ArticleRow _a(
  String id, {
  String? book,
  String? title,
  String? createdAt,
  String updatedAt = '2026-10-20T00:00:00.000Z',
}) =>
    ArticleRow(
      id: id,
      title: title ?? id,
      book: book,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );

void main() {
  group('groupSavedArticles', () {
    test('[Web] 按书分组，组按名字排、「单篇」最后', () {
      final groups = groupSavedArticles([
        _a('loose'),
        _a('z', book: 'Book Z'),
        _a('a', book: 'Book A'),
      ]);
      expect(
        groups.map((g) => g.$1).toList(),
        ['Book A', 'Book Z', singleArticleGroup],
      );
    });

    test('[Web] 组内按建立时间从旧到新：读 / 改过（updatedAt 变了）也不换位置', () {
      final groups = groupSavedArticles([
        _a(
          'ch2',
          book: 'Book',
          createdAt: '2026-10-02T00:00:00.000Z',
          updatedAt: '2026-11-19T00:00:00.000Z',
        ),
        _a(
          'ch1',
          book: 'Book',
          createdAt: '2026-10-01T00:00:00.000Z',
          updatedAt: '2026-10-01T00:00:00.000Z',
        ),
      ]);
      expect(groups[0].$2.map((x) => x.id).toList(), ['ch1', 'ch2']);
    });

    test('[Web] 没有 createdAt 时退回 updatedAt；完全相同时按标题稳定排序', () {
      final groups = groupSavedArticles([
        _a('b', book: 'Book', title: 'Beta'),
        _a('a', book: 'Book', title: 'Alpha'),
      ]);
      expect(groups[0].$2.map((x) => x.id).toList(), ['a', 'b']);
    });

    test('[Dart] 空串书也归入「单篇」，单篇固定最后不参与名字排序', () {
      final groups = groupSavedArticles([
        _a('empty', book: ''),
        _a('z', book: 'Z'),
      ]);
      expect(
        groups.map((g) => g.$1).toList(),
        ['Z', singleArticleGroup],
      );
      expect(groups.last.$2.single.id, 'empty');
    });

    test('[Dart] 空列表返回空分组', () {
      expect(groupSavedArticles(const []), isEmpty);
    });

    test('[Dart] 不改动传入列表的顺序', () {
      final input = [
        _a('2', book: 'Book', createdAt: '2026-10-02T00:00:00.000Z'),
        _a('1', book: 'Book', createdAt: '2026-10-01T00:00:00.000Z'),
      ];
      groupSavedArticles(input);
      expect(input.map((x) => x.id).toList(), ['2', '1']);
    });
  });

  group('bookGroupOf / articlesInBook', () {
    test('[Dart] 空串 / null 归「单篇」', () {
      expect(bookGroupOf(null), singleArticleGroup);
      expect(bookGroupOf(''), singleArticleGroup);
      expect(bookGroupOf('Book A'), 'Book A');
    });

    test('[Dart] 只取选中书的文章并按目录顺序排好，不改原列表', () {
      final input = [
        _a('a2', book: 'Book A', createdAt: '2026-10-02T00:00:00.000Z'),
        _a('z1', book: 'Book Z', createdAt: '2026-10-01T00:00:00.000Z'),
        _a('a1', book: 'Book A', createdAt: '2026-10-01T00:00:00.000Z'),
        _a('loose'),
      ];
      final a = articlesInBook(input, 'Book A');
      expect(a.map((x) => x.id).toList(), ['a1', 'a2']);
      expect(
        articlesInBook(input, singleArticleGroup).map((x) => x.id).toList(),
        ['loose'],
      );
      expect(articlesInBook(input, 'Book Z').map((x) => x.id).toList(), ['z1']);
      expect(input.map((x) => x.id).toList(), ['a2', 'z1', 'a1', 'loose']);
    });
  });

  group('compareSavedArticles', () {
    test('[Web] 建立时间优先，时间相同才看标题 / id', () {
      expect(
        compareSavedArticles(
          _a('x', createdAt: '2026-10-01T00:00:00.000Z'),
          _a('y', createdAt: '2026-10-02T00:00:00.000Z'),
        ),
        lessThan(0),
      );
      expect(
        compareSavedArticles(
          _a('b', title: 'B'),
          _a('a', title: 'A'),
        ),
        greaterThan(0),
      );
    });

    test('[Dart] 时间与标题都相同按 id 兜底', () {
      expect(
        compareSavedArticles(
          _a('a', title: 'Same'),
          _a('b', title: 'Same'),
        ),
        lessThan(0),
      );
    });
  });
}
