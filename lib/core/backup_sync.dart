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
