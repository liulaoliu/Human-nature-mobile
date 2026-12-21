import 'dart:convert';

import 'package:dlaoshi_app/core/backup_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeSyncBaseUrl', () {
    test('[Dart] 只填 IP:端口时自动补 http://', () {
      expect(
        normalizeSyncBaseUrl('192.168.43.123:5180'),
        'http://192.168.43.123:5180',
      );
      expect(
        normalizeSyncBaseUrl('  http://192.168.43.123:5180/  '),
        'http://192.168.43.123:5180',
      );
      expect(
        normalizeSyncBaseUrl('https://pc.local:5180'),
        'https://pc.local:5180',
      );
    });

    test('[Dart] 非法地址返回 null：空 / 非 http scheme / 带路径 / 没主机', () {
      expect(normalizeSyncBaseUrl(''), isNull);
      expect(normalizeSyncBaseUrl('   '), isNull);
      expect(normalizeSyncBaseUrl('ftp://192.168.1.2:5180'), isNull);
      expect(
        normalizeSyncBaseUrl('http://192.168.1.2:5180/phone/backup'),
        isNull,
      );
      expect(normalizeSyncBaseUrl('http://192.168.1.2:5180/?a=1'), isNull);
      expect(normalizeSyncBaseUrl('http://'), isNull);
      expect(normalizeSyncBaseUrl(':5180'), isNull);
    });
  });

  group('makeBackupSyncConfig', () {
    test('[Dart] 地址与配对码都合法才给配置，配对码去空白', () {
      final cfg = makeBackupSyncConfig(
        baseUrl: '192.168.43.5:5180',
        token: ' 123456 ',
      );
      expect(cfg, isNotNull);
      expect(cfg!.baseUrl, 'http://192.168.43.5:5180');
      expect(cfg.token, '123456');
    });

    test('[Dart] 配对码为空 / 地址为空 → null', () {
      expect(
        makeBackupSyncConfig(baseUrl: '192.168.43.5:5180', token: ' '),
        isNull,
      );
      expect(makeBackupSyncConfig(baseUrl: ' ', token: '123456'), isNull);
    });
  });

  group('配置 JSON 往返与容错', () {
    test('[Dart] encode / parse 往返一致', () {
      const cfg = BackupSyncConfig(
        baseUrl: 'http://192.168.43.5:5180',
        token: '123456',
      );
      final raw = encodeBackupSyncConfig(cfg);
      final back = parseBackupSyncConfig(raw);
      expect(back, isNotNull);
      expect(back!.baseUrl, cfg.baseUrl);
      expect(back.token, cfg.token);
      expect(jsonDecode(raw), isA<Map<String, Object?>>());
    });

    test('[Dart] 没存过 / 坏 JSON / 字段缺失或类型不对 → null', () {
      expect(parseBackupSyncConfig(null), isNull);
      expect(parseBackupSyncConfig(''), isNull);
      expect(parseBackupSyncConfig('不是 JSON'), isNull);
      expect(parseBackupSyncConfig('[]'), isNull);
      expect(parseBackupSyncConfig('{"baseUrl":"192.168.1.2:5180"}'), isNull);
      expect(parseBackupSyncConfig('{"baseUrl":123,"token":"123456"}'), isNull);
      expect(
        parseBackupSyncConfig('{"baseUrl":"192.168.1.2:5180","token":"  "}'),
        isNull,
      );
    });

    test('[Dart] 存了旧格式 / 多余字段时仍按有效字段清洗', () {
      final cfg = parseBackupSyncConfig(
        '{"baseUrl":" 192.168.1.2:5180/ ","token":" 123456 ","extra":true}',
      );
      expect(cfg, isNotNull);
      expect(cfg!.baseUrl, 'http://192.168.1.2:5180');
      expect(cfg.token, '123456');
    });
  });

  test('[Dart] backupSyncUri 指向 /phone/backup', () {
    expect(
      backupSyncUri(
        const BackupSyncConfig(
          baseUrl: 'http://192.168.43.5:5180',
          token: '123456',
        ),
      ).toString(),
      'http://192.168.43.5:5180/phone/backup',
    );
  });

  test('[Dart] 偏好键常量固定', () {
    expect(backupSyncConfigKey, 'backup:sync');
    expect(backupSyncPath, '/phone/backup');
  });

  group('BackupSyncProgress', () {
    test('[Dart] 下载中知道总长：给 0..1 比例与百分比文案', () {
      const start = BackupSyncProgress.downloading(totalBytes: 2048);
      expect(start.fraction, 0);
      expect(start.label, contains('0 B / 2.0 KB（0%）'));

      const half = BackupSyncProgress.downloading(
        receivedBytes: 1024,
        totalBytes: 2048,
      );
      expect(half.fraction, 0.5);
      expect(half.label, contains('某鲸鱼正在从电脑下载备份：1.0 KB / 2.0 KB（50%）'));

      const done = BackupSyncProgress.downloading(
        receivedBytes: 2048,
        totalBytes: 2048,
      );
      expect(done.fraction, 1);
      expect(done.label, contains('100%'));
    });

    test('[Dart] 不知道总长或总长对不上：不给错误百分比，只报已收到多少', () {
      const connecting = BackupSyncProgress.downloading();
      expect(connecting.fraction, isNull);
      expect(connecting.label, '某鲸鱼正在连接电脑…');

      const unknown = BackupSyncProgress.downloading(receivedBytes: 1536);
      expect(unknown.fraction, isNull);
      expect(unknown.label, contains('已收到 1.5 KB'));
      expect(unknown.label, isNot(contains('%')));

      // gzip 自动解压后字节数可能超过压缩前声明的 Content-Length。
      const over = BackupSyncProgress.downloading(
        receivedBytes: 3000,
        totalBytes: 1000,
      );
      expect(over.fraction, isNull);
      expect(over.label, contains('已收到 2.9 KB'));
      expect(over.label, isNot(contains('%')));
    });

    test('[Dart] 合并阶段是不确定进度，文案说明在合并', () {
      const merging = BackupSyncProgress.merging();
      expect(merging.stage, BackupSyncStage.merging);
      expect(merging.fraction, isNull);
      expect(merging.label, '某鲸鱼正在合并到本机…（大库可能要几秒）');
    });
  });
}
