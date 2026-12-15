import 'package:flutter/material.dart';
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

  testWidgets(
    'ModelManagerSheet switches between Local Offline and Custom API Keys with presets',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const ProviderScope(child: NimoAiApp()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Get Model'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Local Offline'), findsOneWidget);
      expect(find.text('Custom API Keys'), findsOneWidget);

      await tester.tap(find.text('Custom API Keys'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Custom AI Models & API Keys'), findsOneWidget);
      expect(find.text('1-Tap Sign-In with OpenRouter'), findsOneWidget);
      expect(find.text('Sign in with OpenRouter'), findsOneWidget);
      expect(find.text('Free / Account'), findsOneWidget);
      expect(find.text('Cloud APIs'), findsOneWidget);
      expect(find.text('Self-Hosted'), findsOneWidget);

      final sheetScrollable = find.descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.byType(Scrollable),
      ).first;

      await tester.scrollUntilVisible(
        find.text('FreeLLMAPI'),
        150,
        scrollable: sheetScrollable,
      );
      expect(find.text('Google Gemini'), findsOneWidget);
      expect(find.text('DeepSeek'), findsOneWidget);
      expect(find.text('FreeLLMAPI'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Google Gemini'),
        -120,
        scrollable: sheetScrollable,
      );
      await tester.drag(sheetScrollable, const Offset(0, 120));
      await tester.pump();
      await tester.tap(find.text('Google Gemini'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Add Custom AI Model Key'), findsOneWidget);
      expect(find.text('Fetch Models'), findsOneWidget);
      expect(find.text('Save & Activate'), findsOneWidget);

      final apiKeyField = find.widgetWithText(
        TextField,
        'API Key (stored in Android Keystore)',
      );
      await tester.ensureVisible(apiKeyField);
      await tester.enterText(apiKeyField, 'freellmapi-demo-key');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Detected FreeLLMAPI API key'), findsOneWidget);
      await tester.ensureVisible(find.text('auto:fast'));
      expect(find.text('auto:fast'), findsOneWidget);
    },
  );

  testWidgets('Drawer opens On-Device AI Memory sheet from Settings', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(child: NimoAiApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('AI Memory'));
    await tester.tap(find.text('AI Memory'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('On-Device AI Memory'), findsOneWidget);
    expect(find.text('Add a durable rule or preference'), findsOneWidget);
  });

  testWidgets(
    'Drawer opens AI Skills sheet and opens New Custom Skill editor and composer slash menu',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const ProviderScope(child: NimoAiApp()));
      await tester.pumpAndSettle();

      // Open composer '/' autocomplete and verify Create Custom Skill shortcut
      final inputField = find.byType(TextField).last;
      await tester.enterText(inputField, '/');
      await tester.pump();
      expect(find.text('Create Custom Skill'), findsOneWidget);
      await tester.enterText(inputField, '');
      await tester.pump();

      // Open AI Skills from Drawer -> Settings
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('AI Skills'));
      await tester.tap(find.text('AI Skills'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('AI Skills'), findsWidgets);
      expect(find.text('New Skill'), findsOneWidget);
      expect(find.text('Import SKILL.md'), findsOneWidget);

      await tester.tap(find.text('New Skill'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('New Custom Skill'), findsOneWidget);
      expect(find.text('Design Style'), findsOneWidget);
      expect(find.text('Save Skill'), findsOneWidget);
    },
  );
}
