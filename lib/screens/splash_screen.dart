import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:get/get.dart';

import '../controllers/theme_controller.dart';
import '../routes/app_routes.dart';
import '../services/background_optimizer_service.dart';
import '../services/chat_storage_service.dart';
import '../services/llm_service.dart';
import '../services/local_api_server_service.dart';
import '../services/log_service.dart';
import '../services/model_manager.dart';
import '../services/wakelock_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ownmind_face.dart';
import '../widgets/ownmind_logo.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _status = 'Initializing...';
  String _errorDetail = '';
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    setState(() {
      _hasError = false;
      _errorDetail = '';
      _status = 'Initializing...';
    });

    try {
      final log = Get.find<LogService>()..init();

      setState(() => _status = 'Setting up storage...');
      log.info('Initializing storage...', source: 'Splash');
      await Get.find<ChatStorageService>().init();

      // Initialize WakelockService BEFORE LocalApiServerService & ModelManager
      // so foreground services are ready before any service calls startService().
      setState(() => _status = 'Setting up background services...');
      log.info('Setting up background services...', source: 'Splash');
      await Get.find<WakelockService>().init();

      setState(() => _status = 'Loading model catalog...');
      log.info('Loading model catalog...', source: 'Splash');
      await Get.find<ModelManager>().init();

      setState(() => _status = 'Preparing AI engine...');
      log.info('Preparing AI engine...', source: 'Splash');
      await Get.find<LlmService>().init();

      setState(() => _status = 'Preparing local API...');
      log.info('Preparing local API...', source: 'Splash');
      await Get.find<LocalApiServerService>().init();

      setState(() => _status = 'Ready!');
      log.info('All services initialized successfully', source: 'Splash');
      await Future.delayed(const Duration(milliseconds: 300));

      if (mounted) {
        await BackgroundOptimizerService.checkAndPrompt(context);
      }

      Get.offAllNamed(AppRoutes.home);
    } catch (e) {
      final redacted = LogService.redactPaths(e.toString());
      if (mounted) {
        setState(() {
          _hasError = true;
          _status = 'Initialization failed';
          _errorDetail = redacted;
        });
      }
      try {
        Get.find<LogService>().error('Init failed: $e', source: 'Splash');
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final redInk = ThemeController.redText(context);

    // Editorial monochrome palette matching warm alabaster / obsidian surfaces.
    final canvasBg = isDark ? const Color(0xFF0D0E10) : const Color(0xFFFAF9F7);
    final radialTint =
        isDark ? const Color(0xFF1A1C21) : const Color(0xFFF0EEE9);
    final primaryInk =
        isDark ? const Color(0xFFF5F4F0) : const Color(0xFF0E0E0E);
    final secondaryInk =
        isDark ? const Color(0xFF9C9FA6) : const Color(0xFF6B6A66);
    final hairline = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final chipBg = isDark
        ? const Color(0xFF14161A)
        : Colors.white.withValues(alpha: 0.78);
    final logoShadow = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0xFFE4E2DD);
    final isReady = _status == 'Ready!';

    return Scaffold(
      backgroundColor: canvasBg,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.18),
            radius: 0.92,
            colors: [radialTint, canvasBg],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OwnMindAnimatedLogo(
                      size: 112,
                      color: primaryInk,
                      shadowColor: logoShadow,
                      duration: const Duration(milliseconds: 950),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'OwnMind',
                      style: TextStyle(
                        fontFamily: 'Georgia',
                        fontFamilyFallback: const [
                          'Noto Serif',
                          'Times New Roman',
                          'serif',
                        ],
                        fontSize: 36,
                        fontWeight: FontWeight.w500,
                        color: primaryInk,
                        letterSpacing: -0.6,
                        height: 1.1,
                      ),
                    )
                        .animate()
                        .fadeIn(delay: 220.ms, duration: 600.ms)
                        .slideY(begin: 0.12, end: 0, curve: Curves.easeOutCubic),
                    const SizedBox(height: 10),
                    Text(
                      'Run local LLMs natively on your device',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w400,
                        color: secondaryInk,
                        letterSpacing: 0.1,
                      ),
                    )
                        .animate()
                        .fadeIn(delay: 360.ms, duration: 600.ms),
                    const SizedBox(height: 44),
                    if (_hasError) ...[
                      OwnMindFace(
                        size: 38,
                        mood: OwnMindFaceMood.error,
                        pack: OwnMindFacePack.capsule,
                        color: redInk,
                        borderColor: redInk.withValues(alpha: 0.65),
                        backgroundColor:
                            AppColors.red.withValues(alpha: isDark ? 0.12 : 0.06),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        _status,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: redInk,
                          letterSpacing: -0.1,
                        ),
                      ),
                      if (_errorDetail.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.red
                                .withValues(alpha: isDark ? 0.10 : 0.06),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppColors.red.withValues(alpha: 0.28),
                            ),
                          ),
                          child: SelectableText(
                            _errorDetail,
                            style: TextStyle(
                              fontSize: 12,
                              fontFamily: 'monospace',
                              color: primaryInk,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            onPressed: _initApp,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryInk,
                              foregroundColor: canvasBg,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Retry'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => Get.toNamed(AppRoutes.logs),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: primaryInk,
                              side: BorderSide(color: hairline),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            icon: const Icon(Icons.article_outlined, size: 18),
                            label: const Text('View Logs'),
                          ),
                        ],
                      ),
                    ] else ...[
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 280),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: chipBg,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: hairline),
                        ),
                        child: OwnMindThinkingIndicator(
                          label: _status,
                          mode: Get.isRegistered<ThemeController>()
                              ? Get.find<ThemeController>().indicatorMode.value
                              : OwnMindIndicatorMode.face,
                          style: Get.isRegistered<ThemeController>()
                              ? Get.find<ThemeController>().thinkingStyle.value
                              : OwnMindThinkingStyle.matrixSweep,
                          mood: isReady
                              ? OwnMindFaceMood.happy
                              : OwnMindFaceMood.loading,
                          facePack: Get.isRegistered<ThemeController>()
                              ? Get.find<ThemeController>().facePack.value
                              : OwnMindFacePack.capsule,
                          size: 24,
                          color: primaryInk,
                          textStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: primaryInk,
                            letterSpacing: 0.05,
                          ),
                        ),
                      )
                          .animate()
                          .fadeIn(delay: 480.ms, duration: 500.ms)
                          .slideY(begin: 0.16, end: 0, curve: Curves.easeOutCubic),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
