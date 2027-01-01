import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drgodly_app/main.dart';

void main() {
  testWidgets('DrGodly app renders AuthScreen and enters Ask DrGodly shell as Guest',
      (WidgetTester tester) async {
    await tester.pumpWidget(const DrGodlyApp());
    await tester.pumpAndSettle();

    expect(find.text('DrGodly'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('auth_guest_button')));
    await tester.tap(find.byKey(const Key('auth_guest_button')));
    await tester.pumpAndSettle();

    expect(find.text('DrGodly'), findsOneWidget);
    expect(find.text('Ask DrGodly'), findsOneWidget);
  });

  testWidgets(
      'Emergency prompt, region switch, and tab navigation work without A2UI IntegrityError',
      (WidgetTester tester) async {
    // Use desktop-width viewport matching the 460px shell frame.
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const DrGodlyApp());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('auth_guest_button')));
    await tester.tap(find.byKey(const Key('auth_guest_button')));
    await tester.pumpAndSettle();

    // Send emergency prompt -> triggers rebuild of existing sleep A2UI surface + new emergency surface.
    final listScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byType(TextField),
      200,
      scrollable: listScrollable,
    );
    final composer = find.byType(TextField).first;
    await tester.ensureVisible(composer);
    await tester.enterText(composer, 'I have severe chest pain');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Call 911 Now'), findsOneWidget);

    // Open Profile modal and switch region to India -> triggers full AskDrGodly rebuild.
    await tester.tap(find.byIcon(Icons.person).first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('IN / ABHA'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('IN'), findsOneWidget);
    expect(find.textContaining('Call 108 Now'), findsOneWidget);

    // Switch region to MENA -> verifies emergency number 998 and badge update.
    await tester.tap(find.byIcon(Icons.person).first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('MENA / HIE'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('MENA'), findsOneWidget);
    expect(find.textContaining('Call 998 Now'), findsOneWidget);

    // Open Onboarding from Profile -> starts at Step 1 of 3 and completes cleanly.
    await tester.tap(find.byIcon(Icons.person).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Setup & Onboarding (Health ID / Records)'));
    await tester.tap(find.text('Setup & Onboarding (Health ID / Records)'));
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 3'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 3'), findsOneWidget);
    await tester.tap(find.text('Finish Setup'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Visit Manager -> Family Care & Sleep Analysis.
    await tester.tap(find.text('Manager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Family Care'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sleep Analysis'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Visit Devices -> open AI Fitness Band -> Back button returns to Smart Devices.
    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('AI Fitness Band'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('AI Fitness Band'));
    await tester.pumpAndSettle();
    expect(find.text('24-HOUR SENSOR STREAM'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('24-HOUR SENSOR STREAM'), findsNothing);
    expect(find.text('AI Fitness Band'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Visit Care -> Insurance tab.
    await tester.tap(find.text('Care'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Insurance'));
    await tester.pumpAndSettle();
    expect(find.text('Check Coverage'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
