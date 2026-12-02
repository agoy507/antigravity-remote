import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ag_remote_client/core/remote_controller.dart';
import 'package:ag_remote_client/screens/pairing_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('PairingScreen renders inputs and button correctly', (WidgetTester tester) async {
    final controller = RemoteController();

    await tester.pumpWidget(
      MaterialApp(
        home: PairingScreen(controller: controller),
      ),
    );

    // Verify title and prompt
    expect(find.text('Antigravity Remote'), findsOneWidget);
    expect(find.text('Hubungkan smartphone Anda ke Antigravity di PC'), findsOneWidget);

    // Verify fields
    expect(find.text('PC Host / IP'), findsOneWidget);
    expect(find.text('Port'), findsOneWidget);
    expect(find.text('6-Digit Pairing PIN'), findsOneWidget);

    // Verify connect button
    expect(find.text('Hubungkan ke Antigravity'), findsOneWidget);
  });

  testWidgets('PairingScreen validates 6-digit numeric PIN before submitting', (WidgetTester tester) async {
    final controller = RemoteController();

    await tester.pumpWidget(
      MaterialApp(
        home: PairingScreen(controller: controller),
      ),
    );

    // Enter invalid pin with letters
    await tester.enterText(find.byKey(const Key('input_pin')), '12ab56');
    await tester.tap(find.byKey(const Key('btn_connect')));
    await tester.pump();

    // Verify error SnackBar
    expect(find.text('PIN harus 6 digit angka'), findsOneWidget);
  });
}
