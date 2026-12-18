/// 备份编排：导出整库 / 覆盖导入 / 合并导入。
///
/// 为什么在 `services/` 而不是 `core/`：它要读写三个仓储（文章、词库、学习记录），
/// core 不许碰 data。为什么不让界面直接做：三步落库有先后顺序（词库 → 文章 → 统计），
/// 任何一步失败都得告诉用户停在哪一步，散在界面里迟早写漏。
///
/// 与 Web 版 `src/reader/hooks/backupIO.ts` 的 `onImportBackup` / `onMergeBackup` 同口径：
///   - **覆盖导入**：整份替换。词库空 / 全坏时不覆盖（否则一份坏文件就把词库清空）。
///   - **合并导入**：词库互补（本机优先）、学习记录按段累加去重、文章按指纹去重保存。
///   - **同一份文件不重复合并**：先算 `backupFingerprint` 查导入账本。
///     指纹**必须**在词库落盘成功之后才记 —— 写库失败却记了指纹，用户重导同一份会被跳过。
///
/// 只收文本、只吐结果，不碰文件与分享：选文件 / 分享交给界面
/// （`file_picker` / `share_plus` 是平台能力，塞进来就没法用内存库测了）。
library;

import 'dart:convert';

import '../core/backup_parse.dart';
import '../core/golden_article.dart';
import '../core/golden_parse.dart';
import '../core/import_ledger.dart';
import '../core/merge_backup.dart';
import '../core/production_draft.dart';
import '../data/db/backup_export.dart';
import '../data/prefs_store.dart';
import '../data/repositories/article_repository.dart';
import '../data/repositories/learning_repository.dart';
import '../data/repositories/vocab_repository.dart';
import '../models/document.dart';
import '../models/vocab.dart';

/// 导出结果：JSON 文本 + 文件名 + 一句能念给用户的概况。
class BackupExportResult {
  const BackupExportResult({
    required this.json,
    required this.fileName,
    required this.articleCount,
    required this.vocabCount,
  });

  final String json;
  final String fileName;
  final int articleCount;
  final int vocabCount;

  String get summary => '文章 $articleCount 篇 · 生词 $vocabCount 个';
}

/// 导入结果。
///
/// [skipped] 为 true 表示这份文件以前合并过（按指纹判），什么都没动。
class BackupImportResult {
  const BackupImportResult({
    required this.articleCount,
    required this.vocabCount,
    required this.dropped,
    this.errors = const <String>[],
    this.warnings = const <String>[],
    this.skipped = false,
  });

  final int articleCount;
  final int vocabCount;

  /// 守卫丢掉的坏条目数（界面必须提示，不许静默变成空库）。
  final int dropped;
  final List<String> errors;

  /// 导入成功了、但有东西没进来（App 里还没有对应设置位的字段）。
  ///
  /// 与 [errors] 分开：这不是坏数据，用户不用去修文件，但也不能静默吞掉 ——
  /// 从 Web 版换过来的用户会以为目标 / 备忘录也带过来了（33.13）。
  final List<String> warnings;

  /// 同一份文件已经合并过。
  final bool skipped;

  String get summary {
    if (skipped) return '这份文件已经合并过了，没有重复导入';
    final base = '文章 $articleCount 篇 · 生词 $vocabCount 个';
    if (dropped == 0) return base;
    return '$base · 跳过 $dropped 条坏数据';
  }
}

/// 解析好的备份 + 覆盖导入需要的原始键存在标记。
///
/// 界面「先看看这份文件是什么」再落库时把这份结果传回 [BackupService.replace] /
/// [BackupService.merge]，避免 84MB 备份被 `jsonDecode` + 校验两遍。
class PreparedBackup {
  const PreparedBackup({required this.parsed, required this.hasLearningKeys});

  final ParsedBackup parsed;
  final bool hasLearningKeys;
}

/// 备份编排。
class BackupService {
  BackupService({
    required ArticleRepository articles,
    required VocabRepository vocab,
    required LearningRepository learning,
    PrefsStore? prefsStore,
  }) : _articlesRepo = articles,
       _vocabRepo = vocab,
       _learningRepo = learning,
       _store = prefsStore ?? PrefsStore.memory();

  final ArticleRepository _articlesRepo;
  final VocabRepository _vocabRepo;
  final LearningRepository _learningRepo;
  final PrefsStore _store;

  /// 把整库打成一份能换电脑用的 JSON。
  ///
  /// 奶牛工棚的会话草稿（`production:drafts`）会带上，换机器 / 重装后能接着写（33.13）。
  /// `readGoal` / `goalMemo` 仍然不带：App 里还没有「每日目标」界面，没有存储侧 ——
  /// 与 Web 版导出的差值就只有这两个可选键，导入侧会明说没接收（见 [replace]）。
  Future<BackupExportResult> exportAll({DateTime? now}) async {
    final at = now ?? DateTime.now();
    final library = await _vocabRepo.load();
    final articles = await _articlesRepo.loadAll();
    final learning = await _learningRepo.load();
    final drafts = _store.loadProductionDrafts();

    final payload = backupPayload(
      library: library,
      articles: articles,
      learning: learning,
      productionDraft: drafts.isEmpty ? null : productionDraftMapToJson(drafts),
      exportedAt: at.toUtc().toIso8601String(),
    );

    return BackupExportResult(
      json: encodeBackupJson(payload),
      fileName: backupFileName(_dayKey(at)),
      articleCount: articles.length,
      vocabCount: library?.items.length ?? 0,
    );
  }

  /// 解析一份备份文本。
  ///
  /// 抛 [FormatException] 表示根本不是 JSON；结构不对不抛，交给守卫计数。
  ParsedBackup parse(String text) {
    final decoded = jsonDecode(text);
    return parseBackupPayload(decoded);
  }

  /// 解析一次并留下覆盖导入要用的标记（见 [replace]）。
  PreparedBackup prepare(String text) {
    final decoded = jsonDecode(text);
    final parsed = parseBackupPayload(decoded);
    return PreparedBackup(
      parsed: parsed,
      hasLearningKeys: _hasLearningKeys(decoded),
    );
  }

  /// 覆盖导入：整份替换。
  ///
  /// 词库为 null（空 / 全坏）时不覆盖现有词库；备份里根本没有学习记录键时
  /// 也不清空现有统计 —— 「没写」不等于「要清空」。
  ///
  /// 传 [prepared]（来自 [prepare]）可复用已经解析好的结果，少解一遍整份 JSON。
  Future<BackupImportResult> replace(
    String text, {
    PreparedBackup? prepared,
  }) async {
    final prep = prepared ?? prepare(text);
    final parsed = prep.parsed;

    final library = parsed.library;
    if (library != null) {
      // 覆盖导入本来就是要整份替换，所以 transform 直接返回备份里那份；
      // 走 [VocabRepository.replaceAll] 是为了拿写锁并重试：解析这份文件
      // 要几秒，期间用户可能刚在背单词页判过一次分，带锁写能保证要么按顺序
      // 落盘、要么重来一次，而不是两个写入互相踩（33.3）。
      await _vocabRepo.replaceAll(library);
    }

    await _articlesRepo.saveAll(parsed.articles);

    if (prep.hasLearningKeys) {
      await _learningRepo.writeAll(parsed.learning);
    }

    // 奶牛工棚草稿：整份替换就是「以备份为准」（与 Web `onImportBackup` 同口径：
    // 那边是 `writeRaw(PRODUCTION_DRAFT_KEY, normalize(...))`，不跟本机合并）。
    await _writeDrafts(parsed.productionDraft, mergeWithCurrent: false);

    return BackupImportResult(
      articleCount: parsed.articles.length,
      vocabCount: library?.items.length ?? 0,
      dropped: parsed.dropped,
      errors: parsed.errors,
      warnings: _unsupportedNotes(parsed),
    );
  }

  /// 合并导入：词库互补、记录累加、同一份文件只合并一次。
  Future<BackupImportResult> merge(
    String text, {
    PreparedBackup? prepared,
  }) async {
    final fingerprint = backupFingerprint(text);
    final ledger = _store.loadImportedBackups();
    if (hasImported(ledger, fingerprint)) {
      return const BackupImportResult(
        articleCount: 0,
        vocabCount: 0,
        dropped: 0,
        skipped: true,
      );
    }

    final parsed = (prepared ?? prepare(text)).parsed;

    // ① 词库：先合并落盘。这一步失败不能记账（下面才 rememberImport）。
    final incomingLibrary = parsed.library;
    if (incomingLibrary != null) {
      // 合并必须以**最新那版**为底：解析备份要几秒，期间用户在别的页面标词
      // 的话，先 load 的旧快照会把那些词挤掉（33.3）。
      await _vocabRepo.mergeAndSave(
        (VocabLibrary current) => mergeLibraries(current, incomingLibrary),
      );
    }

    // ② 文章：正文按 updatedAt 取较新那侧，金句课两边取并集（33.6）。
    final existingById = await _articlesRepo.loadByIds(
      parsed.articles.map((a) => a.id),
    );
    final toSave = <SavedArticle>[];
    for (final incoming in parsed.articles) {
      final existing = existingById[incoming.id];
      // 本机这篇在本机被改过（更新的 updatedAt）时不能被旧备份盖回去：
      // 「合并」是把另一台机器的数据并过来，不是用备份还原（33.6）。
      final newer = pickNewerArticle(incoming: incoming, existing: existing);
      final golden = mergeGoldenIntoArticle(
        existing: existing == null ? null : goldenLessonOf(existing),
        incoming: goldenLessonOf(incoming),
        existingUpdatedAt: existing?.updatedAt ?? '',
        incomingUpdatedAt: incoming.updatedAt,
      );
      final merged = withGoldenLesson(newer, golden);
      existingById[incoming.id] = merged;
      toSave.add(merged);
    }
    await _articlesRepo.saveAll(toSave);

    // ③ 学习记录：16 段各自去重 / 累加。
    final current = await _learningRepo.load();
    final mergedLearning = mergeLearningData(current, parsed.learning);
    await _learningRepo.writeAll(mergedLearning);

    // ④ 奶牛工棚草稿：同一篇同一吃法取较新那份（Web `onMergeBackup` 同口径）。
    await _writeDrafts(parsed.productionDraft, mergeWithCurrent: true);

    await _store.saveImportedBackups(rememberImport(ledger, fingerprint));

    return BackupImportResult(
      articleCount: parsed.articles.length,
      vocabCount: incomingLibrary?.items.length ?? 0,
      dropped: parsed.dropped,
      errors: parsed.errors,
      warnings: _unsupportedNotes(parsed),
    );
  }

  /// 把备份里的草稿写进本机（33.13）。
  ///
  /// [mergeWithCurrent] 为 true 走「同一篇同一吃法取较新那份」；覆盖导入直接以备份为准。
  /// 备份里没有这个键就什么都不做 —— 「没写」不等于「要清空」，和词库同一个规矩。
  Future<void> _writeDrafts(
    Object? raw, {
    required bool mergeWithCurrent,
  }) async {
    if (raw == null) return;
    final incoming = normalizeProductionDraftMap(raw);
    if (incoming.isEmpty) return;
    if (!mergeWithCurrent) {
      await _store.saveProductionDrafts(incoming);
      return;
    }
    final current = _store.loadProductionDrafts();
    await _store.saveProductionDrafts(
      mergeProductionDraftMaps(current, incoming),
    );
  }
}

/// 备份里有、App 里还没存储侧的字段（33.13）。
///
/// 不静默吞：从 Web 版换过来的用户会以为「每日目标 / 备忘录」也带过来了。
/// 这不是坏数据，所以进 [BackupImportResult.warnings] 而不是 `errors`。
List<String> _unsupportedNotes(ParsedBackup parsed) {
  final notes = <String>[];
  if (parsed.readGoal != null) {
    notes.add('备份里的「每日阅读目标」没有导入：App 还没有这个设置位');
  }
  if (parsed.goalMemo != null && parsed.goalMemo!.isNotEmpty) {
    notes.add('备份里的「目标备忘录」没有导入：App 还没有这个设置位');
  }
  return notes;
}

/// 备份里有没有任何一段学习记录（键名沿用历史名，见 `backupLearningKeys`）。
///
/// 只看「有没有这个键」，不看内容空不空：整份覆盖导入时键在就是要按备份走，
/// 键不在才说明这份文件没带学习记录（比如只导一个词库）。
bool _hasLearningKeys(Object? decoded) {
  if (decoded is! Map) return false;
  final data = decoded['data'];
  final root = data is Map ? data : decoded;
  for (final key in backupLearningKeys.values) {
    if (root.containsKey(key)) return true;
  }
  return false;
}

String _dayKey(DateTime at) {
  final local = at.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}
