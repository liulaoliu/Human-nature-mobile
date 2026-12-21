import 'package:flutter/material.dart';

import '../viewmodels/backup_view_model.dart';

/// 填电脑地址 + 配对码的弹窗（保存时才校验，错了留在弹窗里提示）。
///
/// 备份页与首页右上角的「从电脑更新」共用；保存成功返回 true，取消返回 false。
Future<bool> showBackupSyncConfigDialog(
  BuildContext context,
  BackupViewModel vm,
) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => _SyncConfigDialog(
      initialUrl: vm.syncConfig?.baseUrl ?? '',
      initialToken: vm.syncConfig?.token ?? '',
      onSave: (String url, String token) =>
          vm.saveSyncConfig(baseUrl: url, token: token),
    ),
  );
  return saved ?? false;
}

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
    Navigator.of(context).pop(true);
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
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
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
