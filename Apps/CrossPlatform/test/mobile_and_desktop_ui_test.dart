import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';
import 'package:relay_app/app.dart';
import 'package:relay_app/core/services/credential_store.dart';
import 'package:relay_app/core/services/host_store.dart';
import 'package:relay_app/core/services/localization.dart';
import 'package:relay_app/core/services/theme_registry.dart';
import 'package:relay_app/core/state/workspace_controller.dart';

void main() {
  setUpAll(() {
    ThemeRegistry.instance.loadFromJsonString(
      File('assets/protocol/themes.json').readAsStringSync(),
    );
    RelayLocalization.instance.loadFromJsonString(
      File('assets/protocol/locales.json').readAsStringSync(),
    );
  });

  Future<WorkspaceController> makeTestController() async {
    final controller = WorkspaceController(
      credentialStore: CredentialStore(memoryOnly: true),
      hostStore: HostStore(loadSystemConfig: false),
    );
    controller.theme = ThemeRegistry.instance.byIdOrName('paper');
    controller.languageCode = 'en';
    controller.initialized = true;
    await controller.toggleDemoMode(true);
    return controller;
  }

  testWidgets('Android Mobile UI: 4-tab bottom nav, demo session cards, and terminal accessory bar',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final controller = await makeTestController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(RelayApp(controller: controller, forceDesktop: false));
    await tester.pumpAndSettle();

    // Phone-first 4-tab bottom navigation, no desktop sidebar
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(const Key('desktop_sidebar')), findsNothing);
    expect(find.text('DEMO'), findsOneWidget);

    // Demo server sessions appear as cards
    expect(find.text('Roll out Relay 1.8.7 edge mirrors'), findsOneWidget);

    // Tap session card to launch immersive mobile terminal
    await tester.tap(find.text('Roll out Relay 1.8.7 edge mirrors'));
    await tester.pumpAndSettle();

    // Verify horizontally scrollable accessory bar above keyboard
    expect(find.byKey(const Key('mobile_terminal_accessory_bar')), findsOneWidget);
    expect(find.text('Esc'), findsOneWidget);
    expect(find.text('Tab'), findsOneWidget);
    expect(find.text('Ctrl'), findsOneWidget);
    expect(find.text('Alt+↑'), findsOneWidget);

    // Toggle sticky Ctrl key and emit soft-keyboard 'c' -> intercepts into Ctrl+C ('\x03')
    await tester.tap(find.text('Ctrl'));
    await tester.pump();
    controller.activeConsole!.terminal.onOutput?.call('c');
    await tester.pump();
    expect(controller.activeConsole!.tailText, contains('cancelled'));

    // Scroll accessory bar to Alt+↑ and tap
    await tester.ensureVisible(find.text('Alt+↑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alt+↑'));
    await tester.pump();

    // Tap top-bar Files button -> opens real remote directory browser sheet
    await tester.tap(find.byKey(const Key('mobile_terminal_files_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mobile_remote_directory_sheet')), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Go back and inspect Settings tab (12 themes + 10 languages)
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Relay 1.8.7 (30) · Protocol Parity with macOS'), findsOneWidget);
  });

  testWidgets('Windows Desktop UI: thin-line tree sidebar, overview cards, console, dual files, and Ctrl+, workbench',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final controller = await makeTestController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(RelayApp(controller: controller, forceDesktop: true));
    await tester.pumpAndSettle();

    // Desktop sidebar present, no mobile bottom nav
    expect(find.byKey(const Key('desktop_sidebar')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('prod-eu-01 (Demo)'), findsWidgets);
    expect(find.text('Roll out Relay 1.8.7 edge mirrors'), findsOneWidget);

    // Open session into DesktopConsoleView
    await tester.tap(find.text('Roll out Relay 1.8.7 edge mirrors'));
    await tester.pumpAndSettle();
    expect(find.text('View Question'), findsOneWidget);

    // Toggle dual-pane Local <-> Remote file browser
    await tester.tap(find.byIcon(Icons.folder_outlined));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('desktop_dual_files')), findsOneWidget);

    // Open 3-tab Appearance Workbench via Ctrl+,
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
    expect(find.text('Opacity'), findsOneWidget);
    expect(find.text('Known Hosts'), findsOneWidget);
  });

  testWidgets('Windows Desktop Terminal: Shift+Enter inserts ESC+CR newline without submitting',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final controller = await makeTestController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(RelayApp(controller: controller, forceDesktop: true));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Roll out Relay 1.8.7 edge mirrors'));
    await tester.pumpAndSettle();

    final sent = <String>[];
    final console = controller.activeConsole!;
    console.inputInterceptor = (data) {
      sent.add(data);
      return data;
    };

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();

    expect(sent, contains('\x1b\r'));
  });

  testWidgets('Windows Desktop Terminal: Ctrl+C repeat after selection copy does not leak SIGINT',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? copiedClipboard;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedClipboard = (call.arguments as Map)['text'] as String?;
      } else if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': copiedClipboard ?? ''};
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final controller = await makeTestController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(RelayApp(controller: controller, forceDesktop: true));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Roll out Relay 1.8.7 edge mirrors'));
    await tester.pumpAndSettle();

    final console = controller.activeConsole!;
    final sent = <String>[];
    console.inputInterceptor = (data) {
      sent.add(data);
      return data;
    };

    // Select all via Ctrl+A (on non-Apple) or set selection directly on the terminal controller
    final termViewState = tester.state<TerminalViewState>(find.byType(TerminalView));
    final termCtrl = termViewState.widget.controller!;
    console.terminal.write('hello relay copy test\r\n');
    await tester.pump();
    termCtrl.setSelection(
      console.terminal.buffer.createAnchor(0, 0),
      console.terminal.buffer.createAnchor(10, 0),
    );
    await tester.pump();

    // Press and hold Ctrl+C: KeyDown copies selection & clears it; KeyRepeat must NOT send \x03
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyC);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(copiedClipboard, isNotNull);
    expect(copiedClipboard, isNotEmpty);
    expect(sent, isNot(contains('\x03')));

    // After releasing Ctrl+C, a fresh Ctrl+C with no selection sends SIGINT (\x03)
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(sent, contains('\x03'));
  });
}
