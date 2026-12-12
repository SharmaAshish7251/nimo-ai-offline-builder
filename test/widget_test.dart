import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/app.dart';

void main() {
  testWidgets('Nimo AI renders simple 3-tab shell and playable starter apps', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: NimoAiApp(),
      ),
    );
    await tester.pump();

    expect(find.text('Nimo AI'), findsOneWidget);
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Code'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('What do you want to build today?'), findsOneWidget);
    expect(find.text('Designer Portfolio'), findsOneWidget);
    expect(find.text('Expense Tracker'), findsOneWidget);
    expect(find.text('Pomodoro Focus'), findsOneWidget);
  });
}
