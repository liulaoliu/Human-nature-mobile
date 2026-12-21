/// 精读页的「选择书籍」面板：一次列出所有书（导入的 PDF）与「单篇」。
///
/// 用户在精读页右上角点下箭头打开它；选中哪一本，精读页就只显示那一本的
/// 文章列表（见 `articles_page.dart`）。
library;

import 'package:flutter/material.dart';

import '../core/article_order.dart' show ArticleRow, groupSavedArticles, singleArticleGroup;

/// 弹「选择书籍」面板；选中返回组名（书名 / 「单篇」），取消返回 null。
Future<String?> pickBook(
  BuildContext context, {
  required List<ArticleRow> articles,
  String? currentBook,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => BookPickerSheet(
      articles: articles,
      currentBook: currentBook,
    ),
  );
}

/// 选择书籍面板本体（也单独暴露，方便测试 / 复用）。
class BookPickerSheet extends StatelessWidget {
  const BookPickerSheet({
    super.key,
    required this.articles,
    this.currentBook,
  });

  final List<ArticleRow> articles;

  /// 精读页当前选中的书，高亮 + 打勾。
  final String? currentBook;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = groupSavedArticles(articles);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text('选择书籍', style: theme.textTheme.titleMedium),
                ),
                Text(
                  '共 ${groups.length} 本',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (groups.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '还没有导入任何书。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: groups.length,
                itemBuilder: (context, i) {
                  final group = groups[i];
                  final name = group.$1;
                  final count = group.$2.length;
                  final selected = name == currentBook;
                  final isSingle = name == singleArticleGroup;
                  return ListTile(
                    key: ValueKey('pick-book-$name'),
                    dense: true,
                    selected: selected,
                    leading: Icon(
                      isSingle
                          ? Icons.article_outlined
                          : Icons.menu_book_outlined,
                      size: 22,
                    ),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '$count 篇',
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: selected
                        ? Icon(
                            Icons.check_circle,
                            size: 20,
                            color: theme.colorScheme.primary,
                          )
                        : const Icon(Icons.chevron_right, size: 18),
                    onTap: () => Navigator.of(context).pop(name),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
