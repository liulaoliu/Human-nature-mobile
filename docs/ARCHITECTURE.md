# 架构

「D哥帮你办」安卓版。**这是 https://github.com/liulaoliu/Human-nature 的安卓版重构**
（上游 Web 版 React + TS，本地源码在 `I:\Examples\Stutterer`），
不是它的壳、也不是它的分支：两份代码互不引用，语义以 Web 版为准。

## 一、分层

```
lib/models/              纯数据（手写不可变类 + copyWith，**不用 codegen**）：VocabItem / VocabLibrary / Article / Learning …
      ↑
lib/core/                纯领域逻辑：拆句、判分、日期键、归一化、复习调度 …
      ↑                  （不许 import Flutter / sqflite / SharedPreferences）
lib/data/repositories/   实现 core 声明的端口：sqflite、SharedPreferences、文件
lib/services/            跨仓库编排：导入导出、备份、AI 跑批、一键处理
      ↑
lib/viewmodels/          ChangeNotifier：把仓库/服务的结果变成视图状态
      ↑
lib/views/ + lib/widgets/  Flutter 界面（不许直接开数据库）
```

依赖只能**单向往里收**：`views → viewmodels → services → repositories → core → models`。
`dart run tool/check_layers.dart` 会拦违规（R1–R4）。

### 为什么 core 要这么干净

core 是这套 App 里唯一能脱离手机跑的部分（`flutter test` 里秒级跑完，不用模拟器），
也是从 Web 版**逐函数搬过来**的部分。core 一旦能 import Flutter，就等于把
「搬对了没有」这件事变成只能靠手点验证 —— 所以端口模式是硬要求：

```dart
// lib/core/ports.dart —— 只声明，不实现
abstract class VocabRepository {
  Future<VocabLibrary> load();
  Future<void> save(VocabLibrary library, {String? baseUpdatedAt});
}
```

实现放 `lib/data/repositories/`，由 `main.dart` 注入到 ViewModel。

## 二、服务端整个消失

Web 版有 `server/`（Node + `node:sqlite` + HTTP `/api/store/*`，24 文件 4.5k 行）。
手机上不需要它：

| Web 版 | 安卓版 |
|---|---|
| `src/adapters/sqliteRepo.ts` 走 HTTP 打 `/api/store/*` | `lib/data/repositories/*.dart` 直接读写 sqflite |
| `src/adapters/*Repo.ts` 的 IndexedDB 兜底 | 不需要（sqflite 就是本机库） |
| `server/sqliteStore.ts` 的 13 版迁移 | `lib/data/db/schema.dart`，**迁移史照搬** |
| `server/appServer.ts`（`npm run serve`） | 不存在 |

**迁移史必须照搬**：Web 版 `PRAGMA user_version` 从 1 走到 13，每一步都带着数据回填
（v1 老库要补 `articles.title/sentence_count/word_count/created_at`、v7 要同时建
V8/V9/V11/V13 并写派生基线）。老用户的备份要能直接导入，所以这 13 步一步都不能跳。

## 三、视图层是重新设计，不是翻译

Web 版 `src/reader` 有 291 个文件 42.9k 行 React，里面大量依赖 Web 语义：
URL query 驱动面板（`?p=write&wv=history`）、sticky 吸顶/吸底、hover 卡片、
`<details>` 折叠、浏览器返回键。

手机上这些语义**要么换载体，要么砍掉**：

| Web 语义 | 安卓对应 |
|---|---|
| URL query 驱动的面板状态 | Navigator 路由 + 参数（要能深链接，也要能返回） |
| `position: sticky` 吸顶/吸底 | `SliverAppBar` / 固定底部按钮区 |
| hover 卡片（`WritingHoverCard`） | 长按弹出 / 列表项直接显示摘要 |
| `<details>` 折叠 | `ExpansionTile` |
| 浏览器返回键 | 系统返回键（`PopScope`） |
| `localStorage` 草稿 | SharedPreferences（小）或 sqflite（大） |

**不要照抄 React 组件树**。先想「手机上这件事应该怎么做」，再写 Flutter。

### 精读页按书（PDF）过滤：一页只看一本

文章多了（比如整期 Economist 备份上千篇 / 导入 10 本 PDF）不能在精读页把所有书的文章都摊出来
（用户 2026-12-21 要求）：

- `lib/core/article_order.dart` 逐函数移植 Web `src/core/articleOrder.ts`：
  `bookGroupOf` 按 `book` 归组（空 / 无书归「单篇」），`groupSavedArticles` 组按书名排、
  「单篇」固定最后，组内按 `createdAt ?? updatedAt` 从旧到新 → 标题 → id（目录顺序不随
  `updatedAt` 漂）；`articlesInBook` 取某一本的文章并按目录顺序排好。
- 列表行模型 `ArticleRow` 在 `lib/models/article_row.dart`（`article_repository.dart` 继续
  转出兼容旧引用），core 才能在不反向依赖 data 的前提下做分组。
- 精读页（`lib/views/articles_page.dart`）只显示**当前选中书**的文章列表（顶栏下方一条
  `_BookBar` 显示书名 + 篇数，点它也能换书）。右上角下箭头打开 `lib/views/book_picker.dart`
  的「选择书籍」面板，那里列出所有书（PDF）与「单篇」并标出当前选的；点一本返回组名。
- 选中的书记在 `CurrentArticleViewModel.selectedBook`（纯规则在 `lib/core/selected_book.dart`，
  本机偏好键 `reader:selectedBook`，不进备份）：上次选的还在就用它，不在就跟着当前文章所在的书，
  只有一本书就选它；多本书又没选过 → null，列表区只提示去右上角选书（**不退回显示全部**）。
  当前文章换了（选文章 / 粘贴新建的「单篇」/ 别的页面选篇）时选中的书跟着切过去。
- 列表页搜索只搜当前书里的文章；搜索时不再需要「展开书分组」这套。
  `article_picker.dart` 的 `pickArticle` 保持不变（精读工作流 / 词库筛选还在用），
  它是跨书挑单篇的入口。

### 大块文字要「景深」时，用逐行仿射，别用透视 `Transform`

许可爬行页（`lib/views/license_crawl_page.dart`）要把字幕画成从近处一路缩向消失点的
星战式爬行。2026-11-21 在这里连栽两次：

- 用 `Transform(matrix)` 给整棵滚动子树套 3D 透视（`setEntry(3, 2, k)` + `rotateX`），
  这台设备上的 Impeller 会甩出一大块黄白梯形亮斑（用户叫「黄色/白色的异形」）；
- 补 `filterQuality` 只是让 Impeller 把子树**先光栅化成一张位图再采样**——闪块没了，
  但那张图被画小、往中间缩，于是「没有占满屏幕」（纯红 Container 实测只盖住
  y=168..730dp，应 0..781dp）。

现在的做法：`CrawlPainter` 逐行画，每行只有 `canvas.translate` + `canvas.scale` +
`TextPainter.paint`——**没有透视矩阵、没有 layer**，几何在 `CrawlPlaneGeometry` 里
用公式算（`w = √(cosθ/farScale)`、平面高 `P = h·w/cosθ`、`k = (w-1)/(P·sinθ)`），
位置用 `ValueNotifier<double>` + `CustomPainter(repaint:)` 驱动，不每帧 `setState`。

**判据**：凡是「一整块子树套非仿射变换」的渲染，先按「红块替换法」量它到底盖住了
哪一块，量完再谈修。细节与取证方法见 `docs/TESTING.md` 第十八节。

## 四、数据与存储

### 模型为什么是手写的，不用 freezed / json_serializable

`lib/models/` 里 30 个 class/enum 全是手写的不可变类 + `copyWith`，
JSON 映射不在模型里，在 `lib/core/*_json.dart`
（`article_json` / `vocab/vocab_json` / `writing_json` / `writing_record_json`）。
`pubspec.yaml` 也因此**不声明** `freezed_annotation` / `json_annotation` /
`build_runner` / `freezed` / `json_serializable`，仓库里没有 `build.yaml`，
也没有任何一个 `*.freezed.dart` / `*.g.dart`。

这不是漏做，是 33.9 里明确定下来的（对齐 `AGENTS.md` 的「语言与类型」）：

- **`identical(...)` 快路径是刻意的**。全库 18 处用「内容没变 → 还是同一个对象」来跳过
  写盘或重建投影，例如 `lib/viewmodels/study_view_model.dart:397` 的
  `if (identical(before, after)) return;`、`lib/core/vocab/sentence_texts.dart:150`、
  `lib/services/dict_tools_service.dart:367`。freezed 会生成值相等 `==`、且 `copyWith`
  恒造新对象 —— 真换成它，这些快路径得逐个重审语义，是净风险不是净收益。
- **手写映射有往返测试兜底**：`test/core/vocab/vocab_json_test.dart`（348 行）逐键断言
  「写出去和读回来是同一份」，另有 `article_json_test` / `writing_json_test` /
  `writing_record_json_test`。改字段漏写会红。
- **迁移史要照搬**：`lib/core/vocab/vocab_json.dart` 的 `migrateLibrary` 这类
  「读到老形状就转成新形状」的逻辑放在 core 才好单测；塞进 codegen 生成物里反而更难对齐 Web 版。

### 存什么、存哪

- 主存：sqflite（`lib/data/db/`），表结构与 Web 版 SQLite 对齐。
- 小状态（当前文章、主题、字号、上次停留位置）：SharedPreferences。
- 草稿（仿写作答、造句草稿、产出草稿）：sqflite（量可能大，别塞 SharedPreferences）。
- 离线词典与例句（只打包两份，M-W 没进包）：
  - `assets/ecdict/`（主表 7.8MB + 变体表 1.1MB + 近似词表 0.3MB）：
    `lib/data/dictionary_loader.dart` 在**后台 isolate** 解析（`compute`），常驻内存；
    启动后立即预热，阅读页的词典兜底与「一键处理」共用同一个 Future。
  - `assets/tatoeba/tatoeba-en.tsv`（6.5MB，`word ⇥ en ⇥ zh`）：
    「补离线例句」时按需读取，后台 isolate 只抽生词本里需要的词，**不把整表常驻内存**。
  - `mwld.tsv`（4.3MB）没打包：`enrichWithDict` 的 M-W 可选释义源因此未接，词典只有 ECDICT 一份。

### 词库的事实来源是行级表，不是那份 16MB JSON（v15）

**以前（v14 及以前）**：整个词库序列化成一份 JSON、gzip 成 2.14MB BLOB，存在
`vocab.payload` 一列里，那是**唯一事实来源**。评一张卡只改 ≈100 字节 `reviewState`，
却要重写整份 16.4MB（`encodeVocabLibrary` 500ms）+ gzip（95ms）+ 重建投影（`_fingerprint`
439ms）—— 真机一次评分 1.2 秒，全在主 isolate 同步跑完才轮到 vsync，表现是
「点了下一个没反应，半秒后才换卡」。772 张到期卡 ≈15 分钟主线程 CPU。

**现在（v15 起）**：

| 表 | 存什么 | 说明 |
|---|---|---|
| `vocab` | `payload`（gzip BLOB）+ `item_count` + `updated_at` | `payload` 降级为**导出缓存**；`updated_at`/`item_count` 仍是乐观锁令牌 |
| `vocab_items` | `id` / `ordinal` / `doc` | 每个词条一行，`doc` 存**词条原样 JSON 文本**（不摊列 —— 摊列会丢 `fieldSources`、`reviewState.relearn`、`confusablesSource`） |
| `vocab_extras` | `key` / `ordinal` / `doc` | 库级零碎：`articleEntries` / `tombstones` / `sentenceTexts` / `schemaVersion`；另有标记行 `@rows`、同步戳 `@synced` |

一次评分 = `UPDATE vocab_items SET doc = ?` 一行（实测 **0.6ms**）+ 一条
`UPDATE vocab SET item_count = ?, updated_at = ?`（只有计数字段，不动 payload）。

**payload 与快照谁来追**：`VocabRepository.flushPayload()`。挂在
`StudyViewModel.flushWrites()` 里，而 `flushWrites()` 由
`lib/views/study_page.dart` 的 `didChangeAppLifecycleState`（切后台）、「结束本轮」、
退出页三处调用。它幂等（先比 `vocab_extras` 的 `@synced` 戳与 `vocab.updated_at`），
写 payload + 一张快照 + 更新戳。

**冷启动怎么判断信谁**：`readVocabRows()` 先看标记行 `@rows` 在不在（不在 = 表不可信，
退回读 `payload`，兼容 v14 老库）；再看 `@synced` 戳与 `vocab.updated_at` 是否相等
（相等 = payload 就是当前版本，可以照旧读；不等 = 有未 flush 的评分，以行表为准）。
不看戳的后果是「用户在后台刷十次卡再冷启动，词库静默退回十个版本前」。

**为什么这条路零字段丢失**：迁移只做加法 —— `backfillVocabRows()` 从 payload 拆行，
`payload` 一字节不改；`doc` 存整条词条 JSON 而不是摊到列上，所以模型里有什么字段
表里就有什么。测试 `test/core/vocab/vocab_rows_test.dart` 断言
「拆开再拼回去，`jsonEncode` 前后逐字节相同」。

**`words` / `word_*` 派生表呢**：跟事实来源无关，只服务查询（词典反查、按文章统计），
由 `rebuildVocabProjection` / `writeVocabItemProjection` 从行表重算，可以随时清空重建。

**读 `vocab_extras` 必须分块**：`sentenceTexts` 是一整段（真机 13MB）存在**一行**里，
超过 Android CursorWindow 的单行 2MB 上限，一次 `SELECT doc` 会抛
`Row too big to fit into CursorWindow`。桌面 `sqflite_common_ffi` 没有这个限制，
所以只能靠真机发现 —— 规矩是「先 `SELECT key`，再逐键 `readBigPayload(...)`」，
详见 `docs/TESTING.md` 第十七节。

## 五、门禁

```bash
flutter analyze                       # 0 error / 0 warning
dart run tool/check_god_class.dart    # 类体 800 行 / 方法 40 / 字段 30 / 注入仓库 4
dart run tool/check_layers.dart       # R1–R4 依赖方向
dart run tool/check_core_tests.dart   # core 每个文件都要有同名测试
flutter test                          # 全量
```

上帝类门禁的基线（`_baseline`）目前是**空 Map**：新仓库从零开始，不许一上来就欠债。
真要登记基线，必须写明理由，且拆分后同步下调。

## 六、跟读：语音现合成，不存音频

**手机上不存「参考音」音频文件。** 跟读的参考音一律由 TTS 当场合成：

| 环节 | 做法 |
|---|---|
| 参考音播放 | `flutter_tts` 合成整句（`setSpeechRate` 控速、`setLanguage` 控口音） |
| 逐词高亮 | 安卓 26+ 用系统 TTS 的 `onRangeStart`（`flutter_tts` 的 `setProgressHandler`）拿**字符区间**，不猜毫秒；老系统只回一条整句区间 → `spokenWordIndex` 返回 null，不亮词。**不按词切段合成**：逐词 `speak` 会把连读和语调切碎，跟读听感反而更差 |
| 用户录音 | `record` 插件录到临时文件，算完波形/相似度后**立刻删**（只保留统计结果，不保留音频） |
| 波形显示 | 录音期间用 `record` 的 `onAmplitudeChanged` 实时画，不落盘 |

为什么这样：Web 版靠服务端 Edge TTS（`/api/tts`）返回 mp3，还要 `/api/tts/words` 拿逐词时间戳，
并有 `ttsCache.ts` 做预热 —— 那套在手机上等于「自带一个服务器」，不划算。
现合成拿不到服务端那种逐词**时间戳**，只有字符区间：`core/tts_timing.dart` 的
`alignTimings`（毫秒口径）留给将来带时间戳的音频（Web 版那条路），真机逐词高亮走
同文件的 `spokenWordIndex`。代价是精度取决于引擎：引擎不支持 `onRangeStart` 就不亮词，
但换来零网络、零缓存、零音频文件。

`flutter_tts` 的已知坑（写实现前先看）：中文/英文混排要用 `setLanguage('en-US')` 显式指定；
`setProgressHandler` 在安卓 < 26 只有一条「整句」区间（不是逐词），别拿它当第一个词；
部分机型首次调用有 200–500ms 延迟，别把第一句的计时算进跟读成绩。

## 七、跨设备数据迁移（PC → 手机）

Web 版「导出备份」产出的 `economist-backup-<day>.json` 就是迁移载体：

```
PC（Web 版）点「导出备份」→ economist-backup-2026-11-08.json
        ↓  U 盘 / 微信文件传输助手 / 数据线 / 局域网共享（任意一种，不经我的服务器）
手机 App「设置 → 从电脑导入」→ 选这个 JSON → 解析 → 合并或覆盖
```

**JSON 结构照 Web 版 `exportFiles.ts:66 exportAll()` 原样支持**（那是契约，不能改）：

| 键 | 内容 |
|---|---|
| `version` / `exportedAt` | 备份格式版本与时间 |
| `library` | 词库（`{schemaVersion, items}`，走 `migrateLibrary` 洗） |
| `articles` | 已保存的文章（含 `sentences` / `paragraphs` / `golden`） |
| `stats` / `studyStats` | 选词会话 / 背词日统计（老键名，`parseBackupPayload` 会映射到 `sessions` / `studyDays`） |
| `activity` | 活动热力图数据 |
| `writingHistory` / `backTranslations` / `retells` | 仿写记录 / 回译 / 复述 |
| `practice` / `mistakes` / `studiedDays` / `skimmed` / `kindStats` | 练习 / 错题 / 背过的词 / 略读 / 题型统计 |
| `answerEvents` / `goldenDrills` | 答题事件 / 金句锤炼 |
| `writingErrorProgress` / `productionProgress` / `readDone` | 错因复习 / 工棚进度 / 读完记录 |
| `readGoal` / `goalMemo` | 阅读目标 / 目标备忘 |
| `productionDraft` | 奶牛工棚草稿（外部输入，导入时再 normalize） |

导入分两种（照 `backupIO.ts` 的语义，别自己发明）：

- **覆盖导入**：词库整库替换、统计整段替换、文章按 id 写入。
  **词库必须先落盘成功**才写统计 —— 否则 409/磁盘满时会出现「统计换了、词库没换」的半截状态。
- **合并导入**：保留现有数据，词库按 lemma 去重、统计按天累加、错题按 id 累加。
  要记「这份文件已导入」的指纹（`backupFingerprint` + 20 条账本），
  且**指纹必须在词库真正落盘之后才写** —— 否则重试同一份文件会被去重直接跳过。

**外部输入必须过守卫**：`parseBackupPayload` 逐段检查、坏条目丢弃并计数，
返回的 `dropped > 0` 必须在界面上提示（`lib/core/backup_parse.dart` 是它的 Dart 版）。
不许 `jsonDecode` 之后直接当强类型用 —— 一条缺 `lemma` 的词条就能把整库弄坏。

### 大备份导入：按批落库 + 解析复用

整份 Economist 备份（约 84MB，1,182 篇 / 15,082 词）逐篇 `save`、逐词写投影时，
真机上每行一次平台通道往返会拖到几十秒。现在的口径：

- **解析只做一遍**：`BackupService.prepare(text)` 一次 `jsonDecode` + `parseBackupPayload` +
  「有没有学习记录键」并返回 `PreparedBackup`；`BackupViewModel.peek` 缓存它，紧接同一份
  字符串的 `replace` / `merge` 直接传 `prepared`，不再解析第二遍。
- **词库覆盖不读旧库**：`VocabRepository.replaceAll` 只拿 `meta().at` 当乐观锁令牌再
  `save(baseUpdatedAt:)`（冲突重试），语义同 `mergeAndSave((_) => library)`，但省掉覆盖前先
  加载解析旧万词库。
- **落库批量化**：`ArticleRepository.saveAll`（事务外序列化 / gzip、400 id 一块查 `created_at`、
  事务内 50 篇一个 batch）/ `loadByIds`；`LearningRepository.writeAll` 的 16 段在「先清后插」后
  合进一个 batch；投影层 `queueArticleProjection` / `rebuildVocabProjectionFromRows` /
  `writeVocabItemProjectionsFromRows` 同理。
- **逐条语义不丢**：`saveAll` 保留每篇 `createdAt` 回退（`article.createdAt → 库里原值 → updatedAt`），
  同 id 重复出现按列表顺序处理；`replaceAll` 保持乐观锁重试；`writeVocabItemProjectionsFromRows`
  在同下标换词条 id 时连旧 `words` 派生行一起删，不留孤儿。

文章还可以单独走**文章包**（`format: 'xueba-article-package'`，一篇一个文件），
手机上「导入文章包」只做合并，不做覆盖（覆盖会把词库清成只剩这一篇）。

### 局域网单向同步：手机从电脑拉取（2026-12-21）

不想每次手动导出 / 传文件时，手机可以直连同热点 / 同一 Wi-Fi 下的电脑，把电脑的最新存档**拉过来合并**：
只拉不推（电脑不被手机改），也不删手机本机已有记录（沿用合并语义）。

```
PC（常驻服务）                              手机 App
server/lanSync.ts                          首页右上角「从电脑更新」/ 设置 → 备份 →「从电脑同步」
  独立端口 5180（不动 5173）                填电脑地址 + 配对码（存本机偏好 `backup:sync`）
  GET /phone/backup + X-Sync-Token  ──────▶ BackupSyncClient.fetchBackup（流式回调进度）
  现拼标准备份 JSON（phoneBackup.ts）        → BackupService.merge（守卫 + 幂等合并 + 账本）
```

- **服务端**：`server/phoneBackup.ts` 把 `store.loadVocab() / listArticles() / loadLearning()`
  拼成和 Web `exportFiles.ts` 同键名的备份 JSON（历史键 `studyStats` / `stats`）；
  `server/lanSync.ts` 单独监听 `0.0.0.0:5180`，只暴露 `GET /phone/backup`（配对码头
  `X-Sync-Token`，错误 401；只读、无 CORS、支持 gzip）。配对码自动生成落盘在数据库同目录
  `data/lan-sync-token.txt`（不进仓库 / 不进备份），`npm run lan:info`（`server/lanInfo.ts`）
  打印局域网地址与配对码；`XUEBA_LAN_SYNC=0` 可关闭，`XUEBA_LAN_PORT` / `XUEBA_LAN_TOKEN` 可覆盖。
  同步端口起不来只打日志，不影响主服务。浏览器 localStorage 的 `readGoal` / `goalMemo` /
  `productionDraft` 不在 SQLite，同步备份不带（缺省键合法）。
- **手机端**：`core/backup_sync.dart` 纯函数清洗地址（没写 scheme 补 `http://`、拒路径 / 查询）
  与配对码、编解码偏好，并定义进度快照 `BackupSyncProgress`（下载 / 合并阶段、已收字节、
  总长未知时只显示字节数不给假百分比）；`services/backup_sync_client.dart` 只负责 HTTP
  与错误人话化（401 配对码 / 404 地址 / 超时 / 断流 / 非 JSON），流式收包并回报进度，
  拿到文本后调用现有 `BackupService.merge`，不另写解析或落库。
  `BackupViewModel.pullFromPc()` 复用 `busy` / `error` / `notice` / `lastImport`，另暴露
  `syncProgress`（下载 → 合并 → 结束清空）。入口两处共用同一套弹窗与进度条：
  - 首页 AppBar 右上角「从电脑更新」：没配过先弹设置框，配好直接拉取；拉取中按钮转圈并
    在正文顶部显示进度，结束后 SnackBar 报结果；
  - 备份页「从电脑同步」卡片：设置电脑地址弹窗（`views/backup_sync_dialog.dart`，校验失败
    留在弹窗提示）+ 拉取按钮；拉取中在顶部显示进度条（`widgets/backup_sync_progress_view.dart`）。
  `AndroidManifest.xml` 必须保留 `android:usesCleartextTraffic="true"`：局域网同步走明文 HTTP，
  Android 9+ 默认拦掉（AI 客户端等其它网络调用在 main manifest 也依赖 INTERNET 权限）。
  Android 17（API 37）起还涉及 `ACCESS_LOCAL_NETWORK`（已声明；升级 targetSdk 37 时需补运行时申请）。
- 同一份电脑备份重复拉取：`merge` 的文本指纹账本认得出（同文件第二次跳过）；电脑内容变化后是
  幂等合并（词库按 lemma、学习记录按天 / id 去重），手机独有的记录保留。


## 八、整卷考试（P7）

规则与 UI 分三层，别把出题逻辑写进页面：

| 层 | 文件 | 职责 |
|---|---|---|
| core | `core/quiz.dart` / `core/quiz_pool.dart` / `core/article_quiz.dart` | 19 种题型、候选池、组卷、判分（纯函数，有测试） |
| viewmodels | `viewmodels/quiz_prep.dart` | 读词库 / 文章 / 学习记录，组卷，判分落盘，交卷写 `practice + kindStats + activity` |
| viewmodels | `viewmodels/quiz_view_model.dart` | 设置状态（模式 / 范围 / 题型 / 题量 / 选篇）、翻题、交卷守卫 |
| views | `views/quiz_page.dart` | 设置 → 作答 → 报告；选项题 / 输入题 / 听音按钮 / 多行题干 |

**词级卷与文章卷分开开考**（不是混合卷）：

- 词级卷：`QuizScope` × 13 种词级题型 × 题量；「本篇」认 `source.articleId` + 正文 lemma。
- 文章卷：固定按一篇出题，6 种文章级题型；必须显式传 `kinds`，不能依赖
  `buildArticleQuestions` 的默认值（它含 `grammar` 不含 `phraseBlank`，正好与 Web 默认相反）。
- 文章卷没有选篇时**不退回全库**，直接给「出不了卷」的提示。

**交卷口径**：

- 一轮只记一次 `PracticeRecord`；重练错题不重置 `recorded`，`restart` 才重新记。
- 文章题不写 SRS、不进错题本；活动分类走 `core/answer_events.dart` 的 `quizActivityCat`
  （文章题「读」、听音「听」、其余「词」）。
- `kindStats` 只在有 `articleId` 时累计；`activity` 每轮按题型分组加一次。

**存储**：最小 P7 复用现有 `practice_records / answer_events / mistake_records / kind_stats`，
**没有 v14 迁移**。考试历史 / 逐题明细 / 会话恢复留到 P7.1。

## 九、动过的第三方包与 release 打包规则

这两处不是业务代码，但**改错了只在真机 / release 包上才炸**，记在这里免得后人当成噪音删掉。

**完整的绕行清单与第三方代码来源（含许可）在 [`docs/BYPASS.md`](BYPASS.md)** ——
包括 vendor 插件、R8 规则、`.gitattributes`、ABI 覆盖、构建脚本那五处绕行、
sqlite3 native asset 手工就位、依赖锁版本、大文件不进仓库、以及
`lib/core/tts_number_words.dart` / `kokoro_dialect.dart` 这些搬进来的第三方片段
各是什么许可。本节只留最容易踩的两条和最常用的判断。

### `packages/neural_tts/` —— vendored 的插件副本

`neural_tts 0.4.1` 的上游有两个会让 App 直接消失的 bug（`InputStream.readNBytes` 在
API < 33 上抛 `NoSuchMethodError`；插件只 `catch (Exception)`，`Error` 漏成进程级崩溃）。
上游没有修复版本，所以把 0.4.1 复制进 `packages/neural_tts/`，`pubspec.yaml` 用 `path:` 引用。

- **本地改动全部记在 `packages/neural_tts/CHANGELOG.md` 顶部**（当前 6 条：`readNBytes`
  → `readExactly`、`catch (Exception)` → `catch (Throwable)`、Kokoro 拒绝全 NaN、
  新增 `synthesizeToFile`、AAC 失败退回 WAV、Kitten 支持 `phonemeChunks` 并对齐
  `maxChunkSize` / `speed_priors` / `refLength`），改之前先看那份。
- 门口的三个检查脚本（`tool/check_*.dart`）只扫 `lib/`，`packages/` 不受分层 / 上帝类门禁约束
  —— 但也别在里面加业务逻辑，它是第三方的壳。
- 回退：删 `packages/neural_tts/`，`pubspec.yaml` 改回 `neural_tts: ^0.4.1`。

### `android/app/proguard-rules.pro` —— release 的 R8 规则

Flutter 的 release 默认开 R8（本仓库没写 `isMinifyEnabled`，但会生成
`build/app/outputs/mapping/release/mapping.txt`）。有些库的 Java 类**只被 native 侧 JNI 反查**、
Java 侧没有静态引用，R8 会当死代码裁掉，运行期报
`JNI DETECTED ERROR ... java_class == null in call to GetMethodID` 后 `SIGABRT`。
ONNX Runtime（离线神经朗读）就是这么炸的。

- 规则文件由 `android/app/build.gradle.kts` 的 release 块 `proguardFiles(...)` 挂上；
  `flutter_onnxruntime` / `neural_tts` 都**没有** `consumerProguardFiles`，插件自己的规则不生效。
- **新增依赖了 native 库的插件时，回头检查这份规则**；判断某个类有没有被裁，
  解 APK 的 `classes*.dex` 按类名搜一遍最快（手法见 `docs/TESTING.md` 第七节）。
- 结论：**凡是被 R8 影响的路径，debug / 集成测试全绿都不算验证过**，必须在 release 包上点一遍。

## 十、朗读四档：系统 / Kitten / Kokoro / Edge

口径只有一份：`lib/core/tts_provider.dart`（档位顺序、中文名、音色表、默认音色、
`parse*` 容错），`lib/services/pick_speech.dart` 按档造实现并在失败时退回系统朗读。

| 档位 | 实现文件 | 模型资源 | APK 增量 | 内存 | 联网 |
|---|---|---|---|---|---|
| `system` | `lib/services/shadowing_speech.dart` 的 `SystemSpeech` | 手机自带合成器 | 0 | 0 | 否 |
| `kitten` | `lib/services/kitten_speech.dart` | `assets/tts/kitten/`（int8，24.4MB）+ `voices.npz` 3.3MB + 共用词典 | ~27MB | ~235MB | 否 |
| `kokoro` | `lib/services/kokoro_speech.dart` | `assets/tts/kokoro/`（int8 量化，88MiB）+ 6 个音色（各 522KB）+ 共用词典 | ~88MB | ~500MB | 否 |
| `edge` | `lib/services/edge_speech.dart` | — | 0 | 0 | 是 |

离线档的共同约定：

- 模型随 APK 打包（`pubspec.yaml` 的 `assets/tts/...`），**首次朗读**才把文件从
  assets 拷到 `<应用支持目录>/tts/`，之后直接 `createEngine` + `load`；不联网、不做下载器。
- **Kokoro 权重不进仓库**（`model.onnx` 88MiB，超过 GitHub 建议的 50MB）：
  只放开发机，新机器先 `tool/fetch_kokoro_assets.sh`。缺文件时 `flutter build` /
  `flutter run` 会直接报缺 asset；运行时缺失则 `modelsPresent()` 为 false、退回系统档。
  口径见 `assets/tts/kokoro/README.md`。
- 都不实现 `SpeechProgressPort`：平台通道没有逐词区间，跟读页据此不亮词。
- 换音色 = 释放引擎 + 下次重建（ONNX 会话与音色缓存都会重来），设置页换完再试听会等几秒。
- 路径必须与 `packages/neural_tts` 的 `*Engine.initializationArguments()` 对齐：
  `<tts>/kokoro/{model.onnx,tokenizer.json,voices/<id>.bin}`、
  `<tts>/kitten/{kitten_tts_nano_v0_8.onnx,voices.npz,config.json}`、词典 `<tts>/en-us.bin`。
  Kitten 档在 2026-11-16 先被删（`557007d`，理由是「占 27MB、音色不如 Kokoro」），
  同一天又装回来（`f287a00`）：当时的「音色差」其实混着两件与引擎无关的事 ——
  Android 12 闪退（插件 `readNBytes`，已在本地副本修掉）和读错词（文本身份问题，
  见 `core/tts_text.dart`）。Kitten 运行时约 235MB，Kokoro 要 500MB 上下，
  低端机 / 内存紧张时 Kitten 是唯一能用的离线档。

Kokoro 只打 6 个音色（`kokoroVoiceOptions`：`af_heart` / `af_bella` / `af_nicole` /
`am_michael` / `bf_emma` / `bm_george`）；22 个全打会多 ~11MB。
`test/services/kokoro_speech_test.dart` 守着「打包文件 ↔ 设置页音色 ↔ 插件要的路径」
三者一致。模型文件用 `model_quantized.onnx`（int8，88MiB）：
2026-11-16 真机验收发现更小的 `model_q8f16.onnx`（82MiB）在这台手机的 ONNX
Runtime 1.28 CPU 后端上输出全是 NaN（听到的是十几秒静音），`model_quantized`
输出正常；`model_fp16.onnx`（163MB）会把 APK 顶到 200MB 以上，不采用。
`kokoroAssetsRevision` 记住打包资源的版本，换了模型会在首次朗读时整包重拷
（否则老安装会一直用支持目录里的旧模型）。

### 音素化：Kokoro 要 misaki 字母表，不能喂 espeak 拼法

`lib/services/kokoro_g2p.dart` 的 `KokoroG2P` 是 Kokoro 档唯一的音素来源，
两层：**malsami（misaki 的 Dart 移植）主路** + **`package:phonemize` 兜底**。

为什么非这样不可（2026-11-16 实测官方的 `misaki 0.9.4` 对正文高频 3000 词）：

| 管线 | 逐字节一致 | 只差重音 |
|---|---|---|
| `phonemize` + 字符映射（旧做法） | 3.3% | 49.3% |
| malsami | 84.8% | — |
| malsami + `ɾ→T` | 90.2% | 0.9% |

Kokoro 训练在 misaki 的输出上（`ʧ` / `ʤ` / `A` / `I` / `O` / `W` / `Y`，没有长音符
`ː`），而 espeak 写的是教科书 IPA（`tʃ` / `dʒ` / `eɪ` / `aɪ` / `oʊ` / `ː`）。
**这些东西全都在 Kokoro 的 vocab 里**，所以 tokenizer 不丢、不报错，模型只是
收到训练时没见过的 token —— 「语料零丢弃」是必要条件，不是充分条件。

三处配套：

- `lib/core/kokoro_dialect.dart`：espeak IPA → misaki 字母表的转换（左到右最长
  匹配、单次扫描、替换结果不回扫），带 16 组 CrispASR 公开黄金样本做测试。
- `assets/lexicons/us_{gold,silver}.json.gz`（1.43MB，源 6.1MB）：malsami 的
  `Lexicon.initialize()` 写死读未压缩的 `assets/us_gold.json`，这里换成读自己的
  gzip（`_GzipLexiconG2P` 只覆盖加载，词典逻辑仍是 malsami 的）。
- `PassthroughPhonemizer`（`packages/neural_tts/lib/src/phonemizer.dart`）：我们在
  Dart 侧算好音素再交给引擎，所以要把引擎的音素器换掉，否则它用 `phonemize`
  再算一遍 espeak 拼法覆盖掉。`NativeEngine._text()` 是所有路径的唯一入口。

malsami 的两个坑已在 `KokoroG2P` 里补掉：它按空白切词，`perfect.` 这种带标点的
词查不到（摘掉标点重查一次）；它打包的是旧快照词典（官方已把 `ɾ` 改成 `T`，
一律在 `_tidy` 里抹平）。

**Kitten 是反过来的**：它的 vocab 是 espeak 拼法（178 个符号，含 `ɝ` `ɫ`），
喂 misaki 字母表反而更糟。它的音素必须来自 **espeak-ng 本体** ——
`espeak` 包的 native assets 早就把 C 库编成 `libespeak_native.so` 打进 APK 了，
只缺数据；我们放 `assets/tts/espeak/`（849KB 英文子集），运行时
`EspeakPhonemizer` + `phonemeChunksFor()` 把「切原文 → 逐块音素化 →
`refLength` 取该块原文长度」三步做完再交给引擎。这条路上走过两个弯路
（Dart `phonemize` 只有 2.4% 一致、Kotlin 自写词典+规则瀑布 36.8%），
完整过程与判据在 `docs/TTS-PITFALLS.md` 的第三节，别再手写 G2P。

`android/app/proguard-rules.pro` 的 `-keep class ai.onnxruntime.** { *; }` 同时覆盖
插件里的 Kitten 与 Kokoro 类；**凡是被 R8 影响的路径，
debug 上验过不算数**，见上一节。

### 预生成朗读缓存（AAC，最多 2 篇）

用户 2026-11-16 提的需求：「手机存储有限，只存 2 篇的朗读音频」。最初按
**AAC 压缩**做，但真机复验发现 vivo 的 `MediaCodec` 输出 ADTS 时帧边界错位
（ffmpeg 解码报 `invalid data`），缓存音频“读不准”；试听走实时合成所以正常。
当天先退回 **WAV（Kokoro 原始 PCM）**：一篇 800 词约 15MB，两篇约 30MB。

2026-11-16 晚重做 AAC：坏帧的根因不是「AAC 这个格式不行」，而是旧编码器
`drain()` 把编码器吐出的整块缓冲当成**一个** AAC 帧、不校验它装不装得进 ADTS
的 13 位长度字段（≤8191），编码器合并多个 access unit 时后面那段没有自己的头。
新版 `AacEncoder` 补了三处校验（长度越界直接抛、剔除 `BUFFER_FLAG_CODEC_CONFIG`、
逐帧记账并打日志），上采样从零阶保持改成线性插值。同一句话实测
**AAC 17KB vs WAV 98KB（1/5.8）**，`ffmpeg -v error -i x.aac -f null -` 零报错。

- **入口**：精读页顶栏「更多 → 生成离线朗读」。面板里显示预计体积、逐句进度、
  取消 / 删除 / 重新生成。只有朗读档是 Kokoro 时才能生成。生成中可以关掉面板
  先去读（后台继续）；取消会让原生停止当前合成并作废本次 generation。
- **合成**：逐句调 vendored 插件的 `tts.synthesizeToFile`。Kotlin 侧
  `KokoroEngine.synthesizeToFile` 按**目标扩展名分流**：`.aac` 走新版
  `AacEncoder`（24kHz PCM 线性插值上采样到 48kHz → `MediaCodec` AAC-LC
  64kbps → 自己写 ADTS 头），其余扩展名仍写 24kHz/16bit/单声道 WAV
  （`RIFF` 头 + PCM），用于老缓存与调试导出。
- **文本**：进入 Kokoro 前过 `core/tts_text.dart` 的 `normalizeTtsText`：
  弯引号 `’‘` 归一成 ASCII 撇号（否则 `Arabia’s` 会被音素化成
  `Arabia` + `’` + `ˈɛs`），双引号去掉，长破折号变停顿。Kitten 当年也有
  同一个音素化器问题，只是它的模型本身也不准，没这么明显。
- **存储**：`<应用支持目录>/tts_audio/`：
  `index.json`（文章、音色、模型版本、每句 key→文件名）+ `articles/<文章目录>/<key>.aac`。
  `staging/` 是生成中的临时目录，取消 / 失败 / 下次启动都会删。
- **规则**：最多 2 篇，第 3 篇按 `lastUsedMs` 淘汰最久没用的（当前这篇永不淘汰）。
  key = FNV-1a(归一化原文 + 音色 + `kokoroAssetsRevision`)，换音色或换模型自动 miss。
  坏索引 / 坏条目逐条丢弃并计数，不会让 App 起不来；文件名只接受
  `^[0-9a-f]{8}\.(aac|wav)$`（`.wav` 是 2026-11-16 之前留下的老缓存，读进来还得能播），
  杜绝路径穿越。
- **播放**：`KokoroSpeech.speak` 先查缓存。命中直接用 `audioplayers` 播缓存文件，
  **不加载 88MB 模型 / 500MB 内存**；miss 才走原来的即时合成。缓存播放使用与
  即时合成同一套语速换算（`neuralRateOf`）。
- **朗读全文**（2026-11-17）：顶栏 ▶ 用 `ArticleAudioViewModel` 按句顺序播
  **已生成**的缓存文件（没生成过就提示先生成，不在线现合成），当前句沿用阅读页的
  高亮；点句朗读会先停掉整篇播放，避免两路声音叠加。播放器在
  `lib/services/tts_audio_player.dart`（audioplayers，逐文件等 `onPlayerComplete`）。
  离线面板里也有「播放全文（离线音频）」入口。
- **词库点词**：词库列表点词条 / 点小喇叭走同一个全局 `PickSpeech` 即时朗读；
  即时朗读不落文件（见 `docs/TTS-PITFALLS.md` 的「点单词发声会不会攒碎片文件」）。
- **代码**：`lib/models/tts_audio.dart`（纯数据）、`lib/core/tts_audio_cache.dart`
  （key / 估算 / LRU / 索引守卫，可单测）、`lib/core/tts_audio_adts.dart`
  （ADTS 帧扫描器：抓坏帧、采样率漂移、截断，纯 Dart 可单测）、
  `lib/core/tts_text.dart`（发音前归一化）、
  `lib/services/tts_audio_cache.dart`（文件读写）、
  `lib/services/tts_audio_service.dart`（逐句编排）、
  `lib/services/tts_audio_player.dart`（整篇顺序播放）、
  `lib/viewmodels/offline_audio_view_model.dart`（生成状态 / 进度 / 取消）、
  `lib/viewmodels/article_audio_view_model.dart`（整篇播放状态 + 当前句）、
  `ReaderViewModel`（打开文章时通知它 load）与 `reader_page.dart`（面板 / 顶栏 ▶）。
  原生改动记在 `packages/neural_tts/CHANGELOG.md`。

估算口径是英语 150 词/分、8KB/s（AAC 64kbps）；面板只用于给用户一个预期，
实际体积以生成结果为准。
