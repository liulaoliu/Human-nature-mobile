import 'dart:convert';

import 'package:dlaoshi_app/core/activity/activity.dart';
import 'package:dlaoshi_app/core/backup_sync.dart';
import 'package:dlaoshi_app/core/learning.dart';
import 'package:dlaoshi_app/data/db/backup_export.dart';
import 'package:dlaoshi_app/data/db/migrations.dart';
import 'package:dlaoshi_app/data/prefs_store.dart';
import 'package:dlaoshi_app/data/repositories/article_repository.dart';
import 'package:dlaoshi_app/data/repositories/learning_repository.dart';
import 'package:dlaoshi_app/data/repositories/vocab_repository.dart';
import 'package:dlaoshi_app/models/vocab.dart';
import 'package:dlaoshi_app/services/article_import_service.dart';
import 'package:dlaoshi_app/services/backup_service.dart';
import 'package:dlaoshi_app/services/backup_sync_client.dart';
import 'package:dlaoshi_app/viewmodels/backup_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<
  ({
    Database db,
    ArticleRepository articles,
    LearningRepository learning,
    BackupService service,
    BackupViewModel vm,
  })
>
_openMem() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  await ensureSchema(db);
  final articles = ArticleRepository(db);
  final vocab = VocabRepository(db);
  final learning = LearningRepository(db);
  final service = BackupService(
    articles: articles,
    vocab: vocab,
    learning: learning,
    prefsStore: PrefsStore.memory(),
  );
  return (
    db: db,
    articles: articles,
    learning: learning,
    service: service,
    vm: BackupViewModel(service),
  );
}

void main() {
  late Database db;
  late ArticleRepository articles;
  late LearningRepository learningRepo;
  late BackupViewModel vm;
  late ArticleImportService imports;

  setUp(() async {
    final opened = await _openMem();
    db = opened.db;
    articles = opened.articles;
    learningRepo = opened.learning;
    vm = opened.vm;
    imports = ArticleImportService(articles);
  });

  tearDown(() async {
    await db.close();
  });

  Future<String> sampleBackup() async {
    await imports.createFromText(
      raw: 'We keep up with the news every morning.',
    );
    await learningRepo.writeAll(
      LearningData(
        activity: addActivity(
          const <DayActivity>[],
          '2026-11-01',
          ActivityCat.read,
        ),
      ),
    );
    final result = await vm.export();
    return result!.json;
  }

  test('导出成功后给概况，失败留给 error', () async {
    final result = await vm.export();
    expect(result, isNotNull);
    expect(vm.error, isNull);
    expect(vm.notice, startsWith('导出好了：文章 0 篇'));
    expect(vm.lastExport, same(result));
  });

  test('覆盖导入：notice 用「导入完成」，坏数据写进 summary', () async {
    final text = await sampleBackup();
    final result = await vm.replace(text);
    expect(result, isNotNull);
    expect(vm.notice, startsWith('导入完成：文章 1 篇'));
    expect(vm.error, isNull);
  });

  test('合并导入：notice 用「合并完成」，第二次说已经合并过', () async {
    final text = await sampleBackup();
    await vm.merge(text);
    expect(vm.notice, startsWith('合并完成'));

    await vm.merge(text);
    expect(vm.notice, contains('已经合并过'));
  });

  test('不是 JSON：error 说人话，不抛', () async {
    final result = await vm.merge('这不是备份');
    expect(result, isNull);
    expect(vm.error, '这不是 JSON 备份文件');
    expect(vm.busy, isFalse);
  });

  test('peek 只看不落库', () async {
    final text = await sampleBackup();
    // 先清掉文章，好确认 peek 没把它写回来。
    for (final row in await articles.list()) {
      await articles.remove(row.id);
    }
    expect(await articles.count(), 0);

    final parsed = vm.peek(text);
    expect(parsed, isNotNull);
    expect(parsed!.articles, hasLength(1));
    expect(await articles.count(), 0);

    expect(vm.peek('坏文件'), isNull);
  });

  test('parsed 里能看到学习记录被读出来（activity 一天）', () async {
    final text = await sampleBackup();
    final parsed = vm.peek(text)!;
    expect(parsed.learning.activity, hasLength(1));
    expect(jsonDecode(text), isA<Map<String, Object?>>());
  });

  test('clearNotice 清空提示', () async {
    await vm.export();
    expect(vm.notice, isNotEmpty);
    vm.clearNotice();
    expect(vm.notice, isEmpty);
  });

  group('从电脑拉取（只拉不推）', () {
    BackupViewModel syncVm(PrefsStore prefs, http.Client client) {
      final service = BackupService(
        articles: articles,
        vocab: VocabRepository(db),
        learning: learningRepo,
        prefsStore: PrefsStore.memory(),
      );
      return BackupViewModel(
        service,
        syncClient: BackupSyncClient(client: client),
        prefsStore: prefs,
      );
    }

    String pcBackup() => encodeBackupJson(
      backupPayload(
        library: const VocabLibrary(
          items: <VocabItem>[
            VocabItem(
              id: 'pc-zephyr',
              word: 'zephyr',
              lemma: 'zephyr',
              meaning: '微风',
              createdAt: '2026-12-01T00:00:00.000Z',
              updatedAt: '2026-12-01T00:00:00.000Z',
            ),
          ],
        ),
        learning: emptyLearning(),
        exportedAt: '2026-12-21T00:00:00.000Z',
      ),
    );

    test('连接设置校验并落盘；新实例读得回来', () async {
      final prefs = PrefsStore.memory();
      final sync = syncVm(
        prefs,
        MockClient((_) async => http.Response('{}', 200)),
      );
      expect(sync.syncConfig, isNull);
      expect(
        await sync.saveSyncConfig(baseUrl: 'http://', token: '123456'),
        isFalse,
      );
      expect(sync.syncConfig, isNull);

      expect(
        await sync.saveSyncConfig(
          baseUrl: ' 192.168.43.5:5180 ',
          token: ' 123456 ',
        ),
        isTrue,
      );
      expect(sync.syncConfig!.baseUrl, 'http://192.168.43.5:5180');
      expect(sync.syncConfig!.token, '123456');
      expect(prefs.read(backupSyncConfigKey), contains('192.168.43.5'));

      final again = syncVm(
        prefs,
        MockClient((_) async => http.Response('{}', 200)),
      );
      expect(again.syncConfig, isNotNull);
      expect(again.syncConfig!.baseUrl, 'http://192.168.43.5:5180');
      expect(again.syncConfig!.token, '123456');
    });

    test('没配置时给提示；配置后拉取并合并，第二次同内容跳过', () async {
      final sync = syncVm(
        PrefsStore.memory(),
        MockClient((request) async {
          expect(request.headers['X-Sync-Token'], '123456');
          return http.Response.bytes(utf8.encode(pcBackup()), 200);
        }),
      );
      expect(await sync.pullFromPc(), isNull);
      expect(sync.error, '先填电脑地址和配对码');
      expect(sync.syncProgress, isNull);

      await sync.saveSyncConfig(baseUrl: '192.168.43.5:5180', token: '123456');
      final stages = <BackupSyncStage>[];
      final labels = <String>[];
      sync.addListener(() {
        final progress = sync.syncProgress;
        if (progress == null) return;
        if (stages.isEmpty || stages.last != progress.stage) {
          stages.add(progress.stage);
        }
        if (progress.stage == BackupSyncStage.downloading &&
            progress.receivedBytes > 0) {
          labels.add(progress.label);
        }
      });
      final result = await sync.pullFromPc();
      expect(result, isNotNull);
      expect(result!.skipped, isFalse);
      expect(sync.notice, startsWith('已从电脑同步：'));
      expect(sync.error, isNull);
      expect(sync.lastImport, same(result));
      // 进度先下载、再合并，结束后清空并复位 busy。
      expect(stages, <BackupSyncStage>[
        BackupSyncStage.downloading,
        BackupSyncStage.merging,
      ]);
      expect(labels, isNotEmpty);
      expect(labels.last, contains('%'));
      expect(sync.syncProgress, isNull);
      expect(sync.busy, isFalse);
      final library = await VocabRepository(db).load();
      expect(library!.items.map((it) => it.word), contains('zephyr'));

      final again = await sync.pullFromPc();
      expect(again, isNotNull);
      expect(again!.skipped, isTrue);
      expect(sync.notice, contains('没有新变化'));
      expect(sync.syncProgress, isNull);
    });

    test('配对码错 / 回来不是 JSON：写 error 不覆盖本机，busy 复位', () async {
      final wrong = syncVm(
        PrefsStore.memory(),
        MockClient((_) async => http.Response('{"ok":false}', 401)),
      );
      await wrong.saveSyncConfig(baseUrl: '192.168.43.5:5180', token: '000000');
      expect(await wrong.pullFromPc(), isNull);
      expect(wrong.error, contains('配对码不对'));
      expect(wrong.busy, isFalse);
      expect(wrong.syncProgress, isNull);

      final bad = syncVm(
        PrefsStore.memory(),
        MockClient((_) async => http.Response.bytes(utf8.encode('{坏'), 200)),
      );
      await bad.saveSyncConfig(baseUrl: '192.168.43.5:5180', token: '123456');
      expect(await bad.pullFromPc(), isNull);
      expect(bad.error, '电脑返回的不是 JSON 备份文件');
      expect(bad.busy, isFalse);
    });
  });
}
