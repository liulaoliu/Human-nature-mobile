/// 从电脑拉备份的 HTTP 客户端。
///
/// 只负责「按配置发 GET、把状态码 / 网络错误翻成人话」；拿到文本后交给
/// `BackupService.merge` 走现成的校验与幂等合并，不在这里解析大 JSON
/// （33MB+ 备份解析一次就够，解析两遍又慢又吃内存）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/backup_sync.dart';

/// 同步失败时给人看的原因（界面 / ViewModel 直接显示 [message]）。
class BackupSyncException implements Exception {
  const BackupSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 手机端同步客户端。可注入 `http.Client` 与超时给测试。
class BackupSyncClient {
  BackupSyncClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 120),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  /// 拉一份电脑端生成的备份 JSON 文本；失败抛 [BackupSyncException]。
  ///
  /// 超时给 120 秒：大库备份几十 MB，热点网速 + 电脑端现拼 JSON 都需要时间。
  Future<String> fetchBackup(BackupSyncConfig config) async {
    final uri = backupSyncUri(config);
    http.Response res;
    try {
      res = await _client.get(
        uri,
        headers: <String, String>{
          'X-Sync-Token': config.token,
          'Accept': 'application/json',
        },
      ).timeout(timeout);
    } on TimeoutException {
      throw const BackupSyncException(
        '从电脑拉取超时：确认手机和电脑连的是同一个热点，电脑同步端口开着',
      );
    } catch (_) {
      throw const BackupSyncException(
        '连不上电脑：确认手机和电脑在同一个热点（或同一 Wi-Fi）、'
        '地址和端口填对，电脑防火墙允许访问',
      );
    }

    final status = res.statusCode;
    if (status == 401 || status == 403) {
      throw const BackupSyncException(
        '配对码不对：在电脑上运行 npm run lan:info 看当前配对码',
      );
    }
    if (status == 404) {
      throw const BackupSyncException(
        '地址不对：这台电脑没开手机同步接口（检查地址和端口）',
      );
    }
    if (status == 503) {
      throw const BackupSyncException('电脑端数据库暂时不可用，稍后再试');
    }
    if (status != 200) {
      throw BackupSyncException('电脑端出错（HTTP $status），稍后再试');
    }

    final String text;
    try {
      text = utf8.decode(res.bodyBytes);
    } on FormatException {
      throw const BackupSyncException('电脑返回的备份不是 UTF-8 文本');
    }
    if (!text.trimLeft().startsWith('{')) {
      throw const BackupSyncException('电脑返回的不是备份文件');
    }
    return text;
  }
}
