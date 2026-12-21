import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../widgets/status_bar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/backup_parse.dart';
import '../core/backup_sync.dart';
import '../services/backup_service.dart';
import '../viewmodels/backup_view_model.dart';

/// 开发用的真数据样本：一份完整备份 JSON（约 33MB）。
///
/// 只在 debug 包的「备份 → 导入内置样本」里读它。改数据就替换这个文件。
const String sampleBackupAsset = 'assets/data/economist-backup-2026-11-10.json';

/// 备份页：导出整库、覆盖导入、合并导入。
///
/// 平台能力都在这一层：写临时文件 + 分享（`share_plus`）、选文件（`file_picker`）。
/// ViewModel 只收文本、只吐结果，这样测试能用内存库跑。
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _sharing = false;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<BackupViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('备份')),
      body: SafeArea(
        child: Column(
          children: [
            if (vm.error != null) StatusBar.error(message: vm.error!),
            if (vm.busy) const LinearProgressIndicator(),
            if (vm.notice.isNotEmpty)
              StatusBar.notice(message: vm.notice, onClose: vm.clearNotice),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  _HintCard(),
                  const SizedBox(height: 16),
                  _ExportCard(
                    busy: _sharing || vm.busy,
                    onExport: () => _export(vm),
                  ),
                  const SizedBox(height: 16),
                  _SyncCard(
                    config: vm.syncConfig,
                    busy: vm.busy,
                    onConfig: () => _configureSync(vm),
                    onPull: () => vm.pullFromPc(),
                  ),
                  const SizedBox(height: 16),
                  _ImportCard(
                    busy: vm.busy,
                    onPick: (bool replace) => _pickAndImport(vm, replace),
                  ),
                  // 开发用：把仓库里那份真备份一键灌进来（只在 debug 包出现）。
                  if (kDebugMode) ...[
                    const SizedBox(height: 16),
                    _SampleCard(
                      busy: vm.busy,
                      onImport: () => _importSample(vm),
                    ),
                  ],
                  if (vm.lastImport != null) ...[
                    const SizedBox(height: 16),
                    _ResultCard(result: vm.lastImport!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _configureSync(BackupViewModel vm) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => _SyncConfigDialog(
        initialUrl: vm.syncConfig?.baseUrl ?? '',
        initialToken: vm.syncConfig?.token ?? '',
        onSave: (String url, String token) =>
            vm.saveSyncConfig(baseUrl: url, token: token),
      ),
    );
  }

  Future<void> _export(BackupViewModel vm) async {
    final result = await vm.export();
    if (!mounted || result == null) return;
    setState(() => _sharing = true);
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/${result.fileName}');
      await file.writeAsString(result.json, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path)],
          fileNameOverrides: <String>[result.fileName],
          subject: 'D哥帮你办 · 备份 ${result.fileName}',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('文件写不出去：$e')));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _pickAndImport(BackupViewModel vm, bool replace) async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: replace ? '选一份备份：整份替换' : '选一份备份：合并进来',
      type: FileType.custom,
      allowedExtensions: <String>['json'],
      // 真备份 80MB+：有路径就读文件，别让选择器把整份字节再经内存传一遍。
      // 某些平台只给内存字节（测试的假选择器也是），下面兜底认 bytes。
      withData: false,
    );
    if (!mounted || picked == null || picked.files.isEmpty) return;

    final platformFile = picked.files.first;
    String? text;
    try {
      final path = platformFile.path;
      final bytes = platformFile.bytes;
      if (path != null) {
        text = await File(path).readAsString();
      } else if (bytes != null) {
        text = utf8.decode(bytes);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('这个文件读不出来：$e')));
      return;
    }
    if (!mounted) return;
    if (text == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这个文件读不出来：既没有内容也没有路径')));
      return;
    }

    final parsed = vm.peek(text);
    if (!mounted) return;
    if (parsed == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这不是本应用的备份文件')));
      return;
    }
    if (replace) {
      final ok = await _confirmReplace(parsed);
      if (!mounted || !ok) return;
    }
    if (replace) {
      await vm.replace(text);
    } else {
      await vm.merge(text);
    }
  }

  /// 开发用：把 `assets/data/` 里那份真备份读进来，走覆盖导入。
  ///
  /// 只在 debug 包显示按钮；正式包不会引用这份 33MB 的样本。
  Future<void> _importSample(BackupViewModel vm) async {
    String text;
    try {
      text = await rootBundle.loadString(sampleBackupAsset);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('样本读不出来：$e')));
      return;
    }
    if (!mounted) return;
    final parsed = vm.peek(text);
    if (parsed == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('样本不是本应用的备份文件')));
      return;
    }
    final ok = await _confirmReplace(parsed);
    if (!mounted || !ok) return;
    await vm.replace(text);
  }

  Future<bool> _confirmReplace(ParsedBackup parsed) async {
    final int articleCount = parsed.articles.length;
    final int vocabCount = parsed.library?.items.length ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('按备份覆盖？'),
        content: Text(
          '会用这份文件覆盖现在的库：文章 $articleCount 篇、生词 $vocabCount 个。\n'
          '词库、练习与背单词记录整份替换；文章只覆盖文件里有的那几篇，'
          '本机多出来的会留着。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('覆盖'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }
}

class _HintCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('怎么用', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '导出：把词库、文章、背单词进度、仿写与金句记录打包成一个 JSON 文件，存到手机或发给自己。\n'
              '覆盖导入：新手机第一次搬家时用 —— 词库与各项记录按文件整份替换，'
              '文章按 id 覆盖文件里有的那几篇（本机多出来的文章留着）。\n'
              '合并导入：两台设备各有记录时用 —— 词库互相补充，练习记录按天累加；'
              '同一份文件重复合并会被认出来，不会翻倍。\n'
              '从电脑同步：手机和电脑连同一个热点 / Wi-Fi，在电脑上运行 npm run lan:info '
              '看地址与配对码；这里填好点「从电脑拉取」就合并到手机（只拉不推）。',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

/// 「从电脑同步」卡片：电脑地址 / 配对码设置 + 拉取按钮。
class _SyncCard extends StatelessWidget {
  const _SyncCard({
    required this.config,
    required this.busy,
    required this.onConfig,
    required this.onPull,
  });

  final BackupSyncConfig? config;
  final bool busy;
  final VoidCallback onConfig;
  final VoidCallback onPull;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cfg = config;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('从电脑同步', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '手机和电脑连同一个热点 / Wi-Fi：先让电脑跑着常驻服务（启动服务.cmd），'
              '在电脑上运行 npm run lan:info 看地址和配对码。\n'
              '只拉不推：把电脑上的词库、文章、学习记录合并到手机，手机里的记录不会被删。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (cfg == null)
              Text(
                '还没设置电脑地址',
                key: const ValueKey('backup-sync-empty'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              Text(
                '电脑：${cfg.baseUrl}',
                key: const ValueKey('backup-sync-address'),
                style: theme.textTheme.bodyMedium,
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const ValueKey('backup-sync-config'),
                  onPressed: busy ? null : onConfig,
                  icon: const Icon(Icons.settings_ethernet),
                  label: Text(cfg == null ? '设置电脑地址' : '修改地址'),
                ),
                FilledButton.icon(
                  key: const ValueKey('backup-sync-pull'),
                  onPressed: busy || cfg == null ? null : onPull,
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('从电脑拉取'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 填电脑地址 + 配对码的弹窗（保存时才校验，错了留在弹窗里提示）。
class _SyncConfigDialog extends StatefulWidget {
  const _SyncConfigDialog({
    required this.initialUrl,
    required this.initialToken,
    required this.onSave,
  });

  final String initialUrl;
  final String initialToken;
  final Future<bool> Function(String baseUrl, String token) onSave;

  @override
  State<_SyncConfigDialog> createState() => _SyncConfigDialogState();
}

class _SyncConfigDialogState extends State<_SyncConfigDialog> {
  late final TextEditingController _url;
  late final TextEditingController _token;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.initialUrl);
    _token = TextEditingController(text: widget.initialToken);
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await widget.onSave(_url.text, _token.text);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _saving = false;
        _error = '地址或配对码填得不对';
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('电脑同步设置'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey('backup-sync-url'),
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '电脑地址',
              hintText: '例如 192.168.43.123:5180',
              helperText: '只填 IP:端口 就行，http:// 会自动补',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('backup-sync-token'),
            controller: _token,
            decoration: const InputDecoration(
              labelText: '配对码',
              hintText: '电脑上运行 npm run lan:info 查看',
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('backup-sync-save'),
          onPressed: _saving ? null : _save,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _ExportCard extends StatelessWidget {
  const _ExportCard({required this.busy, required this.onExport});

  final bool busy;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('导出', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '整库导出一个 JSON 文件。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busy ? null : onExport,
              icon: const Icon(Icons.ios_share),
              label: const Text('导出并分享'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportCard extends StatelessWidget {
  const _ImportCard({required this.busy, required this.onPick});

  final bool busy;
  final void Function(bool replace) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('导入', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '新手机搬家选「覆盖导入」；两台设备合记录选「合并导入」。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.tonalIcon(
                  onPressed: busy ? null : () => onPick(false),
                  icon: const Icon(Icons.merge_type),
                  label: const Text('合并导入'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => onPick(true),
                  icon: const Icon(Icons.restore),
                  label: const Text('覆盖导入'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 开发用卡片：一键导入仓库里的真数据样本（只在 debug 包出现）。
class _SampleCard extends StatelessWidget {
  const _SampleCard({required this.busy, required this.onImport});

  final bool busy;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text('开发用', style: theme.textTheme.titleMedium),
                const SizedBox(width: 8),
                Chip(
                  label: const Text('debug'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '把仓库里那份真备份（10,892 词 / 50 篇）灌进来，'
              '省得每次都去选文件。正式包不会显示这个按钮。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: busy ? null : onImport,
              icon: const Icon(Icons.science_outlined),
              label: const Text('导入内置样本'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.result});

  final BackupImportResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('上一次导入', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(result.summary),
            if (result.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final String line in result.warnings)
                Text(
                  '· $line',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                  ),
                ),
            ],
            if (result.errors.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final String line in result.errors.take(5))
                Text(
                  '· $line',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              if (result.errors.length > 5)
                Text(
                  '…还有 ${result.errors.length - 5} 条',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ],
        ),
      ),
    );
  }
}
