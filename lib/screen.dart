import 'strings.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:baocode/workspace/window_controls.dart';
import 'package:baocode/theme/app_theme.dart';

import 'package:bao_link/bao_link_io.dart';
import 'package:bao_screen/bao_screen.dart' hide PointerScrollEvent;
import 'package:bao_screen/bao_screen.dart' as remote show PointerScrollEvent;
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:baocode/ide/ide_menu.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/ide/ide_switch.dart';
import 'package:baocode/ide/ide_hover.dart';

import 'package:baocode/chat/widgets/pixel_loader.dart';

import 'client.dart';

bool get _windowsChrome => defaultTargetPlatform == TargetPlatform.windows;

class ScreenView extends StatefulWidget {
  const ScreenView(
    this.peer, {
    super.key,
    required this.notify,
    this.caption,
    this.deviceName = '',
  });
  final Widget? caption;
  final String deviceName;
  final ValueChanged<String> notify;
  final LinkPeer peer;
  @override
  State<ScreenView> createState() => _ScreenViewState();
}

class _ScreenViewState extends State<ScreenView> {
  final viewer = MethodChannelBaoScreenViewer();
  final focus = FocusNode();
  final keys = <int>{};
  LinkChannel? channel;
  ScreenViewerHandle? handle;
  ScreenHostStatus? status;
  String? error;
  int display = 0;
  double aspect = 0;
  bool control = false;
  ScreenPointerButton? button;
  Offset point = Offset.zero;
  late final AppLifecycleListener life;
  bool get enabled =>
      control &&
      status?.canControl == true &&
      status?.locked != true &&
      status?.localInputActive != true;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(onInactive: release);
    start();
  }

  Future<void> start() async {
    try {
      handle = await viewer.initialize();
      if (!mounted) {
        await viewer.dispose();
        return;
      }
      final ch = await widget.peer.openChannel(LinkMethods.screenStream, {
        'mode': 'control',
      });
      if (!mounted) {
        await ch.close();
        return;
      }
      channel = ch;
      status = ScreenHostStatus.fromJson(ch.handshake);
      setState(() {});
      await for (final data in ch.incoming) {
        if (!mounted) break;
        final packet = ScreenProtocol.decode(data);
        if (packet is VideoFramePacket) {
          await viewer.feedPacket(packet);
          if (!mounted) break;
          final ratio = packet.width / packet.height;
          if (aspect != ratio || display != packet.displayId) {
            setState(() {
              aspect = ratio;
              display = packet.displayId;
            });
          }
          transmit(
            FrameAckPacket(
              lastDecodedSeq: packet.seq,
              clientTsMs: DateTime.now().millisecondsSinceEpoch & 0xffffffff,
            ),
          );
        } else if (packet is StatusJsonPacket) {
          setState(() {
            status = packet.status;
            if (!enabled) {
              release();
              control = false;
            }
          });
        }
      }
      if (mounted) setState(() => error = ui('屏幕共享已结束'));
    } catch (e) {
      if (mounted) setState(() => error = describe(e));
      await channel?.close();
    }
  }

  void transmit(ScreenPacket packet) =>
      channel?.sendRaw(ScreenProtocol.encode(packet)).ignore();
  void input(ScreenInputEvent event) =>
      channel?.sendRaw(event.toWirePacket()).ignore();
  void release() {
    for (final key in keys) {
      input(KeyCodeEvent(hidUsage: key, down: false));
    }
    keys.clear();
    if (button != null) click(false);
  }

  void click(bool down) {
    if (button != null) {
      input(
        PointerButtonEvent(
          displayId: display,
          button: button!,
          down: down,
          x: point.dx,
          y: point.dy,
        ),
      );
    }
    if (!down) button = null;
  }

  @override
  void dispose() {
    release();
    life.dispose();
    focus.dispose();
    channel?.close().ignore();
    if (handle != null) viewer.dispose().ignore();
    super.dispose();
  }

  Future<void> clipboard(bool read) async {
    String message;
    try {
      if (read) {
        final value = map(
          await widget.peer.call(LinkMethods.screenClipboardRead),
        );
        await Clipboard.setData(ClipboardData(text: value['text']));
        message = ui('已复制到本机');
      } else {
        final text = (await Clipboard.getData('text/plain'))?.text;
        if (text == null || text.isEmpty) throw ui('本机剪贴板为空');
        if (!mounted) return;
        await widget.peer.call(LinkMethods.screenClipboardWrite, {
          'text': text,
        });
        message = ui('已发送到对方剪贴板');
      }
    } catch (e) {
      message = describe(e);
    }
    if (mounted) {
      widget.notify(message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cursor = status?.cursor;
    return ScreenFrame(
      child: Dialog.fullscreen(
        child: ScaffoldMessenger(
          child: Scaffold(
            body: Column(
              children: [
                ScreenTitleBar(
                  deviceName: widget.deviceName,
                  mode: status?.localInputActive == true
                      ? ui('对方正在操作')
                      : enabled
                      ? ui('远程控制中')
                      : ui('只读'),
                  caption: widget.caption,
                  onBack: () => Navigator.pop(context),
                  actions: [
                    if ((status?.displays.length ?? 0) > 1)
                      IdeMenuButton(
                        icon: Codicons.deviceDesktop,
                        tooltip: ui('显示器'),
                        entries: () => [
                          for (final d in status!.displays)
                            IdeMenuAction(
                              d.name,
                              checked: display == d.id,
                              onSelected: () {
                                if (!mounted) return;
                                release();
                                setState(() => control = false);
                                transmit(
                                  StreamConfigPacket(
                                    config: ScreenStreamConfig(
                                      displayId: d.id,
                                      forceIdr: true,
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    IdeActionButton(
                      tooltip: ui('复制对方剪贴板到本机'),
                      onPressed: channel == null ? null : () => clipboard(true),
                      icon: Codicons.copy,
                    ),
                    IdeActionButton(
                      tooltip: ui('发送本机剪贴板文本'),
                      onPressed: !enabled ? null : () => clipboard(false),
                      icon: Codicons.clippy,
                    ),
                    Text(ui('键鼠')),
                    IdeSwitch(
                      semanticLabel: ui('远程键鼠'),
                      value: enabled,
                      enabled:
                          status?.canControl == true &&
                          status?.locked != true &&
                          status?.localInputActive != true,
                      onChanged: (v) {
                        if (!v) release();
                        setState(() => control = v);
                        if (v) focus.requestFocus();
                      },
                    ),
                  ],
                ),
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: error != null
                          ? Text(
                              error!,
                              style: const TextStyle(color: Colors.white),
                            )
                          : aspect == 0
                          ? const PixelLoader.agent()
                          : AspectRatio(
                              aspectRatio: aspect,
                              child: LayoutBuilder(
                                builder: (_, constraints) {
                                  void move(PointerEvent e) {
                                    if (!enabled) return;
                                    point = Offset(
                                      (e.localPosition.dx /
                                              constraints.maxWidth)
                                          .clamp(0, 1),
                                      (e.localPosition.dy /
                                              constraints.maxHeight)
                                          .clamp(0, 1),
                                    );
                                    input(
                                      PointerMoveAbsEvent(
                                        displayId: display,
                                        x: point.dx,
                                        y: point.dy,
                                      ),
                                    );
                                  }

                                  return Focus(
                                    focusNode: focus,
                                    onFocusChange: (v) {
                                      if (!v) release();
                                    },
                                    onKeyEvent: (_, e) {
                                      if (!enabled ||
                                          ModalRoute.of(context)?.isCurrent ==
                                              false) {
                                        return KeyEventResult.ignored;
                                      }
                                      final key = HidKeys.fromPhysicalKey(
                                        e.physicalKey,
                                      );
                                      if (key == null) {
                                        return KeyEventResult.ignored;
                                      }
                                      final down = e is! KeyUpEvent;
                                      if (down) {
                                        keys.add(key);
                                      } else if (!keys.remove(key)) {
                                        return KeyEventResult.handled;
                                      }
                                      input(
                                        KeyCodeEvent(hidUsage: key, down: down),
                                      );
                                      return KeyEventResult.handled;
                                    },
                                    child: Listener(
                                      behavior: HitTestBehavior.opaque,
                                      onPointerHover: move,
                                      onPointerMove: move,
                                      onPointerDown: (e) {
                                        if (!enabled) return;
                                        focus.requestFocus();
                                        move(e);
                                        button =
                                            e.buttons == kSecondaryMouseButton
                                            ? ScreenPointerButton.right
                                            : e.buttons == kMiddleMouseButton
                                            ? ScreenPointerButton.middle
                                            : ScreenPointerButton.left;
                                        click(true);
                                      },
                                      onPointerUp: (_) => click(false),
                                      onPointerCancel: (_) => release(),
                                      onPointerSignal: (e) {
                                        if (enabled &&
                                            e is PointerScrollEvent) {
                                          input(
                                            remote.PointerScrollEvent(
                                              displayId: display,
                                              dx: e.scrollDelta.dx / 100,
                                              dy: -e.scrollDelta.dy / 100,
                                            ),
                                          );
                                        }
                                      },
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Texture(textureId: handle!.textureId),
                                          if (cursor?.visible == true &&
                                              cursor?.x != null &&
                                              cursor?.y != null)
                                            Positioned(
                                              left:
                                                  cursor!.x! *
                                                  constraints.maxWidth,
                                              top:
                                                  cursor.y! *
                                                  constraints.maxHeight,
                                              child: const Icon(
                                                Icons.north_west,
                                                color: Colors.white,
                                                size: 18,
                                                shadows: [
                                                  Shadow(blurRadius: 3),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Report only the title and free space to Windows. The rest of the header
/// stays interactive in Flutter, even when forwarding input to the host.
class ScreenTitleBar extends StatefulWidget {
  const ScreenTitleBar({
    super.key,
    required this.deviceName,
    required this.mode,
    required this.actions,
    required this.onBack,
    this.caption,
  });
  final String deviceName;
  final String mode;
  final List<Widget> actions;
  final VoidCallback onBack;
  final Widget? caption;

  @override
  State<ScreenTitleBar> createState() => _ScreenTitleBarState();
}

class _ScreenTitleBarState extends State<ScreenTitleBar> {
  final _area = GlobalKey();
  Rect? _reported;
  static const _window = MethodChannel('baocode/window');

  Future<void> _report(Rect rect) async {
    if (!_windowsChrome || rect == _reported) return;
    _reported = rect;
    try {
      await _window.invokeMethod<void>(
        'screenCaption',
        Int32List.fromList([
          rect.left.ceil(),
          rect.top.ceil(),
          rect.right.floor(),
          rect.bottom.floor(),
        ]),
      );
    } on MissingPluginException {
      // An older runner still has the Flutter gesture handlers below.
    }
  }

  @override
  void dispose() {
    unawaited(_report(Rect.zero));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // localToGlobal already includes UI zoom. Only the view's DPI remains.
    final ratio = View.of(context).devicePixelRatio;
    return ColoredBox(
      color: AppColors.background,
      child: SizedBox(
        height: AppMetrics.headerHeight,
        child: Row(
          children: [
            const SizedBox(width: 8),
            IdeActionButton(
              icon: Codicons.arrowLeft,
              tooltip: ui('结束远程查看并返回'),
              onPressed: widget.onBack,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (_windowsChrome) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final box =
                          _area.currentContext?.findRenderObject()
                              as RenderBox?;
                      if (!mounted ||
                          box == null ||
                          !box.attached ||
                          !box.hasSize) {
                        return;
                      }
                      unawaited(
                        _report(
                          Rect.fromPoints(
                            box.localToGlobal(Offset.zero) * ratio,
                            box.localToGlobal(
                                  box.size.bottomRight(Offset.zero),
                                ) *
                                ratio,
                          ),
                        ),
                      );
                    });
                  }
                  return GestureDetector(
                    key: _area,
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: _windowsChrome
                        ? () => WindowControls.windowCommand('maximize')
                        : null,
                    onPanStart: _windowsChrome
                        ? (_) => WindowControls.windowCommand('move')
                        : null,
                    child: SizedBox.expand(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          [
                            ui('远程屏幕'),
                            widget.mode,
                            if (widget.deviceName.isNotEmpty) widget.deviceName,
                          ].join(' · '),
                          style: TextStyle(
                            color: AppColors.text,
                            fontSize: 12.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            ...widget.actions,
            const SizedBox(width: 10),
            ?widget.caption,
          ],
        ),
      ),
    );
  }
}

/// Reserve the outermost edge for local sizing. The viewer never forwards
/// these gestures to the remote computer, even when control is enabled.
class ScreenFrame extends StatelessWidget {
  const ScreenFrame({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!_windowsChrome) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: WindowControls.maximizedOf(View.of(context).viewId),
      child: child,
      builder: (_, maximized, content) {
        Widget edge(
          int id,
          MouseCursor cursor, {
          double? l,
          double? t,
          double? r,
          double? b,
        }) => Positioned(
          left: l,
          top: t,
          right: r,
          bottom: b,
          width: l != null && r != null ? null : 5,
          height: t != null && b != null ? null : 5,
          child: MouseRegion(
            cursor: cursor,
            child: Listener(
              key: ValueKey('resize$id'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (e.buttons == kPrimaryMouseButton) {
                  WindowControls.windowCommand('resize$id');
                }
              },
            ),
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            content!,
            if (!maximized) ...[
              edge(1, SystemMouseCursors.resizeLeft, l: 0, t: 0, b: 0),
              edge(2, SystemMouseCursors.resizeRight, r: 0, t: 0, b: 0),
              edge(3, SystemMouseCursors.resizeUp, l: 0, t: 0, r: 0),
              edge(6, SystemMouseCursors.resizeDown, l: 0, r: 0, b: 0),
              edge(4, SystemMouseCursors.resizeUpLeft, l: 0, t: 0),
              edge(5, SystemMouseCursors.resizeUpRight, r: 0, t: 0),
              edge(7, SystemMouseCursors.resizeDownLeft, l: 0, b: 0),
              edge(8, SystemMouseCursors.resizeDownRight, r: 0, b: 0),
            ],
          ],
        );
      },
    );
  }
}
