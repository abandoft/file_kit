import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:file_kit_example/main.dart';

void main() {
  testWidgets('shows file management actions', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Demo()));
    expect(find.text('Open files'), findsOneWidget);
    expect(find.text('Export file'), findsOneWidget);
  });

  testWidgets(
    'shows public downloads when OHOS folder selection is unavailable',
    (tester) async {
      const channel = MethodChannel('com.abandoft.file_kit');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getStorageCapabilities');
        return {'downloadDirectory': true};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: Demo()));
      await tester.pumpAndSettle();
      expect(find.text('Export to Downloads'), findsOneWidget);
      expect(find.text('Remember folder'), findsNothing);
      expect(find.text('Share demo in Files'), findsNothing);
    },
  );

  testWidgets(
    'publishing is explicit and stopping sharing clears only the registry',
    (tester) async {
      const channel = MethodChannel('com.abandoft.file_kit');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'getStorageCapabilities') {
          return {'shareWorkspaces': true};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const MaterialApp(home: Demo()));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'getStorageCapabilities');
      expect(find.text('Share demo in Files'), findsOneWidget);
      await tester.tap(find.text('Stop sharing demo'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'setSharedWorkspaces');
      expect(calls.last.arguments, {'workspaces': [], 'readOnly': false});
      expect(find.text('Sharing off. Files kept.'), findsOneWidget);
    },
  );
}
