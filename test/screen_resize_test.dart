import 'dart:ui' show PointerDeviceKind;

import 'package:baoclient/screen.dart';
import 'package:baocode/workspace/window_header/window_buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'screen title moves, maximizes and keeps window controls separate',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      const channel = MethodChannel('baocode/window');
      final messenger = tester.binding.defaultBinaryMessenger;
      final commands = <String>[];
      final bounds = <List<int>>[];
      var remoteClicks = 0;
      var back = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'windowCommand') {
          commands.add(call.arguments as String);
        }
        if (call.method == 'screenCaption') {
          bounds.add(call.arguments as List<int>);
        }
        return null;
      });
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(900, 540);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ScreenFrame(
                child: Column(
                  children: [
                    ScreenTitleBar(
                      deviceName: 'Computer',
                      mode: '只读',
                      actions: const [SizedBox(width: 120)],
                      onBack: () => back = true,
                      caption: const WindowButtons(
                        minimizeKey: ValueKey('min'),
                        maximizeKey: ValueKey('max'),
                        closeKey: ValueKey('close'),
                      ),
                    ),
                    Expanded(
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (_) => remoteClicks++,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(bounds.last[0], greaterThan(0));
        expect(
          bounds.last[2],
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('min'))).dx),
        );
        const title = Offset(235, 16);
        await tester.dragFrom(
          title,
          const Offset(50, 30),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tapAt(title, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(title, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        for (final key in ['min', 'max', 'close']) {
          await tester.tap(find.byKey(ValueKey(key)));
          await tester.pumpAndSettle();
        }
        expect(commands, ['move', 'maximize', 'minimize', 'maximize', 'close']);
        expect(remoteClicks, 0);
        final oldRight = bounds.last[2];
        tester.view.physicalSize = const Size(520, 450);
        await tester.pumpAndSettle();
        expect(bounds.last[2], oldRight - 380);
        await tester.tapAt(const Offset(18, 16));
        expect(back, isTrue);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(bounds.last, [0, 0, 0, 0]);
      } finally {
        tester.view.reset();
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('Linux and macOS leave the window edges to the native frame', (
    tester,
  ) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in [TargetPlatform.linux, TargetPlatform.macOS]) {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(
        ScreenFrame(key: ValueKey(platform), child: const SizedBox.expand()),
      );
      expect(find.byKey(const ValueKey('resize1')), findsNothing);
      expect(find.byType(SizedBox), findsOneWidget);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('screen edges resize the viewer without sending pointer input', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const channel = MethodChannel('baocode/window');
    final commands = <String>[];
    var remoteClicks = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'windowCommand') {
        commands.add(call.arguments as String);
      }
      return null;
    });
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: ScreenFrame(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => remoteClicks++,
            ),
          ),
        ),
      );
      for (var i = 1; i <= 8; i++) {
        await tester.tap(
          find.byKey(ValueKey('resize$i')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
      }
      expect(commands, [for (var i = 1; i <= 8; i++) 'resize$i']);
      expect(remoteClicks, 0);
      await tester.tapAt(const Offset(200, 200));
      expect(remoteClicks, 1);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
