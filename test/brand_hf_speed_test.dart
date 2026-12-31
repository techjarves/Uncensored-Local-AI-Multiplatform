import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portable_ai_flutter/models/ai_model_info.dart';
import 'package:portable_ai_flutter/services/hf_catalog_service.dart';
import 'package:portable_ai_flutter/services/inference/inference_engine.dart';
import 'package:portable_ai_flutter/theme/app_theme.dart';
import 'package:portable_ai_flutter/widgets/ownmind_face.dart';
import 'package:portable_ai_flutter/widgets/ownmind_logo.dart';

void main() {
  test('bundled assets/models_catalog.json has 12 verified models and 8 under 1 GB', () {
    final raw = File('assets/models_catalog.json').readAsStringSync();
    final list = jsonDecode(raw) as List<dynamic>;
    expect(list.length, 12);

    final models = list
        .map((e) => AiModelInfo.fromJson(e as Map<String, dynamic>))
        .toList();
    expect(models.where((m) => m.isUnder1Gb).length, 8);
    expect(models.where((m) => m.isUncensored).length, greaterThanOrEqualTo(9));
    for (final m in models) {
      expect(m.sha256, isNotNull);
      expect(m.sha256!.length, 64);
      expect(m.sizeBytes, greaterThan(0));
      expect(m.url, startsWith('https://huggingface.co/'));
    }
  });

  test('HfCatalogService searches, excludes gated repos, lists/sorts GGUF files, and converts to AiModelInfo', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/api/models') {
        return http.Response(
          jsonEncode([
            {
              'id': 'org/Tiny-0.5B-abliterated-GGUF',
              'downloads': 5000,
              'likes': 42,
              'tags': ['gguf', 'abliterated', 'text-generation'],
              'gated': false,
            },
            {
              'id': 'org/Gated-Model-GGUF',
              'downloads': 99999,
              'likes': 500,
              'tags': ['gguf'],
              'gated': 'manual',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.url.path.endsWith('/tree/main')) {
        return http.Response(
          jsonEncode([
            {
              'path': 'mmproj-model-f16.gguf',
              'size': 200000000,
              'lfs': {'oid': 'a' * 64, 'size': 200000000},
            },
            {
              'path': 'tiny-Q8_0.gguf',
              'size': 530000000,
              'lfs': {'oid': 'b' * 64, 'size': 530000000},
            },
            {
              'path': 'tiny-Q4_K_M.gguf',
              'size': 397000000,
              'lfs': {'oid': 'c' * 64, 'size': 397000000},
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('not found', 404);
    });

    final service = HfCatalogService(httpClientFactory: () => client);
    final repos = await service.searchModels(
      query: 'abliterated',
      filter: HfCategoryFilter.under1Gb,
      sort: HfSortOption.downloads,
    );
    expect(repos.length, 1);
    expect(repos.first.id, 'org/Tiny-0.5B-abliterated-GGUF');
    expect(repos.first.isAbliterated, isTrue);
    expect(repos.first.isUncensored, isTrue);

    final files = await service.listRepoGgufFiles(repos.first.id);
    expect(files.length, 3);
    // Primary Q4_K_M should be sorted before Q8_0 and mmproj.
    expect(files.first.filename, 'tiny-Q4_K_M.gguf');
    expect(files.first.quant, 'Q4_K_M');
    expect(files.last.isMmproj, isTrue);

    final model = service.toAiModelInfo(repos.first, files.first);
    expect(model.isCustom, isTrue);
    expect(model.isUnder1Gb, isTrue);
    expect(model.isUncensored, isTrue);
    expect(model.sha256, 'c' * 64);
  });

  test('SpeedProfile maps honestly to real llamadart knobs', () {
    expect(SpeedProfile.fastest.streamBatchTokenThreshold, 1);
    expect(SpeedProfile.fastest.streamBatchByteThreshold, 64);
    expect(SpeedProfile.fastest.reusePromptPrefix, isTrue);
    expect(SpeedProfile.fastest.flashAttention, isFalse);
    expect(SpeedProfile.balanced.reusePromptPrefix, isTrue);
    expect(SpeedProfile.edge.recommendedEngineType, EngineType.edge);
    expect(SpeedProfile.fromStorage('fastest'), SpeedProfile.fastest);
    expect(SpeedProfile.fromStorage('unknown'), SpeedProfile.balanced);
  });

  testWidgets('OwnMindLogo, OwnMindFace, OwnMindOrbitIcon, and OwnMindThinkingIndicator render cleanly in light & dark modes',
      (WidgetTester tester) async {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: mode,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  OwnMindLogo(size: 48),
                  OwnMindAnimatedLogo(size: 64, pulse: false),
                  OwnMindFace(mood: OwnMindFaceMood.idle, pack: OwnMindFacePack.capsule, animate: false),
                  OwnMindFace(mood: OwnMindFaceMood.thinking, pack: OwnMindFacePack.minimal, animate: false),
                  OwnMindFace(mood: OwnMindFaceMood.error, pack: OwnMindFacePack.mixed, animate: false),
                  OwnMindOrbitIcon(style: OwnMindThinkingStyle.latitudeOrb, animate: false),
                  OwnMindOrbitIcon(style: OwnMindThinkingStyle.sineBars, animate: false),
                  OwnMindOrbitIcon(style: OwnMindThinkingStyle.matrixSweep, animate: false),
                  OwnMindOrbitIcon(style: OwnMindThinkingStyle.orbitPulse, animate: false),
                  OwnMindThinkingIndicator(label: 'Thinking…'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Thinking…'), findsOneWidget);
      expect(find.byType(OwnMindLogo), findsOneWidget);
      expect(find.byType(OwnMindFace), findsNWidgets(4)); // 3 standalone + 1 inside indicator
    }
  });

  testWidgets('OwnMindThinkingIndicator and OwnMindStatusIcon render strictly Face OR Orb',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: Column(
            children: [
              OwnMindThinkingIndicator(
                label: 'Face mode',
                mode: OwnMindIndicatorMode.face,
              ),
              OwnMindStatusIcon(
                mode: OwnMindIndicatorMode.face,
                animate: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(OwnMindFace), findsNWidgets(2));
    expect(find.byType(OwnMindOrbitIcon), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(
          body: Column(
            children: [
              OwnMindThinkingIndicator(
                label: 'Orb mode',
                mode: OwnMindIndicatorMode.orb,
                style: OwnMindThinkingStyle.latitudeOrb,
              ),
              OwnMindStatusIcon(
                mode: OwnMindIndicatorMode.orb,
                style: OwnMindThinkingStyle.orbitPulse,
                animate: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(OwnMindOrbitIcon), findsNWidgets(2));
    expect(find.byType(OwnMindFace), findsNothing);
  });
}
