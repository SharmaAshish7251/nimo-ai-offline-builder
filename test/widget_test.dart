import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/app.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Nimo AI defaults to Chats on fresh launch and switches to Builder 3-tab shell from sidebar',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const ProviderScope(child: NimoAiApp()));
      await tester.pumpAndSettle();

      expect(find.text('Nimo AI'), findsOneWidget);
      expect(find.text('Chats'), findsOneWidget);
      expect(find.text('Code'), findsNothing);
      expect(find.text('Preview'), findsNothing);

      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();

      expect(find.text('Builder'), findsOneWidget);
      expect(find.text('Chats'), findsWidgets);

      await tester.tap(find.text('Builder'));
      await tester.pumpAndSettle();

      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Code'), findsOneWidget);
      expect(find.text('Preview'), findsOneWidget);
    },
  );
}
