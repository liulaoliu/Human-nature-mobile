/// 从电脑拉备份的 HTTP 客户端。
///
/// 只负责「按配置发 GET、把状态码 / 网络错误翻成人话」；拿到文本后交给
/// `BackupService.merge` 走现成的校验与幂等合并，不在这里解析大 JSON
/// （33MB+ 备份解析一次就够，解析两遍又慢又吃内存）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/backup_sync.dart';

/// 下载过程中回报已收到字节数（首个回调是 0 字节，随后每收到一块回调一次）。
typedef BackupSyncProgressCallback =
    void Function(int receivedBytes, int? totalBytes);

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
  /// 用流式读取按块回调 [onProgress]，界面能显示下载进度，而不是干等。
  Future<String> fetchBackup(
    BackupSyncConfig config, {
    BackupSyncProgressCallback? onProgress,
  }) async {
    final request = http.Request('GET', backupSyncUri(config))
      ..headers['X-Sync-Token'] = config.token
      ..headers['Accept'] = 'application/json';
    http.StreamedResponse res;
    try {
      res = await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw const BackupSyncException('从电脑拉取超时：确认手机和电脑连的是同一个热点，电脑同步端口开着');
    } catch (_) {
      throw const BackupSyncException(
        '连不上电脑：确认手机和电脑在同一个热点（或同一 Wi-Fi）、'
        '地址和端口填对，电脑防火墙允许访问',
      );
    }

    final status = res.statusCode;
    if (status == 401 || status == 403) {
      await _discard(res);
      throw const BackupSyncException('配对码不对：在电脑上运行 npm run lan:info 看当前配对码');
    }
    if (status == 404) {
      await _discard(res);
      throw const BackupSyncException('地址不对：这台电脑没开手机同步接口（检查地址和端口）');
    }
    if (status == 503) {
      await _discard(res);
      throw const BackupSyncException('电脑端数据库暂时不可用，稍后再试');
    }
    if (status != 200) {
      await _discard(res);
      throw BackupSyncException('电脑端出错（HTTP $status），稍后再试');
    }

    // dart:io 默认自动解压 gzip：此时流里的字节是解压后的，但 HTTP 头里的
    // Content-Length 仍是压缩后的长度，拿它算百分比会超过 100%。
    final compressed = (res.headers['content-encoding'] ?? '')
        .toLowerCase()
        .contains('gzip');
    final total = compressed ? null : res.contentLength;
    final builder = BytesBuilder(copy: false);
    var received = 0;
    onProgress?.call(0, total);
    try {
      await for (final chunk in res.stream.timeout(timeout)) {
        builder.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
    } on TimeoutException {
      throw const BackupSyncException('从电脑拉取超时：确认手机和电脑连的是同一个热点，电脑同步端口开着');
    } catch (_) {
      throw const BackupSyncException('从电脑下载备份中断：确认手机和电脑还在同一个热点，再试一次');
    }

    final String text;
    try {
      text = utf8.decode(builder.takeBytes());
    } on FormatException {
      throw const BackupSyncException('电脑返回的备份不是 UTF-8 文本');
    }
    if (!text.trimLeft().startsWith('{')) {
      throw const BackupSyncException('电脑返回的不是备份文件');
    }
    return text;
  }

  /// 非 200 响应把正文排空以便复用连接；排空失败不影响错误提示。
  Future<void> _discard(http.StreamedResponse res) async {
    try {
      await res.stream.drain<void>();
    } catch (_) {
      // 忽略：真正的失败原因已经按状态码写好了
    }
  }
}
