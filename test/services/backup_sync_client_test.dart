import 'dart:async';
import 'dart:convert';

import 'package:dlaoshi_app/core/backup_sync.dart';
import 'package:dlaoshi_app/services/backup_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _config = BackupSyncConfig(
  baseUrl: 'http://192.168.43.5:5180',
  token: '123456',
);

void main() {
  test('[Dart] GET /phone/backup 并带 X-Sync-Token，按 UTF-8 返回正文', () async {
    http.Request? seen;
    final client = BackupSyncClient(
      client: MockClient((request) async {
        seen = request;
        return http.Response.bytes(
          utf8.encode('{"version":1,"articles":[{"title":"测试"}]}'),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      }),
    );

    final text = await client.fetchBackup(_config);
    expect(seen, isNotNull);
    expect(seen!.method, 'GET');
    expect(seen!.url.toString(), 'http://192.168.43.5:5180/phone/backup');
    expect(
      seen!.headers['X-Sync-Token'] ?? seen!.headers['x-sync-token'],
      '123456',
    );
    expect(text, contains('测试'));
  });

  test('[Dart] 401/403 → 配对码不对；404 → 地址不对；503/500 → 电脑端出错', () async {
    Future<String> messageFor(int status) async {
      final client = BackupSyncClient(
        client: MockClient((_) async => http.Response('{}', status)),
      );
      try {
        await client.fetchBackup(_config);
        fail('应该抛 BackupSyncException');
      } on BackupSyncException catch (e) {
        return e.message;
      }
    }

    expect(await messageFor(401), contains('配对码不对'));
    expect(await messageFor(403), contains('配对码不对'));
    expect(await messageFor(404), contains('地址不对'));
    expect(await messageFor(503), contains('数据库'));
    expect(await messageFor(500), contains('HTTP 500'));
  });

  test('[Dart] 200 但不是 JSON 对象 / 不是 UTF-8 → 明确报错', () async {
    final notJson = BackupSyncClient(
      client: MockClient((_) async => http.Response('<html>no</html>', 200)),
    );
    await expectLater(
      notJson.fetchBackup(_config),
      throwsA(
        isA<BackupSyncException>().having(
          (e) => e.message,
          'message',
          contains('不是备份文件'),
        ),
      ),
    );

    final badUtf8 = BackupSyncClient(
      client: MockClient(
        (_) async => http.Response.bytes(<int>[0xff, 0xfe, 0x7b], 200),
      ),
    );
    await expectLater(
      badUtf8.fetchBackup(_config),
      throwsA(
        isA<BackupSyncException>().having(
          (e) => e.message,
          'message',
          contains('UTF-8'),
        ),
      ),
    );
  });

  test('[Dart] 流式下载逐块回报进度；gzip 响应不拿压缩长度算百分比', () async {
    final chunks = <List<int>>[
      utf8.encode('{"version":1,"articles":['),
      utf8.encode('{"title":"分块"}'),
      utf8.encode(']}'),
    ];
    final total = chunks.fold<int>(0, (sum, c) => sum + c.length);
    final progress = <(int, int?)>[];
    final plain = BackupSyncClient(
      client: MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          Stream<List<int>>.fromIterable(chunks),
          200,
          contentLength: total,
          headers: const <String, String>{'content-type': 'application/json'},
        ),
      ),
    );
    final text = await plain.fetchBackup(
      _config,
      onProgress: (received, total) => progress.add((received, total)),
    );
    expect(text, contains('分块'));
    expect(progress.first, (0, total));
    expect(progress.last, (total, total));
    expect(
      progress.map((p) => p.$1).toList(),
      containsAll(<int>[0, chunks[0].length, total]),
    );

    // 真机拉电脑走 gzip：dart:io 已自动解压，收到的字节数和 Content-Length 口径不同。
    final gzipProgress = <(int, int?)>[];
    final gzip = BackupSyncClient(
      client: MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          Stream<List<int>>.fromIterable(chunks),
          200,
          contentLength: 10,
          headers: const <String, String>{
            'content-encoding': 'gzip',
            'content-type': 'application/json',
          },
        ),
      ),
    );
    await gzip.fetchBackup(
      _config,
      onProgress: (received, total) => gzipProgress.add((received, total)),
    );
    expect(gzipProgress.every((p) => p.$2 == null), isTrue);
    expect(gzipProgress.last.$1, total);
  });

  test('[Dart] 下载中途断流 → 提示下载中断而不是回一份半截 JSON', () async {
    final broken = BackupSyncClient(
      client: MockClient.streaming((request, body) async {
        final controller = StreamController<List<int>>();
        Future<void>.microtask(() async {
          controller.add(utf8.encode('{"version":1'));
          await Future<void>.delayed(const Duration(milliseconds: 5));
          controller.addError(http.ClientException('connection reset'));
          await controller.close();
        });
        return http.StreamedResponse(
          controller.stream,
          200,
          contentLength: 100,
        );
      }),
    );
    await expectLater(
      broken.fetchBackup(_config),
      throwsA(
        isA<BackupSyncException>().having(
          (e) => e.message,
          'message',
          contains('下载备份中断'),
        ),
      ),
    );
  });

  test('[Dart] 连接失败 / 超时都翻成看得懂的话', () async {
    final down = BackupSyncClient(
      client: MockClient((_) async => throw http.ClientException('failed')),
    );
    await expectLater(
      down.fetchBackup(_config),
      throwsA(
        isA<BackupSyncException>().having(
          (e) => e.message,
          'message',
          contains('连不上电脑'),
        ),
      ),
    );

    final slow = BackupSyncClient(
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response('{}', 200);
      }),
      timeout: const Duration(milliseconds: 20),
    );
    await expectLater(
      slow.fetchBackup(_config),
      throwsA(
        isA<BackupSyncException>().having(
          (e) => e.message,
          'message',
          contains('超时'),
        ),
      ),
    );
  });
}
