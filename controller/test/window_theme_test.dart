import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the native frame follows the initial and selected Bao themes', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(LinkStore.vault, (call) async {
      expect(call.method, 'frameDark');
      sent.add(call.arguments);
      return null;
    });
    final themes = WorkbenchThemeService.instance;
    addTearDown(() {
      themes.removeListener(syncFrameTheme);
      messenger.setMockMethodCallHandler(LinkStore.vault, null);
    });
    await tester.runAsync(() async {
      themes.restore(setting: 'Bao Dark');
      await themes.initialize();
      await syncFrameTheme();
      themes.addListener(syncFrameTheme);
      await themes.setColorTheme('Bao Light');
      await themes.setColorTheme('Bao Dark');
    });
    expect(sent, [true, false, true]);
  });
}
