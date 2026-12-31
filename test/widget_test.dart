import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/theme/app_theme.dart';
import 'package:portable_ai_flutter/widgets/chat_bubble.dart';

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets('ChatBubble inline code is readable in Light Mode',
      (WidgetTester tester) async {
    final msg = MessageModel(
      role: MessageRole.assistant,
      content: 'Use `flutter analyze` now.',
    );

    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.lightTheme,
        themeMode: ThemeMode.light,
        home: Scaffold(body: ChatBubble(message: msg)),
      ),
    );

    final md = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    final codeColor = md.styleSheet?.code?.color;
    expect(codeColor, isNotNull);
    // Must be dark ink (low luminance), NOT the old unreadable #E6EDF3.
    expect(codeColor!.computeLuminance(), lessThan(0.15));
  });

  testWidgets('ChatBubble inline code stays bright in Dark Mode',
      (WidgetTester tester) async {
    final msg = MessageModel(
      role: MessageRole.assistant,
      content: 'Use `flutter test`.',
    );

    await tester.pumpWidget(
      GetMaterialApp(
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        home: Scaffold(body: ChatBubble(message: msg)),
      ),
    );

    final md = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    final codeColor = md.styleSheet?.code?.color;
    expect(codeColor, isNotNull);
    expect(codeColor!.computeLuminance(), greaterThan(0.6));
  });
}
