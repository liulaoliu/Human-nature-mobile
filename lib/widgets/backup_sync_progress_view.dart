import 'package:flutter/material.dart';

import '../core/backup_sync.dart';

/// 从电脑拉取 / 合并的进度条与当前步骤文案（首页与备份页共用）。
class BackupSyncProgressView extends StatelessWidget {
  const BackupSyncProgressView({super.key, required this.progress});

  final BackupSyncProgress progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('backup-sync-progress'),
      width: double.infinity,
      color: scheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            progress.label,
            key: const ValueKey('backup-sync-progress-label'),
            style: TextStyle(color: scheme.onSecondaryContainer),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: progress.fraction, minHeight: 4),
        ],
      ),
    );
  }
}
