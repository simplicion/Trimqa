import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/widgets/bottom_sheet.dart';

void main() {
  testWidgets('AppBottomSheet omits close cross icon by default and closes on drag down', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  AppBottomSheet.show<void>(
                    context: context,
                    title: 'Test Sheet',
                    child: const SizedBox(height: 180, child: Text('Drag down body')),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Test Sheet'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);

    await tester.drag(find.byType(AppBottomSheet), const Offset(0, 420));
    await tester.pumpAndSettle();

    expect(find.text('Test Sheet'), findsNothing);
  });
}
