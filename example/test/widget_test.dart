import 'package:flutter_test/flutter_test.dart';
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
}
