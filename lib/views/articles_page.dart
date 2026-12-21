/// 精读入口：当前文章标题 + 可展开的搜索栏 + 当前选中书的文章列表 + 粘贴新建。
///
/// 只做两件事：把 ViewModel 的状态摆出来、把用户动作转成 ViewModel 调用。
///
/// 为什么这里要读 [CurrentArticleViewModel]（用户 2026-11-12 的要求）：
/// 「哪一篇是当前文章」原来只是精读页自己的临时状态，别的模块拿不到。
/// 现在它是一份全局状态，这一页既是它的**唯一写入方**（选文章 / 新建 / 删篇回落），
/// 也是它的显示方：标题栏写着「精读 · 当前那篇」，用户一眼知道别的模块会跟哪篇走。
///
/// 书（导入的 PDF）也是同一份 VM 记着（用户 2026-12-21 的要求）：
/// 精读页只显示**当前选中书**的文章列表；右上角下箭头弹出的「选择书籍」面板
/// （`book_picker.dart`）才列出所有 PDF。多本书又没选过时只提示去选书，
/// 不把全部 PDF 的文章摊出来。
library;

import 'package:flutter/material.dart';
import '../widgets/status_bar.dart';
import 'package:provider/provider.dart';

import '../core/article_order.dart';
import '../core/article_vocab.dart' show articleVocabCount;
import '../viewmodels/current_article_view_model.dart';
import '../viewmodels/reader_view_model.dart';
import 'article_picker.dart'
    show ArticleSearchField, articleSearchMatches;
import 'book_picker.dart';
import 'reader_page.dart';

/// 文章列表页。
class ArticlesPage extends StatefulWidget {
  const ArticlesPage({super.key});

  @override
  State<ArticlesPage> createState() => _ArticlesPageState();
}

class _ArticlesPageState extends State<ArticlesPage> {
  final TextEditingController _query = TextEditingController();

  /// 搜索栏默认收着（用户要求「点开默认关闭的下拉列表」）。
  bool _searching = false;

  final ScrollController _scroll = ScrollController();

  /// 每篇文章一个 GlobalKey，用来把「本篇」滚进视野。
  final Map<String, GlobalKey> _tileKeys = <String, GlobalKey>{};

  /// 已经定位过的那一篇：同一篇不重复滚（每次 build 都会调一次定位）。
  String _revealedFor = '';

  /// 一行的高度，用来在目标行还没建出来时先估算跳转位置。
  ///
  /// 首帧量到的真实值会覆盖它；[ListTile] 标题一行 + 副标题一行的常规高是 72。
  double _tileExtent = 72;

  /// 定位最多试几轮：每轮「跳到估算位置 → 等一帧 → 看目标行建出来没」。
  static const int _revealTries = 6;

  @override
  void initState() {
    super.initState();
    // 首屏拉列表；`mounted` 判断放在 ViewModel 里没必要，这里只防 setState。
    //
    // 用 `bootstrap()` 而不是 `loadArticles()`：列表上的「N 个生词」是按词库的
    // 按篇条目数的（见 [articleVocabCount]），不把词库一起读进来，那一列永远是 0。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<ReaderViewModel>().bootstrap();
      context.read<CurrentArticleViewModel>().bootstrap();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 进页面就把「本篇」滚到眼前（用户 m12872：「懒得滑」）。
  ///
  /// 只在「当前文章变了 / 第一次画出列表」时滚一次 —— build 每次都会调它，
  /// 所以用 [_revealedFor] 记住已经定位过哪一篇，避免用户自己滑动后被弹回去。
  void _revealCurrent(List<ArticleRow> rows, String? articleId) {
    if (articleId == null || articleId.isEmpty) return;
    if (_revealedFor == articleId) return;
    final index = rows.indexWhere((ArticleRow row) => row.id == articleId);
    // 当前这篇不在当前书里（或搜索没匹配到）：不动，等切到它所在的书再定位。
    if (index < 0) return;
    _revealedFor = articleId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _revealAt(articleId, index, attempt: 0);
    });
  }

  /// 把第 [index] 项滚进可视区；那一项还没建出来就先按估算位置跳过去。
  ///
  /// 为什么不能一次 `ensureVisible` 就完事：`ListView.builder` 只建可视区附近的行，
  /// 「本篇」在第 40 篇时它的 Element 根本不存在，拿不到 context。于是先按
  /// 行高 [_tileExtent] 估算偏移 `jumpTo` 过去，
  /// 等这一帧建出目标行、下一帧再精确对齐。只重试 [_revealTries] 轮，不是轮询。
  void _revealAt(
    String articleId,
    int index, {
    required int attempt,
  }) {
    if (!mounted) return;
    final target = _tileKeys[articleId]?.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    if (attempt >= _revealTries || !_scroll.hasClients) return;
    // 顺手量一下真实行高，估算就越来越准（首帧只有默认值）。
    for (final GlobalKey key in _tileKeys.values) {
      final box = key.currentContext?.findRenderObject();
      if (box is RenderBox && box.size.height > 0) {
        _tileExtent = box.size.height;
        break;
      }
    }
    final before = index * _tileExtent;
    final position = _scroll.position;
    final center = before + _tileExtent / 2 - position.viewportDimension / 2;
    final offset = center.clamp(0.0, position.maxScrollExtent);
    if ((offset - position.pixels).abs() < 1) {
      // 跳不动了（已经到底/到顶）说明这一行就在附近，再等一帧看有没有建出来。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealAt(articleId, index, attempt: attempt + 1);
      });
      return;
    }
    _scroll.jumpTo(offset);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealAt(articleId, index, attempt: attempt + 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ReaderViewModel>();
    final cur = context.watch<CurrentArticleViewModel>();
    final theme = Theme.of(context);
    final allRows = vm.articles;
    final groups = groupSavedArticles(allRows);
    final pickedBook = cur.selectedBook;
    // 选中的书已不在现有分组里（还没刷新到）时当作没选，不显示空列表误导。
    final selectedBook = pickedBook != null &&
            groups.any((group) => group.$1 == pickedBook)
        ? pickedBook
        : null;
    final bookRows = selectedBook == null
        ? const <ArticleRow>[]
        : articlesInBook(allRows, selectedBook);
    final rows = articleSearchMatches(bookRows, _query.text);
    _revealCurrent(rows, cur.articleId);
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('精读'),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                // 「精读 · 当前那篇」—— 这一篇决定别的模块用哪篇文章的数据。
                '· ${cur.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('articles-search-toggle'),
            tooltip: _searching ? '收起搜索' : '搜文章标题',
            isSelected: _searching,
            icon: Icon(_searching ? Icons.search_off : Icons.search),
            onPressed: selectedBook == null
                ? null
                : () => setState(() {
                      _searching = !_searching;
                      if (!_searching) _query.clear();
                    }),
          ),
          IconButton(
            key: const ValueKey('articles-pick'),
            tooltip: '选择书籍',
            icon: const Icon(Icons.expand_more),
            onPressed: allRows.isEmpty ? null : () => _pickBook(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openPasteSheet(context),
        icon: const Icon(Icons.add),
        label: const Text('粘贴新建'),
      ),
      body: Column(
        children: [
          if (vm.error != null) StatusBar.error(message: vm.error!),
          if (cur.error != null) StatusBar.error(message: cur.error!),
          if (vm.busy || cur.busy) const LinearProgressIndicator(minHeight: 2),
          if (_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: ArticleSearchField(
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
              ),
            ),
          if (selectedBook != null)
            _BookBar(
              name: selectedBook,
              count: bookRows.length,
              onTap: () => _pickBook(context),
            ),
          Expanded(
            child: allRows.isEmpty
                ? _EmptyState(textTheme: theme.textTheme)
                : selectedBook == null
                    ? _NoBookSelected(onPick: () => _pickBook(context))
                    : rows.isEmpty
                        ? _NoMatch(query: _query.text.trim())
                        : ListView.builder(
                            controller: _scroll,
                            itemCount: rows.length,
                            itemBuilder: (context, i) {
                              final row = rows[i];
                              return _ArticleTile(
                                key: _tileKeys.putIfAbsent(
                                  row.id,
                                  () => GlobalKey(),
                                ),
                                row: row,
                                // 生词数按词库的按篇条目算：payload 里的 sentences[].vocab
                                // 在 Web 导出的备份里全是空的，照它数会显示 0（用户实测）。
                                wordCount: articleVocabCount(vm.library, row.id),
                                current: row.id == cur.articleId,
                                onOpen: () => _open(context, row.id),
                                onRemove: () => _remove(context, row.id),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }

  /// 选一篇：先写全局（别的模块立刻跟着换），再开阅读页。
  Future<void> _open(BuildContext context, String id) async {
    await _select(context, id);
  }

  Future<void> _select(BuildContext context, String id) async {
    final cur = context.read<CurrentArticleViewModel>();
    final vm = context.read<ReaderViewModel>();
    await cur.select(id);
    await vm.openArticle(id);
    if (!context.mounted) return;
    if (vm.current == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ReaderPage()),
    );
    // 从阅读页回来：列表可能变了（新建 / 改名），刷新一遍。
    if (!context.mounted) return;
    await cur.refresh();
    await vm.loadArticles();
  }

  /// 右上角下箭头：打开「选择书籍」面板（列出所有 PDF），选中后精读页只看这本。
  Future<void> _pickBook(BuildContext context) async {
    final cur = context.read<CurrentArticleViewModel>();
    final vm = context.read<ReaderViewModel>();
    final name = await pickBook(
      context,
      articles: vm.articles,
      currentBook: cur.selectedBook,
    );
    if (name == null || !context.mounted) return;
    final changed = await cur.selectBook(name);
    if (!context.mounted || !changed) return;
    // 换书：清掉搜索、旧书的定位记录与行 key，回到新书顶部；
    // 当前篇若在新书里，_revealCurrent 会把它滚到眼前。
    _query.clear();
    _revealedFor = '';
    _tileKeys.clear();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _searching = false;
    });
  }

  Future<void> _remove(BuildContext context, String id) async {
    final vm = context.read<ReaderViewModel>();
    final cur = context.read<CurrentArticleViewModel>();
    await vm.removeArticle(id);
    // 删掉的正好是当前那篇：全局回落成「没选」，不自动换第一篇。
    await cur.refresh();
  }

  Future<void> _openPasteSheet(BuildContext context) async {
    final vm = context.read<ReaderViewModel>();
    final cur = context.read<CurrentArticleViewModel>();
    final result = await showModalBottomSheet<({String title, String text})>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _PasteSheet(),
    );
    if (result == null || !context.mounted) return;
    final created =
        await vm.createFromPaste(raw: result.text, title: result.title);
    if (created == null || !context.mounted) return;
    // 新建的那篇直接成为全局当前文章 —— 用户刚贴完就是要读它。
    await cur.refresh();
    await cur.select(created.id);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ReaderPage()),
    );
    if (!context.mounted) return;
    await cur.refresh();
    await vm.loadArticles();
  }
}

/// 当前选中书的栏：`📖 <书名>` + 篇数；点一下也能重新选书。
class _BookBar extends StatelessWidget {
  const _BookBar({
    required this.name,
    required this.count,
    required this.onTap,
  });

  final String name;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSingle = name == singleArticleGroup;
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: InkWell(
        key: const ValueKey('articles-book-bar'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(
                isSingle ? Icons.article_outlined : Icons.menu_book_outlined,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isSingle ? singleArticleGroup : '📖 $name',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '共 $count 篇',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 多本书还没选过：只提示去选书，不把全部 PDF 的文章摊出来。
class _NoBookSelected extends StatelessWidget {
  const _NoBookSelected({required this.onPick});

  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.menu_book_outlined,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text('还没有选择书籍', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              '点右上角箭头选一本 PDF，这里只显示这本书的文章。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              key: const ValueKey('articles-book-empty-pick'),
              onPressed: onPick,
              child: const Text('选择书籍'),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoMatch extends StatelessWidget {
  const _NoMatch({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          '没有标题匹配「$query」。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.textTheme});

  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.article_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text('还没有文章', style: textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              '点右下角「粘贴新建」，把一段英文贴进来就能开始精读。',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _ArticleTile extends StatelessWidget {
  const _ArticleTile({
    super.key,
    required this.row,
    required this.onOpen,
    required this.onRemove,
    required this.wordCount,
    this.current = false,
  });

  final ArticleRow row;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  /// 这一篇收了多少个词条（按词库的按篇条目算，不看 payload）。
  final int wordCount;

  /// 是不是全局「当前文章」—— 打勾，让用户知道别的模块会跟哪篇走。
  final bool current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      selected: current,
      leading: current
          ? Icon(Icons.check_circle, size: 20, color: theme.colorScheme.primary)
          : null,
      title: Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        _subtitleOf(row),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onTap: onOpen,
      onLongPress: () => _confirmRemove(context),
    );
  }

  String _subtitleOf(ArticleRow row) {
    final parts = <String>[];
    if (row.book != null && row.book!.isNotEmpty) parts.add(row.book!);
    parts.add('${row.sentenceCount} 句');
    parts.add('$wordCount 个生词');
    return parts.join(' · ');
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删掉这篇文章？'),
        content: Text('「${row.title}」会被删除，词库里已收的生词不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) onRemove();
  }
}

/// 粘贴新建：标题可选，正文必填。
class _PasteSheet extends StatefulWidget {
  const _PasteSheet();

  @override
  State<_PasteSheet> createState() => _PasteSheetState();
}

class _PasteSheetState extends State<_PasteSheet> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + insets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('粘贴新建', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: const InputDecoration(
              labelText: '标题（可空，空则「未命名」）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: '英文正文',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () {
              final text = _text.text;
              if (text.trim().isEmpty) return;
              Navigator.of(context).pop((title: _title.text, text: text));
            },
            child: const Text('新建并开始读'),
          ),
        ],
      ),
    );
  }
}
