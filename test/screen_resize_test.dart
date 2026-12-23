import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:bao_link/bao_link_io.dart';
import 'package:bao_screen/bao_screen.dart';
import 'package:baoclient/screen.dart';
import 'package:baoclient/client.dart' show describe;
import 'package:baocode/ide/ide_menu.dart';
import 'package:baocode/ide/ide_switch.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/ui_zoom.dart';
import 'package:baocode/workspace/window_header/window_buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScreenPeer extends Fake implements LinkPeer {
  final channel = _ScreenChannel();

  @override
  Future<LinkChannel> openChannel(
    String method, [
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  ]) async => channel;
}

class _ScreenChannel extends Fake implements LinkChannel {
  final frames = StreamController<Uint8List>();
  final sent = <Uint8List>[];

  @override
  Map<String, Object?> get handshake => {
    'canControl': true,
    'displays': [
      for (var id = 0; id < 2; id++) {'id': id, 'name': 'Monitor $id'},
    ],
  };

  @override
  Stream<Uint8List> get incoming => frames.stream;
  @override
  Future<void> sendRaw(Uint8List message) async => sent.add(message);
  @override
  Future<void> close() async => frames.close();
}

void main() {
  test('noDisplay explains how to recover a remote screen', () {
    expect(
      describe(const LinkRemoteException('noDisplay', 'No displays available')),
      contains('唤醒显示器'),
    );
  });
  testWidgets('zoomed caption ends at display menu and menu keys stay local', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const window = MethodChannel('baocode/window');
    const viewer = MethodChannel(BaoScreenChannels.control);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      BaoScreenChannels.decodeFrame,
      (_) async => null,
    );
    final peer = _ScreenPeer();
    List<int>? bounds;
    messenger.setMockMethodCallHandler(window, (call) async {
      if (call.method == 'screenCaption') bounds = call.arguments as List<int>;
      return null;
    });
    messenger.setMockMethodCallHandler(
      viewer,
      (call) async => call.method == 'createViewer'
          ? {'viewerId': 1, 'textureId': 2}
          : null,
    );
    try {
      const zoom = 1.25;
      const ratio = 1.5;
      tester.view.devicePixelRatio = ratio;
      tester.view.physicalSize = const Size(1500, 900);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: UiZoom.zoomed(MediaQuery.of(context), zoom),
            child: UiZoom(scale: zoom, child: child),
          ),
          home: ScreenView(peer, notify: (_) {}),
        ),
      );
      peer.channel.frames.add(
        ScreenProtocol.encode(
          VideoFramePacket(
            seq: 1,
            tsMs: 0,
            flags: 0,
            width: 800,
            height: 600,
            displayId: 0,
            nalBytes: Uint8List(1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final menu = find.byType(IdeMenuButton);
      final drag = find.byWidgetPredicate(
        (w) =>
            w is GestureDetector &&
            w.onPanStart != null &&
            w.onDoubleTap != null,
      );
      final start = tester.getTopLeft(drag) * ratio;
      final end = tester.getBottomRight(drag) * ratio;
      expect(bounds, [
        start.dx.ceil(),
        start.dy.ceil(),
        end.dx.floor(),
        end.dy.floor(),
      ]);
      expect(bounds![2], (tester.getTopLeft(menu).dx * ratio).floor());

      await tester.tap(find.byType(IdeSwitch));
      await tester.pumpAndSettle();
      expect(tester.widget<IdeSwitch>(find.byType(IdeSwitch)).value, isTrue);
      peer.channel.sent.clear();
      await tester.sendKeyEvent(
        LogicalKeyboardKey.keyA,
        physicalKey: PhysicalKeyboardKey.keyA,
      );
      expect(peer.channel.sent, hasLength(2));
      peer.channel.sent.clear();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Monitor 1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final packet =
          ScreenProtocol.decode(peer.channel.sent.single) as StreamConfigPacket;
      expect(packet.config.displayId, 1);
      expect(packet.config.forceIdr, isTrue);
      expect(tester.widget<IdeSwitch>(find.byType(IdeSwitch)).value, isFalse);
      await tester.pumpWidget(const SizedBox());
    } finally {
      tester.view.reset();
      messenger.setMockMethodCallHandler(window, null);
      messenger.setMockMethodCallHandler(viewer, null);
      messenger.setMockMessageHandler(BaoScreenChannels.decodeFrame, null);
      debugDefaultTargetPlatformOverride = null;
    }
  });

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
