/// 从电脑拉备份：连接设置（电脑地址 + 配对码）的纯规则。
///
/// 手机端只拉不推：电脑 Web 端（`server/lanSync.ts`）在局域网单独端口暴露
/// 只读备份接口 `GET /phone/backup`，手机填好地址与配对码后拉一份标准备份
/// JSON，交给现有 `BackupService.merge` 合并进本机库。
///
/// 这里是纯函数：地址清洗、配对码校验、配置 JSON 的读写；不碰 SharedPreferences，
/// 也不发 HTTP —— 存储与网络分别在 data / services。
library;

import 'dart:convert';

/// 本机偏好里保存同步设置的键。
const String backupSyncConfigKey = 'backup:sync';

/// 电脑端同步接口路径。
const String backupSyncPath = '/phone/backup';

/// 一次同步的目标：电脑基础地址（带 scheme、不带尾斜杠）+ 配对码。
class BackupSyncConfig {
  const BackupSyncConfig({required this.baseUrl, required this.token});

  /// 例：`http://192.168.43.123:5180`。
  final String baseUrl;

  /// 电脑端 `data/lan-sync-token.txt` 里的 6 位配对码（或环境变量指定值）。
  final String token;
}

/// 清洗用户填的电脑地址：
///   - 去首尾空白；
///   - 没写 scheme 自动补 `http://`（用户一般只填 `192.168.43.123:5180`）；
///   - 只认 http / https，必须有主机名，不能带路径 / 查询 / 锚点；
///   - 去掉末尾斜杠，`http://host:5180/` 与 `http://host:5180` 等价。
///
/// 不合法返回 null（界面据此提示）。
String? normalizeSyncBaseUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed);
  final withScheme = hasScheme ? trimmed : 'http://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (uri.path.isNotEmpty && uri.path != '/') return null;
  if (uri.hasQuery || uri.hasFragment) return null;
  final normalized = Uri(
    scheme: scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  ).toString();
  return normalized.endsWith('/')
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
}

/// 把界面输入的两个框拼成可用配置；任一不合法返回 null。
BackupSyncConfig? makeBackupSyncConfig({
  required String baseUrl,
  required String token,
}) {
  final url = normalizeSyncBaseUrl(baseUrl);
  final code = token.trim();
  if (url == null || code.isEmpty) return null;
  return BackupSyncConfig(baseUrl: url, token: code);
}

/// 配置 → 偏好里存的 JSON 文本。
String encodeBackupSyncConfig(BackupSyncConfig config) => jsonEncode(
  <String, Object?>{'baseUrl': config.baseUrl, 'token': config.token},
);

/// 偏好里的 JSON → 配置；没存过 / 存坏了 / 字段不对一律返回 null（丢了重填）。
BackupSyncConfig? parseBackupSyncConfig(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final baseUrl = decoded['baseUrl'];
  final token = decoded['token'];
  if (baseUrl is! String || token is! String) return null;
  return makeBackupSyncConfig(baseUrl: baseUrl, token: token);
}

/// 拉取备份的完整 URL：`<baseUrl>/phone/backup`。
Uri backupSyncUri(BackupSyncConfig config) =>
    Uri.parse('${config.baseUrl}$backupSyncPath');

/// 从电脑同步当前进行到哪一步。
enum BackupSyncStage { downloading, merging }

/// 从电脑同步（下载 + 合并）的进度快照：不可变，由 ViewModel 更新给界面。
class BackupSyncProgress {
  const BackupSyncProgress.downloading({
    this.receivedBytes = 0,
    this.totalBytes,
  }) : stage = BackupSyncStage.downloading;

  const BackupSyncProgress.merging()
    : stage = BackupSyncStage.merging,
      receivedBytes = 0,
      totalBytes = null;

  final BackupSyncStage stage;

  /// 下载阶段已收到的字节数。
  final int receivedBytes;

  /// 预期字节数；未知 / 远端压缩（实际收到的是解压后字节）时为 null。
  final int? totalBytes;

  /// 下载进度 0..1；不知道总长或总长对不上时返回 null（界面用不确定进度条）。
  double? get fraction {
    final total = totalBytes;
    if (stage != BackupSyncStage.downloading) return null;
    if (total == null || total <= 0) return null;
    if (receivedBytes < 0 || receivedBytes > total) return null;
    return receivedBytes / total;
  }

  /// 界面显示的一句话进度。
  String get label {
    switch (stage) {
      case BackupSyncStage.merging:
        return '某鲸鱼正在合并到本机…（大库可能要几秒）';
      case BackupSyncStage.downloading:
        final total = totalBytes;
        if (total != null && total > 0 && receivedBytes <= total) {
          final pct = ((receivedBytes * 100) ~/ total).clamp(0, 100);
          return '某鲸鱼正在从电脑下载备份：${_formatBytes(receivedBytes)} / '
              '${_formatBytes(total)}（$pct%）';
        }
        if (receivedBytes > 0) {
          return '某鲸鱼正在从电脑下载备份：已收到 ${_formatBytes(receivedBytes)}';
        }
        return '某鲸鱼正在连接电脑…';
    }
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
