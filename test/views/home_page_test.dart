// 首页的 smoke：第一条用例不需要 Provider / SQLite，第二条要（全局当前篇）。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dlaoshi_app/core/backup_sync.dart';
import 'package:dlaoshi_app/core/learning.dart' show emptyLearning;
import 'package:dlaoshi_app/data/db/backup_export.dart';
import 'package:dlaoshi_app/data/prefs_store.dart';
import 'package:dlaoshi_app/data/repositories/article_repository.dart';
import 'package:dlaoshi_app/models/vocab.dart';
import 'package:dlaoshi_app/services/article_import_service.dart';
import 'package:dlaoshi_app/services/backup_sync_client.dart';
import 'package:dlaoshi_app/views/home_page.dart';
import 'smoke_harness.dart';

/// 最小可合并备份：一个词 + 没有学习记录键。
String _pcBackup() => encodeBackupJson(
  backupPayload(
    library: const VocabLibrary(
      items: [
        VocabItem(
          id: 'item-zephyr',
          word: 'zephyr',
          lemma: 'zephyr',
          meaning: '微风',
          createdAt: '2026-11-01T00:00:00.000Z',
          updatedAt: '2026-11-01T00:00:00.000Z',
        ),
      ],
    ),
    learning: emptyLearning(),
    exportedAt: '2026-12-21T00:00:00.000Z',
  ),
);

void main() {
  setUpAll(smokeInitFfi);

  testWidgets('HomePage 能渲染标题与九条入口', (tester) async {
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pump();

    expect(find.text('D哥帮你办'), findsOneWidget);
    expect(find.text('今天想练什么？'), findsOneWidget);
    expect(find.text('精读'), findsOneWidget);
    expect(find.text('速读'), findsOneWidget);
    expect(find.text('拷打'), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    // 备份搬到「抽屉 → 设置」了，首页不再出现。
    expect(find.text('备份'), findsNothing);
    // AI 跑批搬到阅读页顶栏的「AI-Batch Work」+ 设置页的连接设置，不占首页卡片。
    expect(find.text('AI 跑批'), findsNothing);
    // 仿写是精读工作流的第 6 步，不占首页卡片；入口在精读卡片右边的按钮。
    expect(find.text('仿写'), findsNothing);
    expect(find.byKey(const ValueKey('home-intensive')), findsOneWidget);
    // 没有注入全局当前篇（纯组件测试）：按「还没选」显示，不炸。
    expect(find.text('还没有选文章'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(9));
    // 主界面右上角留了快捷更新按钮；没有 Provider 时禁用不炸。
    expect(find.byKey(const ValueKey('home-pull-from-pc')), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('home-pull-from-pc')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('精读那行右边跟着全局当前篇换', (tester) async {
    smokeUseTallScreen(tester);
    final db = await smokeOpenDb(tester);
    String? id;
    await tester.runAsync(() async {
      final svc = ArticleImportService(ArticleRepository(db));
      id = (await svc.createFromText(
        raw: 'Global growth slowed.',
        title: 'Growth',
      ))!.id;
    });

    await smokePump(tester, smokeApp(db, const HomePage()));
    expect(find.text('还没有选文章'), findsOneWidget);

    await tester.runAsync(() async {
      await smokeCurrent.bootstrap();
      await smokeCurrent.select(id);
    });
    await tester.pump();

    expect(find.text('Growth'), findsOneWidget);
    expect(find.text('还没有选文章'), findsNothing);

    await smokeFinish(tester);
  });

  testWidgets('右上角「从电脑更新」：拉取中显示进度，完成后提示并合入词库', (tester) async {
    smokeUseTallScreen(tester);
    final db = await smokeOpenDb(tester);
    final prefs = PrefsStore.memory();
    await tester.runAsync(
      () => prefs.write(
        backupSyncConfigKey,
        encodeBackupSyncConfig(
          const BackupSyncConfig(
            baseUrl: 'http://192.168.43.9:5180',
            token: '654321',
          ),
        ),
      ),
    );
    final gate = Completer<void>();
    final mock = MockClient((request) async {
      expect(request.url.toString(), 'http://192.168.43.9:5180/phone/backup');
      expect(request.headers['X-Sync-Token'], '654321');
      await gate.future;
      return http.Response.bytes(utf8.encode(_pcBackup()), 200);
    });

    await smokePump(
      tester,
      smokeApp(
        db,
        const HomePage(),
        prefsStore: prefs,
        backupSyncClient: BackupSyncClient(client: mock),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-pull-from-pc')));
    await tester.pump();
    expect(find.byKey(const ValueKey('backup-sync-progress')), findsOneWidget);
    expect(find.text('某鲸鱼正在连接电脑…'), findsOneWidget);
    expect(find.text('更新中…'), findsOneWidget);

    gate.complete();
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.byKey(const ValueKey('backup-sync-progress')), findsNothing);
    expect(find.text('从电脑更新'), findsOneWidget);
    expect(find.textContaining('已从电脑同步'), findsOneWidget);
    final library = await tester.runAsync(smokeVocabRepo(db).load);
    expect(library, isNotNull);
    expect(library!.items.map((it) => it.word), contains('zephyr'));

    await smokeFinish(tester);
  });

  testWidgets('右上角「从电脑更新」没配过地址：先弹同步设置弹窗', (tester) async {
    smokeUseTallScreen(tester);
    final db = await smokeOpenDb(tester);
    await smokePump(tester, smokeApp(db, const HomePage()));

    await tester.tap(find.byKey(const ValueKey('home-pull-from-pc')));
    await tester.pumpAndSettle();
    expect(find.text('电脑同步设置'), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-sync-url')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-sync-token')), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('电脑同步设置'), findsNothing);
    await smokeFinish(tester);
  });
}
