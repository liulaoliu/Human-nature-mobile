/// 精读页当前选中的「书」（导入的 PDF / 书分组名，或「单篇」）。
///
/// 由来（用户 2026-12-21）：导了 10 本 PDF 时，精读页不该把所有 PDF 的文章
/// 都摊出来；右上角箭头打开「选择书籍」列出所有 PDF，选中哪本，精读页就只显示
/// 哪本的文章列表。选中的书是本机偏好（丢了最多回默认），不进备份。
///
/// 这里是纯函数：键名 / 读回清洗 / 拿现有书分组校验 —— 不碰 SharedPreferences。
library;

/// 本机偏好的存储键。
const String selectedBookKey = 'reader:selectedBook';

/// 把读回来的值收拾干净：空白 -> null（= 还没选过）。
String? parseSelectedBook(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

/// 拿现有书分组校验保存过的书名，并决定没保存 / 保存的已失效时显示哪本：
///   1. 上次选的书还在 → 用它；
///   2. 否则当前文章所在的书还在 → 跟着当前文章（老版本只存了当前文章）；
///   3. 否则只剩一本书 → 直接选它（包括只有「单篇」的库）；
///   4. 都不满足（多本书又没选过）→ null，界面提示去右上角选书，不退回「全显示」。
String? resolveSelectedBook({
  String? saved,
  String? currentArticleBook,
  required Iterable<String> books,
}) {
  final existing = books.toSet();
  final picked = parseSelectedBook(saved);
  if (picked != null && existing.contains(picked)) return picked;
  final current = parseSelectedBook(currentArticleBook);
  if (current != null && existing.contains(current)) return current;
  if (existing.length == 1) return existing.single;
  return null;
}
