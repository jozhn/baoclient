// Regenerate the README illustrations with flutter test tool/readme_screenshots.dart.
// Only the data source is simulated. Use the production widgets and real fonts.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bao_editor/textmate/textmate_syntax.dart';
import 'package:bao_editor/textmate/textmate_worker.dart';
import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/widgets/context_meter.dart';
import 'package:baocode/ide/ide_code_diff.dart';
import 'package:baocode/ide/ide_code_editor.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _before = '''// Elevation gain in meters
type Point = {
  distance: number
  altitude: number | null
}

export function ascent(route: Point[]) {
  let gain = 0
  let last = 0

  for (const point of route) {
    const h = point.altitude ?? 0
    gain += Math.max(0, h - last)
    last = h
  }

  return gain
}''';

const _after = '''// Elevation gain in meters
type Point = {
  distance: number
  altitude: number | null
}

export function ascent(route: Point[]) {
  let gain = 0
  let last: number | null = null

  for (const point of route) {
    const h = point.altitude

    // Start fresh after a gap.
    if (h === null) {
      last = null
      continue
    }

    if (last !== null && h > last) {
      gain += h - last
    }
    last = h
  }

  return gain
}

export function label(value: number) {
  return Math.round(value) + ' m'
}''';

class _Demo extends Controller {
  _Demo(super.store, this.zh);
  final bool zh;
  String t(String en, String cn) => zh ? cn : en;

  @override
  Future<Json> call(String method, [Json params = const {}]) async =>
      switch (method) {
        LinkMethods.files => {
          'paths': [
            'docs/metrics.md',
            'public/marker.svg',
            'public/terrain.webp',
            'src/components/Profile.tsx',
            'src/hooks/useRoute.ts',
            'src/geometry.ts',
            'src/ascent.ts',
            'src/bounds.ts',
            'src/distance.ts',
            'src/format.ts',
            'src/gradient.ts',
            'src/index.ts',
            'src/route.ts',
            'src/theme.css',
            'test/ascent.test.ts',
            'test/bounds.test.ts',
            'test/distance.test.ts',
            'test/fixtures.ts',
            'test/route.test.ts',
            '.gitignore',
            'LICENSE',
            'package.json',
            'README.md',
            'tsconfig.json',
            'vite.config.ts',
          ],
          'changes': {
            'src/ascent.ts': 'modified',
            'test/ascent.test.ts': 'modified',
            'docs/metrics.md': 'modified',
          },
        },
        LinkMethods.read => {'original': _before, 'text': _after},
        _ => throw StateError('Unexpected request: $method'),
      };

  void connectDemo() {
    final projects = [
      'trail-atlas',
      'map-studio',
      'field-notes',
      'waypoint-api',
    ];
    final titles = [
      t('Fix elevation gain', '修正累计爬升计算'),
      t('Offline map tiles', '离线地图瓦片'),
      t('Route comparison', '对比两条路线'),
      t('Export GPX tracks', '导出 GPX 轨迹'),
      t('Night map palette', '夜间地图配色'),
      t('Zoom shortcuts', '地图缩放快捷键'),
      t('Cluster trail markers', '合并密集标记点'),
      t('Add a photo journal', '添加照片日记'),
      t('Sync field recordings', '同步野外录音'),
      t('Search by location', '按地点搜索'),
      t('Cache route metadata', '缓存路线元数据'),
      t('Rate limit retries', '请求限流与重试'),
      t('Publish the OpenAPI spec', '发布 OpenAPI 文档'),
    ];
    final now = DateTime.now();
    device = store.key.id;
    target = const DeviceInfo(
      name: 'Studio',
      system: 'Windows 11',
      kind: 'windows',
    );
    route = const LinkPath(LinkPathKind.relay, rtt: Duration(milliseconds: 28));
    state = LinkState.fromJson({
      'projects': [
        for (final name in projects)
          {
            'id': name,
            'name': name,
            'branch': 'fix/elevation',
            'path': '/work/$name',
          },
      ],
      'sessions': [
        for (final (i, title) in titles.indexed)
          {
            'id': 's$i',
            'title': title,
            'project':
                projects[i < 4
                    ? 0
                    : i < 7
                    ? 1
                    : i < 10
                    ? 2
                    : 3],
            'updated': now
                .subtract(
                  Duration(
                    minutes: [
                      2,
                      18,
                      46,
                      77,
                      121,
                      195,
                      302,
                      482,
                      679,
                      893,
                      1452,
                      3094,
                      6138,
                    ][i],
                  ),
                )
                .millisecondsSinceEpoch,
            if (i == 5) 'unread': true,
            if (i == 0) 'pinned': true,
          },
      ],
      'bots': [
        {'id': 'b0', 'name': t('Trail guide', '徒步向导')},
        {'id': 'b1', 'name': t('Code reviewer', '代码审查助手')},
      ],
    });
    project = projects.first;
    session = 's0';
    items = [
      {
        't': 'user',
        'text': t(
          'The trail starts at 840 m, but the app counts that as a climb. Fix the total and check what happens when GPS samples are missing.',
          '路线起点海拔 840 米，应用却把这段高度也算进了爬升。帮我修正累计爬升，顺便检查 GPS 采样缺失的情况。',
        ),
        'worked': 74000,
        'usage': {'in': 28400, 'out': 2210, 'cost': 0.17, 'speed': 44.2},
      },
      {'t': 'thinking', 'text': 'Review elevation data', 'seconds': 8},
      for (final path in [
        'src/ascent.ts',
        'src/route.ts',
        'test/ascent.test.ts',
        'docs/metrics.md',
      ])
        {'t': 'tool', 'kind': 'read', 'target': path, 'status': 'succeeded'},
      {
        't': 'terminal',
        'command': 'npm test',
        'status': 'succeeded',
        'output': '18 passed',
      },
      {
        't': 'text',
        'final': true,
        'text': t(
          '''**Fixed the extra 840 m.** The first reading sets the starting point. Only uphill segments add to the total.

A missing GPS sample used to reset the altitude to zero. Now a gap starts a new segment. The next reading sets a fresh baseline.

**Regression checks**

| Altitude samples (m) | Gain |
| --- | ---: |
| 840 → 865 → 850 → 890 | 65 m |
| 840 → gap → 890 | 0 m |
| 890 → 870 → 840 | 0 m |

All 18 tests passed. The distance calculation is unchanged.''',
          '''**已扣除多算的 840 米。** 现在用首个海拔读数作为起点，只累计上坡路段的高度差。

之前一旦缺少 GPS 采样，海拔就会被重置为零。现在从下一个有效读数开始新路段，信号中断也不会导致爬升虚高。

**回归测试**

| 海拔采样（米） | 累计爬升 |
| --- | ---: |
| 840 → 865 → 850 → 890 | 65 米 |
| 840 → 缺失 → 890 | 0 米 |
| 890 → 870 → 840 | 0 米 |

全部 18 项测试通过，距离计算逻辑保持不变。''',
        ),
        'suggest': [
          t('Check a GPX file', '验证 GPX 文件'),
          t('Plot the profile', '绘制海拔曲线'),
          t('Review the tests', '检查测试用例'),
        ],
      },
    ];
    update = LinkSessionUpdate.fromJson({
      'session': session,
      'count': items.length,
      'items': items,
      'context': {
        'used': 47800,
        'window': 200000,
        'compactAt': 167000,
        'parts': [
          for (final e in {
            'system': 3200,
            'memory': 4700,
            'tools': 8200,
            'skills': 1900,
            'messages': 29800,
          }.entries)
            {'part': e.key, 'tokens': e.value},
        ],
      },
      'quota': {
        'accounts': [
          {
            'current': true,
            'windows': [
              {'minutes': 300, 'left': 71},
              {'minutes': 10080, 'left': 44},
            ],
          },
        ],
      },
      'changes': [
        {'path': 'src/ascent.ts', 'added': 19, 'removed': 3},
        {'path': 'test/ascent.test.ts', 'added': 24, 'removed': 0},
        {'path': 'docs/metrics.md', 'added': 4, 'removed': 1},
      ],
      'choices': [
        for (final e in {
          'mode': 'agent',
          'permission': 'default',
          'model': 'Claude Sonnet',
          'context': '200K',
          'effort': 'High',
        }.entries)
          {
            'kind': e.key,
            'selected': e.value,
            'options': [
              {'id': e.value, 'label': e.key == 'mode' ? 'Agent' : e.value},
            ],
          },
      ],
    });
    online = true;
    notifyListeners();
  }

  void showTrackCheck() {
    items = [
      {
        't': 'user',
        'text': t(
          'Can you check this against a real GPX track before we merge?',
          '合并前，用一条实际的 GPX 轨迹验证一下。',
        ),
        'worked': 42000,
        'usage': {'in': 21400, 'out': 1060, 'cost': 0.12, 'speed': 35.3},
      },
      {
        't': 'tool',
        'kind': 'read',
        'target': 'test/fixtures/ridge.gpx',
        'status': 'succeeded',
      },
      {
        't': 'terminal',
        'command': 'npm run check:track',
        'status': 'succeeded',
        'output': 'OK',
      },
      {
        't': 'text',
        'final': true,
        'text': t(
          '''The **North Ridge** recording contains 2,418 points and two GPS gaps.

```sh
npm run check:track -- test/fixtures/ridge.gpx
```

The corrected climb is **612 m**, matching the reference export. The old calculation reported 1,452 m.

I also checked the raw GPX file. The coordinates and timestamps are unchanged.''',
          '''**北山脊**这条轨迹包含 2,418 个采样点，途中有两处 GPS 信号中断。

```sh
npm run check:track -- test/fixtures/ridge.gpx
```

修正后的累计爬升是 **612 米**，与参考文件一致。原算法算出来是 1,452 米。

我还核对了原始 GPX 文件，经纬度和时间戳都没有变化。''',
        ),
        'suggest': [
          t('Add this test case', '加入测试用例'),
          t('Check the descent', '检查累计下降'),
          t('Review the diff', '查看代码差异'),
        ],
      },
    ];
    notifyListeners();
  }
}

Future<void> _fonts() async {
  final dir = Directory('${Platform.environment['WINDIR']}/Fonts');
  Future<void> load(String file, List<String> names) async {
    final bytes = ByteData.sublistView(
      await File('${dir.path}/$file').readAsBytes(),
    );
    for (final name in names) {
      await (FontLoader(name)..addFont(Future.value(bytes))).load();
    }
  }

  await load('msyh.ttc', [
    'Ahem',
    'sans-serif',
    '-apple-system',
    'Roboto',
    'Roboto Medium',
    'Microsoft YaHei UI',
    'Segoe UI',
  ]);
  await load('consola.ttf', [
    'JetBrains Mono',
    'Fira Code',
    'Consolas',
    'Cascadia Mono',
    'Menlo',
    'SF Mono',
    'monospace',
  ]);
  await load('segmdl2.ttf', ['Segoe Fluent Icons']);
  for (final f in {
    'codicon': 'assets/codicons/codicon.ttf',
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
  }.entries) {
    await (FontLoader(f.key)..addFont(rootBundle.load(f.value))).load();
  }
}

void main() {
  textMateWorkerLauncher = () async => TextMateInProcessWorker.create();
  setUp(rootBundle.clear);
  for (final lang in ['en', 'zh']) {
    testWidgets('Render BaoClient README ($lang)', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('baoclient-preview-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final store = LinkStore(
        File('${tmp.path}/devices.json'),
        LinkIdentity.generate(),
      )..language = lang;
      final c = _Demo(store, lang == 'zh');
      final key = GlobalKey();
      final theme = WorkbenchThemeService.instance;
      theme.restore(setting: 'Bao Light');
      await tester.runAsync(() async {
        await theme.initialize();
        if (lang == 'en') await _fonts();
      });

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 768);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        RepaintBoundary(key: key, child: BaoApp(c, discover: false)),
      );
      c.connectDemo();
      Future<void> settle() async {
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 320)),
        );
        await tester.pumpAndSettle();
      }

      Future<void> click(Finder target) async {
        await tester.tap(target.first);
        await settle();
      }

      Future<void> save(String scene, {bool animate = false}) async {
        debugPrint('Capturing $scene');
        if (!animate) await settle();
        await tester.runAsync(() async {
          final box =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await box.toImage(pixelRatio: 2);
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          final file = File('docs/screenshots/$scene-$lang.png');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(data.buffer.asUint8List());
          image.dispose();
        });
      }

      await settle();
      await click(find.byIcon(Codicons.files));
      for (final dir in ['src', 'test']) {
        await click(find.text(dir));
      }
      await tester.drag(
        find.byType(VerticalDivider).last,
        const Offset(-34, 0),
      );
      await settle();
      await click(find.text('ascent.ts'));
      expect(find.byType(IdeCodeEditor), findsOneWidget);
      await save('workspace');
      await tester.runAsync(() => theme.setColorTheme('Bao Dark'));
      await settle();
      await click(find.text(c.t('Changes', '变更')));
      await click(find.text('ascent.ts'));
      expect(find.byType(IdeCodeDiff), findsOneWidget);
      await save('review');
      await click(find.byIcon(Codicons.layoutSidebarRight));
      c.showTrackCheck();
      tester.view.physicalSize = const Size(1220, 814);
      await settle();
      await click(find.byType(ContextMeter));
      await save('usage');
      await click(find.byType(ContextMeter));
      await tester.runAsync(() => theme.setColorTheme('Bao Light'));
      await settle();
      await click(find.text(c.t('Search', '搜索')));
      await save('search');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
      await click(find.byIcon(Codicons.settingsGear));
      await tester.tap(find.byKey(const ValueKey('settings-appearance')));
      await tester.pump();
      // The loader previews animate continuously while this page is visible.
      await tester.pump(const Duration(milliseconds: 400));
      await save('appearance', animate: true);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });
  }
}
