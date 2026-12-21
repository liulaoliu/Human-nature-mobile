/// 备份页的状态：导出 / 覆盖导入 / 合并导入。
///
/// 为什么平台能力（选文件、分享）不放这里：ViewModel 要能在 `flutter test` 里
/// 用内存库跑，一旦 import `file_picker` / `share_plus` 就得起平台通道。
/// 所以这里只收**文本**、只吐**结果**，读写文件与分享由页面做。
library;

import 'package:flutter/foundation.dart';

import '../core/backup_parse.dart';
import '../core/backup_sync.dart';
import '../data/prefs_store.dart';
import '../services/backup_service.dart';
import '../services/backup_sync_client.dart';

/// 备份 ViewModel：导出 / 覆盖导入 / 合并导入 / 从电脑拉取并合并。
class BackupViewModel extends ChangeNotifier {
  BackupViewModel(
    this._service, {
    BackupSyncClient? syncClient,
    PrefsStore? prefsStore,
  }) : _sync = syncClient ?? BackupSyncClient(),
       _prefs = prefsStore ?? PrefsStore.memory() {
    _syncConfig = parseBackupSyncConfig(_prefs.read(backupSyncConfigKey));
  }

  final BackupService _service;
  final BackupSyncClient _sync;
  final PrefsStore _prefs;

  bool _busy = false;
  String? _error;
  String _notice = '';
  BackupExportResult? _lastExport;
  BackupImportResult? _lastImport;
  BackupSyncConfig? _syncConfig;
  BackupSyncProgress? _syncProgress;

  bool get busy => _busy;
  String? get error => _error;
  String get notice => _notice;

  /// 正在从电脑拉取 / 合并时的进度；空闲（包括失败、完成）时为 null。
  BackupSyncProgress? get syncProgress => _syncProgress;

  /// 上一次导出的结果（页面拿它去写文件 + 分享）。
  BackupExportResult? get lastExport => _lastExport;

  /// 上一次导入的结果。
  BackupImportResult? get lastImport => _lastImport;

  /// 已保存的电脑同步连接设置；没配过 / 存坏了是 null。
  BackupSyncConfig? get syncConfig => _syncConfig;

  /// 导出整库。失败返回 null，原因在 [error]。
  Future<BackupExportResult?> export() async {
    if (_busy) return null;
    _busy = true;
    _error = null;
    _notice = '';
    notifyListeners();
    try {
      final result = await _service.exportAll();
      _lastExport = result;
      _notice = '导出好了：${result.summary}';
      return result;
    } catch (e) {
      _error = '导出失败：$e';
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 覆盖导入（整份替换）。
  ///
  /// 坏数据只计数不中断 —— 但要说到明处：`notice` 里带上「跳过 N 条」，
  /// 用户才知道那份文件不是完美的。
  Future<BackupImportResult?> replace(String text) {
    final prepared = identical(_previewText, text) ? _preview : null;
    _clearPreview();
    return _run(
      () => _service.replace(text, prepared: prepared),
      isMerge: false,
    );
  }

  /// 合并导入（词库互补、记录累加、同一份文件只合并一次）。
  Future<BackupImportResult?> merge(String text) {
    final prepared = identical(_previewText, text) ? _preview : null;
    _clearPreview();
    return _run(() => _service.merge(text, prepared: prepared), isMerge: true);
  }

  Future<BackupImportResult?> _run(
    Future<BackupImportResult> Function() run, {
    required bool isMerge,
  }) async {
    if (_busy) return null;
    _busy = true;
    _error = null;
    _notice = '';
    notifyListeners();
    try {
      final result = await run();
      _lastImport = result;
      _notice = isMerge ? '合并完成：${result.summary}' : '导入完成：${result.summary}';
      return result;
    } on FormatException {
      _error = '这不是 JSON 备份文件';
      return null;
    } catch (e) {
      _error = '导入失败：$e';
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 保存「从电脑同步」的连接设置（地址 + 配对码）；不合法返回 false 不落盘。
  Future<bool> saveSyncConfig({
    required String baseUrl,
    required String token,
  }) async {
    final config = makeBackupSyncConfig(baseUrl: baseUrl, token: token);
    if (config == null) return false;
    _syncConfig = config;
    await _prefs.write(backupSyncConfigKey, encodeBackupSyncConfig(config));
    notifyListeners();
    return true;
  }

  /// 从电脑拉取备份并合并进本机（只拉不推，不覆盖本机已有记录）。
  ///
  /// 走的是和「合并导入」同一个 `BackupService.merge`：词库互补、学习记录
  /// 去重累加、文章按指纹 / updatedAt 取新，不会因为重复拉取翻倍。
  Future<BackupImportResult?> pullFromPc() async {
    final config = _syncConfig;
    if (config == null) {
      _error = '先填电脑地址和配对码';
      _notice = '';
      notifyListeners();
      return null;
    }
    if (_busy) return null;
    _busy = true;
    _error = null;
    _notice = '';
    _syncProgress = const BackupSyncProgress.downloading();
    notifyListeners();
    try {
      final text = await _sync.fetchBackup(
        config,
        onProgress: (int received, int? total) {
          _syncProgress = BackupSyncProgress.downloading(
            receivedBytes: received,
            totalBytes: total,
          );
          notifyListeners();
        },
      );
      _syncProgress = const BackupSyncProgress.merging();
      notifyListeners();
      final result = await _service.merge(text);
      _lastImport = result;
      _notice = result.skipped
          ? '电脑上这次没有新变化：${result.summary}'
          : '已从电脑同步：${result.summary}';
      return result;
    } on BackupSyncException catch (e) {
      _error = e.message;
      return null;
    } on FormatException {
      _error = '电脑返回的不是 JSON 备份文件';
      return null;
    } catch (e) {
      _error = '从电脑同步失败：$e';
      return null;
    } finally {
      _busy = false;
      _syncProgress = null;
      notifyListeners();
    }
  }

  /// 只解析、不落库：给界面「先看看这份文件是什么」用。
  ///
  /// 解析结果留着给紧接着的 [replace] / [merge] 复用，同一份文本不再解析第二遍。
  ParsedBackup? peek(String text) {
    try {
      final prepared = _service.prepare(text);
      _preview = prepared;
      _previewText = text;
      return prepared.parsed;
    } catch (_) {
      _clearPreview();
      return null;
    }
  }

  PreparedBackup? _preview;
  String? _previewText;

  void _clearPreview() {
    _preview = null;
    _previewText = null;
  }

  void clearNotice() {
    if (_notice.isEmpty) return;
    _notice = '';
    notifyListeners();
  }
}
