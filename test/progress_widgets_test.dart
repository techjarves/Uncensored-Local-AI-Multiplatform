import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:portable_ai_flutter/models/ai_model_info.dart';
import 'package:portable_ai_flutter/models/download_state.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/services/inference/inference_engine.dart';
import 'package:portable_ai_flutter/theme/app_theme.dart';
import 'package:portable_ai_flutter/widgets/chat_bubble.dart';
import 'package:portable_ai_flutter/widgets/model_card.dart';

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  AiModelInfo sampleModel() => const AiModelInfo(
        id: 'm1',
        name: 'Gemma Test 2B',
        filename: 'gemma-test.gguf',
        url: 'https://example.com/gemma-test.gguf',
        sizeGb: 1.5,
        minRamGb: 4,
        label: 'STANDARD',
        badge: 'FAST',
        systemPrompt: '',
      );

  Widget wrap(Widget child, {ThemeMode mode = ThemeMode.dark}) {
    return GetMaterialApp(
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: mode,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );
  }

  testWidgets('ModelCard renders Connecting, Resuming, Downloading %, Verifying, and null downloadState safely',
      (WidgetTester tester) async {
    Widget buildCard(DownloadState? ds) => wrap(
          ModelCard(
            model: sampleModel(),
            isDownloaded: false,
            isCurrentlyDownloading: true,
            downloadState: ds,
            isLoaded: false,
            isLoadingModel: false,
            onDownload: () {},
            onCancelDownload: () {},
            onLoad: () {},
            onDelete: () {},
          ),
        );

    // Null downloadState safety
    await tester.pumpWidget(buildCard(null));
    expect(find.text('CONNECTING'), findsOneWidget);
    expect(find.text('Connecting…'), findsOneWidget);
    final nullBar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(nullBar.value, isNull);

    // Connecting phase
    await tester.pumpWidget(buildCard(DownloadState(
      filename: 'gemma-test.gguf',
      totalBytes: 1000,
      phase: DownloadPhase.connecting,
    )));
    expect(find.text('CONNECTING'), findsOneWidget);
    expect(find.text('Connecting…'), findsOneWidget);

    // Resuming phase
    await tester.pumpWidget(buildCard(DownloadState(
      filename: 'gemma-test.gguf',
      totalBytes: 1000,
      receivedBytes: 250,
      phase: DownloadPhase.resuming,
    )));
    expect(find.text('RESUMING'), findsOneWidget);
    expect(find.text('Resuming download…'), findsOneWidget);

    // Determinate Downloading XX.X% phase
    await tester.pumpWidget(buildCard(DownloadState(
      filename: 'gemma-test.gguf',
      totalBytes: 100 * 1024 * 1024,
      receivedBytes: 42.5 * 1024 * 1024,
      speedBytesPerSec: 5 * 1024 * 1024,
      phase: DownloadPhase.downloading,
    )));
    expect(find.text('DOWNLOADING'), findsOneWidget);
    expect(find.text('42.5%'), findsOneWidget);
    expect(find.textContaining('42.5 MB / 100.0 MB'), findsOneWidget);

    // Verifying phase
    await tester.pumpWidget(buildCard(DownloadState(
      filename: 'gemma-test.gguf',
      totalBytes: 100 * 1024 * 1024,
      receivedBytes: 100 * 1024 * 1024,
      phase: DownloadPhase.verifying,
    )));
    expect(find.text('VERIFYING'), findsOneWidget);
    expect(find.text('Verifying GGUF & SHA-256…'), findsOneWidget);
    final verifyBar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(verifyBar.value, isNull);
  });

  testWidgets('ModelCard renders indeterminate loading bar, elapsed timer, Stop, CPU fallback, and >60s stall warning',
      (WidgetTester tester) async {
    bool cancelled = false;
    bool triedEdge = false;
    bool keptWaiting = false;

    await tester.pumpWidget(wrap(
      ModelCard(
        model: sampleModel(),
        isDownloaded: true,
        isCurrentlyDownloading: false,
        isLoaded: false,
        isLoadingModel: true,
        loadingStage: LoadStage.fallingBackToCpu,
        loadingStatusMsg: 'GPU load failed — retrying on CPU...',
        loadingElapsedSeconds: 65,
        isLoadingIndeterminate: true,
        usedCpuFallback: true,
        isLoadingStalled: true,
        onDownload: () {},
        onCancelDownload: () {},
        onLoad: () {},
        onDelete: () {},
        onCancelLoad: () => cancelled = true,
        onTryEdge: () => triedEdge = true,
        onKeepWaiting: () => keptWaiting = true,
      ),
    ));

    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, isNull);
    expect(find.text('01:05'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('GPU load failed — falling back to CPU (safe mode).'), findsOneWidget);
    expect(find.text('Taking longer than expected (>60s).'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    expect(cancelled, isTrue);

    await tester.tap(find.text('Keep Waiting'));
    expect(keptWaiting, isTrue);

    await tester.tap(find.text('Try Edge (CPU)'));
    expect(triedEdge, isTrue);

    // Non-stalled loading state shows Stop action button.
    cancelled = false;
    await tester.pumpWidget(wrap(
      ModelCard(
        model: sampleModel(),
        isDownloaded: true,
        isCurrentlyDownloading: false,
        isLoaded: false,
        isLoadingModel: true,
        loadingStage: LoadStage.loadingWeights,
        loadingStatusMsg: 'Loading weights...',
        loadingElapsedSeconds: 12,
        isLoadingIndeterminate: true,
        isLoadingStalled: false,
        onDownload: () {},
        onCancelDownload: () {},
        onLoad: () {},
        onDelete: () {},
        onCancelLoad: () => cancelled = true,
      ),
    ));
    expect(find.text('00:12'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    expect(cancelled, isTrue);
  });

  testWidgets('ModelCard renders dismissible error banner',
      (WidgetTester tester) async {
    bool dismissed = false;
    bool retried = false;

    await tester.pumpWidget(wrap(
      ModelCard(
        model: sampleModel(),
        isDownloaded: true,
        isCurrentlyDownloading: false,
        isLoaded: false,
        isLoadingModel: false,
        errorMessage: 'Out of memory while loading model.',
        onDownload: () {},
        onCancelDownload: () {},
        onLoad: () => retried = true,
        onDelete: () {},
        onDismissError: () => dismissed = true,
      ),
    ));

    expect(find.text('Out of memory while loading model.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('View Logs'), findsOneWidget);

    await tester.tap(find.byTooltip('Dismiss error'));
    expect(dismissed, isTrue);

    await tester.tap(find.text('Retry'));
    expect(retried, isTrue);
  });

  testWidgets('ChatBubble light-mode fenced code block uses warm alabaster surface #F1F0EC',
      (WidgetTester tester) async {
    final msg = MessageModel(
      role: MessageRole.assistant,
      content: '```dart\nfinal x = 1;\n```',
    );

    await tester.pumpWidget(wrap(ChatBubble(message: msg), mode: ThemeMode.light));

    final md = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    final deco = md.styleSheet?.codeblockDecoration as BoxDecoration?;
    expect(deco, isNotNull);
    expect(deco!.color, const Color(0xFFF1F0EC));
    expect(deco.color, isNot(const Color(0xFF1E1E2E)));
  });
}
