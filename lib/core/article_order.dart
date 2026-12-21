/// 已保存文章的分组与排序 —— **目录要保持稳定**。
///
/// 对应 Web 版 `src/core/articleOrder.ts`。
///
/// 规则：
///   · 组按书名字母序，「单篇」固定排最后；
///   · 组内按建立时间从旧到新（EPUB 章节顺序就是导入顺序），没有 createdAt 的退回 updatedAt；
///   · 时间相同再按标题 / id，保证同一份数据每次得到同一个顺序。
///
/// 为什么不用 updatedAt 倒序：读一篇 / 改一个词就会把它顶到最前，目录位置漂移，
/// 上一篇 / 下一篇也会跟着换对象。
library;

import '../models/article_row.dart';

export '../models/article_row.dart' show ArticleRow;

/// 「没归到某本书」的兜底分组名（同时也是选择器里的固定分组）。
const String singleArticleGroup = '单篇';

/// 一篇文章归到哪本书：空 / 无书归「单篇」（分组、筛选共用的唯一口径）。
String bookGroupOf(String? book) =>
    (book == null || book.isEmpty) ? singleArticleGroup : book;

/// 按书分组；每组内按 [compareSavedArticles] 排序，组按书名排、「单篇」固定最后。
List<(String, List<ArticleRow>)> groupSavedArticles(List<ArticleRow> saved) {
  final map = <String, List<ArticleRow>>{};
  for (final a in saved) {
    (map[bookGroupOf(a.book)] ??= <ArticleRow>[]).add(a);
  }
  final groups = <(String, List<ArticleRow>)>[
    for (final entry in map.entries) (entry.key, entry.value),
  ];
  for (final group in groups) {
    group.$2.sort(compareSavedArticles);
  }
  groups.sort((a, b) {
    if (a.$1 == b.$1) return 0;
    if (a.$1 == singleArticleGroup) return 1;
    if (b.$1 == singleArticleGroup) return -1;
    return a.$1.compareTo(b.$1);
  });
  return groups;
}

/// 某一本书（[book] 是 [groupSavedArticles] 的组名）里的文章，按目录顺序排好。
///
/// 精读页选中一本书后只显示这一份；不修改传入列表。
List<ArticleRow> articlesInBook(List<ArticleRow> saved, String book) {
  final out = [
    for (final row in saved)
      if (bookGroupOf(row.book) == book) row,
  ];
  out.sort(compareSavedArticles);
  return out;
}

/// 目录里的先后：建立时间 → 标题 → id（后两项只是稳定兜底）。
int compareSavedArticles(ArticleRow a, ArticleRow b) {
  final at = a.createdAt ?? a.updatedAt;
  final bt = b.createdAt ?? b.updatedAt;
  final byAt = at.compareTo(bt);
  if (byAt != 0) return byAt;
  final byTitle = a.title.compareTo(b.title);
  if (byTitle != 0) return byTitle;
  return a.id.compareTo(b.id);
}
