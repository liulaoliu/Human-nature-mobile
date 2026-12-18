/// 文章列表行模型（纯数据，不解 payload 全文）。
///
/// 列表页只读这些列：几万篇的库里把每篇正文都解一遍会卡住首帧。
/// 排序与分组口径见 `lib/core/article_order.dart`。
library;

/// 列表页要的一行（不解 payload 全文，省内存）。
class ArticleRow {
  const ArticleRow({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.book,
    this.sourceKey,
    this.createdAt,
    this.sentenceCount = 0,
    this.wordCount = 0,
  });

  final String id;
  final String title;
  final String? book;
  final String? sourceKey;
  final String updatedAt;
  final String? createdAt;
  final int sentenceCount;
  final int wordCount;
}
