import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../controllers/chat_controller.dart';
import '../controllers/model_controller.dart';
import '../controllers/theme_controller.dart';
import '../routes/app_routes.dart';
import '../services/background_optimizer_service.dart';
import '../services/chat_storage_service.dart';
import '../services/inference/inference_engine.dart';
import '../services/llm_service.dart';
import '../services/local_api_server_service.dart';
import '../services/model_manager.dart';
import '../theme/app_colors.dart';
import '../widgets/ownmind_face.dart';

class SettingsScreen extends StatelessWidget {
  /// When true, no Scaffold — just the body content for embedding in tabs.
  final bool embedded;

  const SettingsScreen({super.key, this.embedded = false});

  @override
  Widget build(BuildContext context) {
    if (embedded) {
      return const _SettingsBody(showBackButton: false);
    }
    return Scaffold(
      backgroundColor: context.bg,
      body: const _SettingsBody(showBackButton: true),
    );
  }
}

class _SettingsBody extends StatelessWidget {
  final bool showBackButton;

  const _SettingsBody({this.showBackButton = false});

  @override
  Widget build(BuildContext context) {
    final chatCtrl = Get.find<ChatController>();
    final modelManager = Get.find<ModelManager>();
    final themeCtrl = Get.find<ThemeController>();
    final apiServer = Get.find<LocalApiServerService>();
    final storage = Get.find<ChatStorageService>();
    final llm = Get.find<LlmService>();

    return Column(
      children: [
        // ── Editorial Top Bar ────────────────────────────
        Container(
          padding: EdgeInsets.only(
            top: showBackButton ? MediaQuery.of(context).padding.top : 0,
            left: 12,
            right: 12,
            bottom: 8,
          ),
          decoration: BoxDecoration(
            color: context.bg,
            border: Border(
              bottom: BorderSide(color: context.borderFaint, width: 1),
            ),
          ),
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                if (showBackButton) ...[
                  Tooltip(
                    message: 'Back',
                    child: Material(
                      color: context.bgCard,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => Get.back(),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: context.border),
                          ),
                          child: Icon(
                            Icons.arrow_back_rounded,
                            size: 19,
                            color: context.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Text(
                  'Settings',
                  style: AppColors.serifStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: context.text,
                    letterSpacing: -0.35,
                  ),
                ),
              ],
            ),
          ),
        ),

        // ── Body ─────────────────────────────────────────
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                children: [
                  // ── Speed & Performance Profile ───────────────
                  _sectionHeader(context, 'Speed & Performance Profile'),
                  const SizedBox(height: 8),
                  _SpeedProfileCard(llm: llm),

                  const SizedBox(height: 28),

                  // ── Appearance & Personality ──────────────────
                  _sectionHeader(context, 'Appearance & Personality'),
                  const SizedBox(height: 8),
                  _AppearancePersonalityCard(themeCtrl: themeCtrl),

                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 12),
                    const _BatteryOptimizationCard(),
                  ],

                  const SizedBox(height: 28),

                  // ── System Prompt ─────────────────────────────
                  _sectionHeader(context, 'Global System Prompt'),
                  const SizedBox(height: 6),
                  Text(
                    'Applied to all new chats. Existing chats keep their own prompt.',
                    style: TextStyle(fontSize: 12, color: context.textD),
                  ),
                  const SizedBox(height: 10),
                  _GlobalSystemPromptField(chatCtrl: chatCtrl),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _confirmClearPrompt(context, chatCtrl),
                      icon: const Icon(Icons.clear_rounded, size: 16),
                      style: TextButton.styleFrom(
                        foregroundColor: context.redText,
                        minimumSize: const Size(0, 44),
                      ),
                      label: const Text(
                        'Clear Prompt',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // ── Temperature ───────────────────────────────
                  _sectionHeader(context, 'Temperature'),
                  const SizedBox(height: 10),
                  _card(
                    context,
                    child: Obx(() {
                      final temp = chatCtrl.temperature.value.clamp(0.0, 2.0);
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.thermostat_rounded,
                              size: 20,
                              color: context.textM,
                            ),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: context.primaryFill,
                                  inactiveTrackColor: context.border,
                                  thumbColor: context.primaryFill,
                                  overlayColor:
                                      context.primaryFill.withValues(alpha: 0.14),
                                ),
                                child: Slider(
                                  value: temp,
                                  min: 0.0,
                                  max: 2.0,
                                  divisions: 20,
                                  label: temp.toStringAsFixed(1),
                                  onChanged: (v) =>
                                      chatCtrl.updateTemperature(v),
                                ),
                              ),
                            ),
                            Container(
                              width: 46,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              decoration: BoxDecoration(
                                color: context.bgPanel,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: context.borderFaint),
                              ),
                              child: Text(
                                temp.toStringAsFixed(1),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  fontFamily: 'monospace',
                                  color: context.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),

                  const SizedBox(height: 28),

                  // ── Hardware Configuration ────────────────────
                  _sectionHeader(context, 'Hardware Configuration'),
                  const SizedBox(height: 10),
                  _HardwareSettingsCard(storage: storage),
                  const SizedBox(height: 14),
                  _EdgeEngineSettingsCard(storage: storage),

                  const SizedBox(height: 28),

                  // ── Local API Server ──────────────────────────
                  _sectionHeader(context, 'Local API Server'),
                  const SizedBox(height: 6),
                  Text(
                    'Expose the loaded model to OpenAI-compatible local clients.',
                    style: TextStyle(fontSize: 12, color: context.textD),
                  ),
                  const SizedBox(height: 10),
                  _LocalApiSettingsCard(apiServer: apiServer),

                  const SizedBox(height: 28),

                  // ── Storage ───────────────────────────────────
                  _sectionHeader(context, 'Storage'),
                  const SizedBox(height: 10),
                  _card(
                    context,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(
                            Icons.folder_outlined,
                            size: 20,
                            color: context.textM,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              modelManager.modelsDir,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: context.text,
                                fontFamily: 'monospace',
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(
                        Icons.cleaning_services_outlined,
                        size: 18,
                      ),
                      label: const Text(
                        'Clear Temporary Cache',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: () => Get.find<ModelController>().clearCache(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.text,
                        backgroundColor: context.bgCard,
                        side: BorderSide(color: context.border),
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 28),

                  // ── Debugging ─────────────────────────────────
                  _sectionHeader(context, 'Debugging'),
                  const SizedBox(height: 10),
                  _card(
                    context,
                    child: ListTile(
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: context.bgPanel,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: context.border),
                        ),
                        child: Icon(
                          Icons.article_outlined,
                          size: 18,
                          color: context.text,
                        ),
                      ),
                      title: Text(
                        'App Logs',
                        style: TextStyle(
                          color: context.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        'View logs, errors & copy redacted output',
                        style: TextStyle(color: context.textD, fontSize: 12),
                      ),
                      trailing: Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: context.textD,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      onTap: () => Get.toNamed(AppRoutes.logs),
                    ),
                  ),

                  const SizedBox(height: 28),

                  // ── Danger Zone ───────────────────────────────
                  _sectionHeader(context, 'Danger Zone'),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.delete_forever_outlined, size: 18),
                      label: const Text(
                        'Delete All Chats',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: () =>
                          _confirmDeleteAllChats(context, chatCtrl),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.redText,
                        backgroundColor: context.bgCard,
                        side: BorderSide(
                          color: AppColors.red.withValues(alpha: 0.45),
                        ),
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 32),

                  // ── About ─────────────────────────────────────
                  const _AppVersionFooter(),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _confirmClearPrompt(BuildContext context, ChatController chatCtrl) {
    final previous = chatCtrl.globalSystemPrompt.value;
    if (previous.isEmpty) return;

    Get.dialog(
      AlertDialog(
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          'Clear Global Prompt?',
          style: TextStyle(color: context.text),
        ),
        content: Text(
          'New chats will start with an empty system prompt.',
          style: TextStyle(color: context.textM, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('Cancel', style: TextStyle(color: context.textM)),
          ),
          ElevatedButton(
            onPressed: () {
              chatCtrl.clearGlobalSystemPrompt();
              Get.back();
              Get.snackbar(
                'Prompt Cleared',
                'Global system prompt removed.',
                snackPosition: SnackPosition.BOTTOM,
                duration: const Duration(seconds: 5),
                mainButton: TextButton(
                  onPressed: () {
                    chatCtrl.setGlobalSystemPrompt(previous);
                    if (Get.isSnackbarOpen) Get.back();
                  },
                  child: const Text('Undo'),
                ),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.redButtonFill,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAllChats(BuildContext context, ChatController chatCtrl) {
    Get.dialog(
      AlertDialog(
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          'Delete All Chats?',
          style: TextStyle(color: context.text),
        ),
        content: Text(
          'This cannot be undone.',
          style: TextStyle(color: context.textM),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('Cancel', style: TextStyle(color: context.textM)),
          ),
          ElevatedButton(
            onPressed: () async {
              await chatCtrl.deleteAllChats();
              Get.back();
              Get.snackbar(
                'Done',
                'All chats permanently deleted.',
                snackPosition: SnackPosition.BOTTOM,
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.redButtonFill,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Delete All'),
          ),
        ],
      ),
    );
  }

  static Widget _sectionHeader(BuildContext context, String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: context.textM,
        letterSpacing: 0.7,
      ),
    );
  }

  static Widget _card(BuildContext context, {required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: context.bgCard,
        border: Border.all(color: context.border),
        borderRadius: BorderRadius.circular(16),
        boxShadow: context.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: child,
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Speed & Performance Profile Card
// ═════════════════════════════════════════════════════════════════════════════

class _SpeedProfileCard extends StatelessWidget {
  final LlmService llm;
  const _SpeedProfileCard({required this.llm});

  @override
  Widget build(BuildContext context) {
    return _SettingsBody._card(
      context,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Obx(() {
          final current = llm.activeSpeedProfile.value;
          final loading = llm.isLoadingModel.value;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 19, color: context.text),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Inference Speed Preset',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 2x2 Grid of profile cards
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final profile in SpeedProfile.values)
                    _profileTile(context, profile, profile == current, loading),
                ],
              ),

              const SizedBox(height: 14),
              Divider(height: 1, color: context.borderFaint),
              const SizedBox(height: 12),

              // Honest active optimization badges
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _optBadge(context, 'KV Prefix Reuse', enabled: true),
                  _optBadge(
                    context,
                    current.streamBatchTokenThreshold == 1
                        ? 'Instant Token Stream (1-tok)'
                        : 'Stream Batch (${current.streamBatchTokenThreshold}-tok)',
                    enabled: true,
                  ),
                  _optBadge(context, 'Auto Prefill Threads', enabled: true),
                  _optBadge(
                    context,
                    current == SpeedProfile.edge
                        ? 'Compact Context (Edge)'
                        : 'Batch ${current.defaultBatchSize}/${current.defaultMicroBatchSize}',
                    enabled: true,
                  ),
                  if (current.minP > 0)
                    _optBadge(context, 'Min-P ${current.minP}', enabled: true),
                  _optBadge(context, 'Flash Attention', enabled: false),
                  _optBadge(context, 'KV q8_0 Quant', enabled: false),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Note: Flash Attention and KV cache q8_0 quantization are disabled inside llamadart 0.6.10. '
                'Changes to sampling/streaming apply immediately; batch/context changes apply on next model reload.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.textD,
                  height: 1.4,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _profileTile(
    BuildContext context,
    SpeedProfile profile,
    bool selected,
    bool disabled,
  ) {
    return LayoutBuilder(
      builder: (context, _) {
        final screenW = MediaQuery.of(context).size.width;
        final tileW = screenW >= 560 ? 320.0 : double.infinity;
        return ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: screenW >= 560 ? 150 : double.infinity,
            maxWidth: tileW,
          ),
          child: Material(
            color: selected ? context.bgPanel : context.bg,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: disabled
                  ? null
                  : () {
                      llm.setSpeedProfile(profile);
                    },
              borderRadius: BorderRadius.circular(12),
              child: Opacity(
                opacity: disabled ? 0.55 : 1.0,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected ? context.text : context.border,
                      width: selected ? 1.4 : 1.0,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.displayName,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: context.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              profile.description,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.textM,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: context.text,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _optBadge(
    BuildContext context,
    String label, {
    required bool enabled,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: enabled
            ? AppColors.green.withValues(alpha: 0.10)
            : context.bgPanel,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: enabled
              ? AppColors.green.withValues(alpha: 0.28)
              : context.borderFaint,
        ),
      ),
      child: Text(
        enabled ? '✓ $label' : '— $label (n/a)',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: enabled ? context.greenText : context.textD,
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Appearance & Personality Card (Theme, Face Pack, Thinking Animation)
// ═════════════════════════════════════════════════════════════════════════════

class _AppearancePersonalityCard extends StatelessWidget {
  final ThemeController themeCtrl;
  const _AppearancePersonalityCard({required this.themeCtrl});

  static const _facePackOptions = <(OwnMindFacePack, String, String)>[
    (OwnMindFacePack.capsule, 'Capsule', 'Pill robot eyes'),
    (OwnMindFacePack.minimal, 'Minimal', 'Kawaii dot-eyes'),
    (OwnMindFacePack.mixed, 'Mixed', 'Alternates both'),
  ];

  static const _thinkingOptions = <(OwnMindThinkingStyle, String)>[
    (OwnMindThinkingStyle.latitudeOrb, 'Latitude Orb'),
    (OwnMindThinkingStyle.sineBars, 'Sine Bars'),
    (OwnMindThinkingStyle.matrixSweep, 'Matrix Sweep'),
    (OwnMindThinkingStyle.orbitPulse, 'Orbit Pulse'),
  ];

  @override
  Widget build(BuildContext context) {
    return _SettingsBody._card(
      context,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Obx(() {
          final isDark = themeCtrl.isDarkMode;
          final currentMode = themeCtrl.indicatorMode.value;
          final currentPack = themeCtrl.facePack.value;
          final currentStyle = themeCtrl.thinkingStyle.value;
          final isFaceMode = currentMode == OwnMindIndicatorMode.face;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Theme Light/Dark segmented switch
              Text(
                'Theme',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: context.text,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: context.bgPanel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.border),
                ),
                child: Row(
                  children: [
                    _themeOption(
                      context,
                      label: 'Light',
                      icon: Icons.light_mode_rounded,
                      selected: !isDark,
                      onTap: () => themeCtrl.setDarkMode(false),
                    ),
                    _themeOption(
                      context,
                      label: 'Dark',
                      icon: Icons.dark_mode_rounded,
                      selected: isDark,
                      onTap: () => themeCtrl.setDarkMode(true),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),
              Divider(height: 1, color: context.borderFaint),
              const SizedBox(height: 16),

              // Exclusive Thinking Indicator selector: Face OR Orb
              Text(
                'Thinking Indicator',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: context.text,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Choose either the animated Face or the geometric Orb — only one appears at a time.',
                style: TextStyle(fontSize: 12, color: context.textD),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: context.bgPanel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.border),
                ),
                child: Row(
                  children: [
                    _indicatorModeOption(
                      context,
                      label: 'Face',
                      selected: isFaceMode,
                      preview: OwnMindFace(
                        size: 16,
                        mood: OwnMindFaceMood.happy,
                        pack: currentPack,
                        color: isFaceMode ? context.text : context.textM,
                        backgroundColor: context.bgCard,
                      ),
                      onTap: () =>
                          themeCtrl.setIndicatorMode(OwnMindIndicatorMode.face),
                    ),
                    _indicatorModeOption(
                      context,
                      label: 'Orb',
                      selected: !isFaceMode,
                      preview: OwnMindOrbitIcon(
                        style: currentStyle,
                        size: 18,
                        color: !isFaceMode ? context.text : context.textM,
                      ),
                      onTap: () =>
                          themeCtrl.setIndicatorMode(OwnMindIndicatorMode.orb),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Conditional sub-picker for the active mode only
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: isFaceMode
                      ? Column(
                          key: const ValueKey('face_picker'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Face Style',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: context.text,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                for (final opt in _facePackOptions) ...[
                                  Expanded(
                                    child: Semantics(
                                      selected: currentPack == opt.$1,
                                      button: true,
                                      label: '${opt.$2} face style',
                                      child: Material(
                                        color: currentPack == opt.$1
                                            ? context.bgPanel
                                            : context.bg,
                                        borderRadius: BorderRadius.circular(14),
                                        child: InkWell(
                                          onTap: () =>
                                              themeCtrl.setFacePack(opt.$1),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 12,
                                              horizontal: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: currentPack == opt.$1
                                                    ? context.text
                                                    : context.border,
                                                width: currentPack == opt.$1
                                                    ? 1.4
                                                    : 1.0,
                                              ),
                                            ),
                                            child: Column(
                                              children: [
                                                SizedBox(
                                                  height: 32,
                                                  child: Center(
                                                    child: OwnMindFace(
                                                      size: 24,
                                                      mood:
                                                          OwnMindFaceMood.happy,
                                                      pack: opt.$1,
                                                      color: context.text,
                                                      backgroundColor:
                                                          context.bgCard,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(height: 6),
                                                Text(
                                                  opt.$2,
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight:
                                                        currentPack == opt.$1
                                                            ? FontWeight.w700
                                                            : FontWeight.w500,
                                                    color: context.text,
                                                  ),
                                                ),
                                                const SizedBox(height: 1),
                                                Text(
                                                  opt.$3,
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    color: context.textD,
                                                  ),
                                                  textAlign: TextAlign.center,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (opt != _facePackOptions.last)
                                    const SizedBox(width: 8),
                                ],
                              ],
                            ),
                          ],
                        )
                      : Column(
                          key: const ValueKey('orb_picker'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Orb Animation',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: context.text,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final opt in _thinkingOptions)
                                  Semantics(
                                    selected: currentStyle == opt.$1,
                                    button: true,
                                    label: '${opt.$2} orb animation',
                                    child: Material(
                                      color: currentStyle == opt.$1
                                          ? context.bgPanel
                                          : context.bg,
                                      borderRadius: BorderRadius.circular(12),
                                      child: InkWell(
                                        onTap: () => themeCtrl
                                            .setThinkingStyle(opt.$1),
                                        borderRadius: BorderRadius.circular(12),
                                        child: Container(
                                          constraints: const BoxConstraints(
                                            minHeight: 44,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 10,
                                          ),
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border.all(
                                              color: currentStyle == opt.$1
                                                  ? context.text
                                                  : context.border,
                                              width: currentStyle == opt.$1
                                                  ? 1.4
                                                  : 1.0,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              OwnMindOrbitIcon(
                                                style: opt.$1,
                                                size: 22,
                                                color: context.text,
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                opt.$2,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight:
                                                      currentStyle == opt.$1
                                                          ? FontWeight.w600
                                                          : FontWeight.w500,
                                                  color: context.text,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                ),
              ),

              const SizedBox(height: 14),

              // Live exclusive preview strip
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: context.bgPanel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.borderFaint),
                ),
                child: Row(
                  children: [
                    Text(
                      'PREVIEW',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: context.textD,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: OwnMindThinkingIndicator(
                        label: 'Thinking…',
                        mode: currentMode,
                        style: currentStyle,
                        facePack: currentPack,
                        mood: OwnMindFaceMood.thinking,
                        size: 24,
                        color: context.text,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _indicatorModeOption(
    BuildContext context, {
    required String label,
    required Widget preview,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        label: '$label thinking indicator',
        child: Material(
          color: selected ? context.bgCard : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          elevation: selected && !context.isDark ? 0.5 : 0,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: selected ? Border.all(color: context.border) : null,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 28,
                    height: 20,
                    child: Center(child: preview),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? context.text : context.textM,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _themeOption(
    BuildContext context, {
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: Material(
        color: selected ? context.bgCard : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: selected ? Border.all(color: context.border) : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? context.text : context.textM,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? context.text : context.textM,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Refreshes Android battery optimization status whenever the app resumes
/// from system settings (works correctly inside an IndexedStack).
class _BatteryOptimizationCard extends StatefulWidget {
  const _BatteryOptimizationCard();

  @override
  State<_BatteryOptimizationCard> createState() =>
      _BatteryOptimizationCardState();
}

class _BatteryOptimizationCardState extends State<_BatteryOptimizationCard>
    with WidgetsBindingObserver {
  bool? _disabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    try {
      final value = await BackgroundOptimizerService.isOptimizationDisabled();
      if (mounted) {
        setState(() => _disabled = value);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _disabled ?? false;
    return _SettingsBody._card(
      context,
      child: ListTile(
        title: Text(
          'Battery Optimization',
          style: TextStyle(
            color: context.text,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          disabled
              ? 'Unrestricted — safe for background downloads & API'
              : 'Disable to prevent background killing',
          style: TextStyle(color: context.textD, fontSize: 12),
        ),
        trailing: disabled
            ? Icon(
                Icons.check_circle_rounded,
                color: context.greenText,
                size: 20,
              )
            : Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: context.orangeText,
              ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        onTap: () async {
          await BackgroundOptimizerService.openBatterySettings();
          await _refresh();
        },
      ),
    );
  }
}

/// Caches PackageInfo once in initState() instead of calling it every build().
class _AppVersionFooter extends StatefulWidget {
  const _AppVersionFooter();

  @override
  State<_AppVersionFooter> createState() => _AppVersionFooterState();
}

class _AppVersionFooterState extends State<_AppVersionFooter> {
  String _versionLabel = 'OwnMind';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) {
        setState(() {
          _versionLabel = 'OwnMind v${info.version} (${info.buildNumber})';
        });
      }
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        children: [
          Text(
            _versionLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: context.textM,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Powered by llamadart 0.6.10 + llama.cpp',
            style: TextStyle(fontSize: 11.5, color: context.textD),
          ),
        ],
      ),
    );
  }
}

/// Dedicated Local API Server settings card with masked bearer token,
/// explicit port Save button, plaintext LAN warning, and honest error feedback.
class _LocalApiSettingsCard extends StatefulWidget {
  final LocalApiServerService apiServer;
  const _LocalApiSettingsCard({required this.apiServer});

  @override
  State<_LocalApiSettingsCard> createState() => _LocalApiSettingsCardState();
}

class _LocalApiSettingsCardState extends State<_LocalApiSettingsCard> {
  bool _revealToken = false;
  late final TextEditingController _portCtrl;
  int? _lastSyncedPort;

  @override
  void initState() {
    super.initState();
    final initial = widget.apiServer.port.value;
    _lastSyncedPort = initial;
    _portCtrl = TextEditingController(text: initial.toString());
  }

  @override
  void dispose() {
    _portCtrl.dispose();
    super.dispose();
  }

  Future<void> _savePort() async {
    final parsed = int.tryParse(_portCtrl.text.trim());
    if (parsed == null || parsed < 1024 || parsed > 65535) {
      Get.snackbar(
        'Invalid Port',
        'Choose a port from 1024 to 65535.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }

    final ok = await widget.apiServer.setPort(parsed);
    if (ok) {
      _lastSyncedPort = widget.apiServer.port.value;
      Get.snackbar(
        'Local API Updated',
        'Base URL is ${widget.apiServer.baseUrl}',
        snackPosition: SnackPosition.BOTTOM,
      );
    } else {
      final err = widget.apiServer.errorMessage.value;
      Get.snackbar(
        'Failed to Update Port',
        err.isNotEmpty ? err : 'Could not bind to port $parsed.',
        snackPosition: SnackPosition.BOTTOM,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final apiServer = widget.apiServer;

    return _SettingsBody._card(
      context,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Obx(() {
          final running = apiServer.isRunning.value;
          final starting = apiServer.isStarting.value;
          final ready = apiServer.hasLoadedModel;
          final busy = apiServer.isBusy;
          final portVal = apiServer.port.value;
          if (_lastSyncedPort != portVal &&
              _portCtrl.text != portVal.toString()) {
            _lastSyncedPort = portVal;
            _portCtrl.text = portVal.toString();
          }

          final statusText = starting
              ? 'Starting…'
              : running
                  ? ready
                      ? busy
                          ? 'Busy'
                          : 'Running'
                      : 'No model loaded'
                  : 'Stopped';
          final statusBase = running && ready
              ? AppColors.green
              : (running || starting)
                  ? AppColors.orange
                  : context.textD;
          final statusFg = running && ready
              ? context.greenText
              : (running || starting)
                  ? context.orangeText
                  : context.textM;

          final token = apiServer.authToken.value;
          final maskedToken = token.isEmpty
              ? '(generated on start)'
              : _revealToken
                  ? token
                  : '${token.substring(0, token.length > 6 ? 6 : 2)}${'•' * 16}';

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                title: Text(
                  'Local API server',
                  style: TextStyle(
                    color: context.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                subtitle: Text(
                  running
                      ? 'OpenAI-compatible endpoint active'
                      : 'Enable to serve OpenAI-compatible requests',
                  style: TextStyle(color: context.textD, fontSize: 12),
                ),
                secondary: Icon(
                  Icons.api_rounded,
                  color: running ? context.text : context.textM,
                ),
                value: running,
                onChanged: starting
                    ? null
                    : (enabled) async {
                        if (enabled) {
                          final ok = await apiServer.start();
                          if (!ok) {
                            final err = apiServer.errorMessage.value;
                            Get.snackbar(
                              'Local API Error',
                              err.isNotEmpty
                                  ? err
                                  : 'Could not start Local API server.',
                              snackPosition: SnackPosition.BOTTOM,
                            );
                          }
                        } else {
                          await apiServer.stop();
                        }
                      },
                activeThumbColor: context.onPrimaryFill,
                activeTrackColor: context.primaryFill,
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: statusBase.withValues(alpha: 0.14),
                      border: Border.all(
                        color: statusBase.withValues(alpha: 0.35),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      statusText,
                      style: TextStyle(
                        color: statusFg,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SelectableText(
                      apiServer.baseUrl,
                      style: TextStyle(
                        color: context.text,
                        fontSize: 12.5,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy base URL',
                    icon: Icon(
                      Icons.copy_rounded,
                      size: 16,
                      color: context.textM,
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: apiServer.baseUrl));
                      Get.snackbar(
                        'Copied',
                        'Base URL copied.',
                        snackPosition: SnackPosition.BOTTOM,
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                title: Text(
                  'Allow External Connections',
                  style: TextStyle(color: context.text, fontSize: 14),
                ),
                subtitle: Text(
                  'Listen on 0.0.0.0 (LAN) instead of 127.0.0.1',
                  style: TextStyle(color: context.textD, fontSize: 12),
                ),
                value: apiServer.allInterfaces.value,
                onChanged: starting
                    ? null
                    : (enabled) async {
                        final ok = await apiServer.setAllInterfaces(enabled);
                        if (!ok) {
                          final err = apiServer.errorMessage.value;
                          Get.snackbar(
                            'Settings Error',
                            err.isNotEmpty
                                ? err
                                : 'Could not update network interface binding.',
                            snackPosition: SnackPosition.BOTTOM,
                          );
                        }
                      },
                activeThumbColor: AppColors.onOrange,
                activeTrackColor: AppColors.orange,
                contentPadding: EdgeInsets.zero,
              ),
              if (apiServer.allInterfaces.value)
                Container(
                  margin: const EdgeInsets.only(top: 4, bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.orange.withValues(alpha: 0.1),
                    border: Border.all(
                      color: AppColors.orange.withValues(alpha: 0.35),
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: context.orangeText,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Plaintext HTTP warning: external LAN mode binds 0.0.0.0 without TLS. Your Bearer token, prompts, and replies travel unencrypted on the local network. Use only on trusted networks or behind a TLS proxy/VPN.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.text,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              SwitchListTile(
                title: Text(
                  'Require API Key (Bearer Auth)',
                  style: TextStyle(color: context.text, fontSize: 14),
                ),
                subtitle: Text(
                  apiServer.allInterfaces.value
                      ? 'Mandatory while external access is enabled'
                      : 'Protect localhost requests with a token',
                  style: TextStyle(color: context.textD, fontSize: 12),
                ),
                value: apiServer.isAuthRequired,
                onChanged: apiServer.allInterfaces.value
                    ? null
                    : (enabled) => apiServer.setAuthEnabled(enabled),
                activeThumbColor: context.onPrimaryFill,
                activeTrackColor: context.primaryFill,
                contentPadding: EdgeInsets.zero,
              ),
              if (apiServer.isAuthRequired)
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        maskedToken,
                        style: TextStyle(
                          color: context.textM,
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip:
                          _revealToken ? 'Hide API token' : 'Reveal API token',
                      icon: Icon(
                        _revealToken
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        size: 18,
                        color: context.textM,
                      ),
                      onPressed: () =>
                          setState(() => _revealToken = !_revealToken),
                    ),
                    IconButton(
                      tooltip: 'Copy API token',
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 16,
                        color: context.textM,
                      ),
                      onPressed: token.isEmpty
                          ? null
                          : () {
                              Clipboard.setData(ClipboardData(text: token));
                              Get.snackbar(
                                'Copied',
                                'API token copied.',
                                snackPosition: SnackPosition.BOTTOM,
                              );
                            },
                    ),
                    IconButton(
                      tooltip: 'Regenerate API token',
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 16,
                        color: context.textM,
                      ),
                      onPressed: () {
                        apiServer.regenerateAuthToken();
                        Get.snackbar(
                          'Token Rotated',
                          'Previous API token is now invalid.',
                          snackPosition: SnackPosition.BOTTOM,
                        );
                      },
                    ),
                  ],
                ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      style: TextStyle(color: context.text, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Port (1024–65535)',
                        helperText: apiServer.isAuthRequired
                            ? 'Send Authorization: Bearer <token> header.'
                            : 'Loopback only (127.0.0.1). Auth optional.',
                        labelStyle: TextStyle(color: context.textM),
                        helperStyle: TextStyle(
                          color: context.textD,
                          fontSize: 11,
                        ),
                        filled: true,
                        fillColor: context.bgPanel,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: context.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: context.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: context.text, width: 1.2),
                        ),
                      ),
                      onFieldSubmitted: (_) => _savePort(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: starting ? null : _savePort,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.primaryFill,
                      foregroundColor: context.onPrimaryFill,
                      minimumSize: const Size(72, 48),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Save'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => Get.toNamed(AppRoutes.apiEndpoints),
                  icon: const Icon(Icons.api_rounded, size: 18),
                  label: const Text('Sample Endpoints & Testing'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.text,
                    side: BorderSide(color: context.border),
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              if (apiServer.errorMessage.value.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  apiServer.errorMessage.value,
                  style: TextStyle(color: context.redText, fontSize: 12),
                ),
              ],
            ],
          );
        }),
      ),
    );
  }
}

class _HardwareSettingsCard extends StatefulWidget {
  final ChatStorageService storage;
  const _HardwareSettingsCard({required this.storage});

  @override
  State<_HardwareSettingsCard> createState() => _HardwareSettingsCardState();
}

class _HardwareSettingsCardState extends State<_HardwareSettingsCard> {
  late String _backend;
  late double _gpuLayers;
  bool _showManual = false;

  static Map<String, dynamic> _detectBestConfig() {
    if (!Platform.isAndroid && !Platform.isIOS) {
      return {
        'backend': 'cpu',
        'gpuLayers': 0,
        'reason': 'CPU mode — most compatible and reliable default on desktop.',
      };
    }

    final cores = Platform.numberOfProcessors;
    return {
      'backend': 'cpu',
      'gpuLayers': 0,
      'reason':
          'CPU mode — recommended safe default on mobile ($cores cores detected). '
              'GPU backends (Vulkan/OpenCL) are experimental and can hang or fall back on some drivers.',
    };
  }

  @override
  void initState() {
    super.initState();
    _backend = widget.storage.backendType;
    _gpuLayers = widget.storage.gpuLayers.toDouble().clamp(0, 99);
  }

  void _applyAutoConfig() {
    final config = _detectBestConfig();
    setState(() {
      _backend = config['backend'] as String;
      _gpuLayers = (config['gpuLayers'] as int).toDouble().clamp(0, 99);
    });
    widget.storage.backendType = _backend;
    widget.storage.gpuLayers = _gpuLayers.toInt();
    Get.snackbar(
      'Recommended Config Applied',
      config['reason'] as String,
      snackPosition: SnackPosition.BOTTOM,
      duration: const Duration(seconds: 3),
    );
  }

  void _saveBackend(String val) {
    setState(() {
      _backend = val;
      if (val == 'cpu') {
        _gpuLayers = 0;
        widget.storage.gpuLayers = 0;
      } else if (_gpuLayers == 0) {
        _gpuLayers = 33;
        widget.storage.gpuLayers = 33;
      }
    });
    widget.storage.backendType = val;
  }

  void _saveGpuLayers(double val) {
    final clamped = val.clamp(0.0, 99.0);
    setState(() => _gpuLayers = clamped);
    widget.storage.gpuLayers = clamped.toInt();
  }

  String get _currentConfigLabel {
    switch (_backend) {
      case 'vulkan':
        return 'GPU (Vulkan, experimental) · ${_gpuLayers.toInt()} layers';
      case 'opencl':
        return 'GPU (OpenCL, experimental) · ${_gpuLayers.toInt()} layers';
      default:
        return 'CPU Only (Recommended)';
    }
  }

  @override
  Widget build(BuildContext context) {
    final autoConfig = _detectBestConfig();
    final isGpu = _backend == 'vulkan' || _backend == 'opencl';
    final llm = Get.find<LlmService>();
    final modelCtrl = Get.find<ModelController>();

    return Container(
      decoration: BoxDecoration(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isGpu
              ? AppColors.orange.withValues(alpha: 0.45)
              : context.border,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 18, color: context.text),
              const SizedBox(width: 8),
              Text(
                'Compute Device',
                style: TextStyle(
                  color: context.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Current: $_currentConfigLabel',
            style: TextStyle(color: context.textM, fontSize: 12),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _applyAutoConfig,
              icon: const Icon(Icons.tune_rounded, size: 16),
              label: const Text('Apply Recommended Settings (CPU)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: context.primaryFill,
                foregroundColor: context.onPrimaryFill,
                elevation: 0,
                minimumSize: const Size(0, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: context.bgPanel,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 14, color: context.textM),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    autoConfig['reason'] as String,
                    style: TextStyle(color: context.textM, fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: () => setState(() => _showManual = !_showManual),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(
                    _showManual ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: context.textM,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Manual Override (Advanced)',
                    style: TextStyle(
                      color: context.textM,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_showManual) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                _buildBackendButton('CPU', 'cpu'),
                const SizedBox(width: 8),
                _buildBackendButton('Vulkan*', 'vulkan'),
                const SizedBox(width: 8),
                _buildBackendButton('OpenCL*', 'opencl'),
              ],
            ),
            if (isGpu) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.orange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.orange.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: context.orangeText,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '*Experimental: ${_backend.toUpperCase()} kernel/shader compilation can stall 30–180s or fail on Mali, Exynos, Tensor, and PowerVR GPUs. Switch back to CPU if loading hangs or crashes.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.text,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'GPU Layers',
                    style: TextStyle(color: context.text, fontSize: 13.5),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: context.bgPanel,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _gpuLayers.toInt().toString(),
                    style: TextStyle(
                      color: context.text,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: context.primaryFill,
                inactiveTrackColor: context.border,
                thumbColor: context.primaryFill,
                overlayColor: context.primaryFill.withValues(alpha: 0.14),
              ),
              child: Slider(
                value: _gpuLayers.clamp(0, 99),
                min: 0,
                max: 99,
                divisions: 99,
                onChanged: _backend == 'cpu' ? null : _saveGpuLayers,
              ),
            ),
            Text(
              'Reload the active model after changing backend or GPU layers.',
              style: TextStyle(color: context.textD, fontSize: 11.5),
            ),
          ],
          Obx(() {
            if (!llm.isLoaded.value || llm.isLoadingModel.value) {
              return const SizedBox.shrink();
            }
            final stats = llm.runtimeStats.value;
            final loadedBackend = stats.backendName.toLowerCase();
            final backendMismatch = _backend == 'cpu'
                ? loadedBackend != 'cpu' && !loadedBackend.contains('cpu')
                : !loadedBackend.contains(_backend);
            final layersMismatch = _backend != 'cpu' &&
                stats.resolvedGpuLayers != _gpuLayers.toInt();
            if (!backendMismatch && !layersMismatch) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    final fname = llm.loadedModelFilename;
                    if (fname.isNotEmpty) {
                      modelCtrl.loadModel(fname);
                    }
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Reload Model to Apply Changes'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.orange,
                    foregroundColor: AppColors.onOrange,
                    elevation: 0,
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildBackendButton(String label, String value) {
    final selected = _backend == value;
    final fill = value == 'cpu' ? context.primaryFill : AppColors.orange;
    final fg = value == 'cpu' ? context.onPrimaryFill : AppColors.onOrange;
    return Expanded(
      child: InkWell(
        onTap: () => _saveBackend(value),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? fill : context.bgPanel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? fill : context.border,
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: selected ? fg : context.text,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

class _GlobalSystemPromptField extends StatefulWidget {
  final ChatController chatCtrl;
  const _GlobalSystemPromptField({required this.chatCtrl});

  @override
  State<_GlobalSystemPromptField> createState() =>
      _GlobalSystemPromptFieldState();
}

class _GlobalSystemPromptFieldState extends State<_GlobalSystemPromptField> {
  late final TextEditingController _controller;
  late final Worker _worker;
  bool _showSaved = false;

  @override
  void initState() {
    super.initState();
    _controller =
        TextEditingController(text: widget.chatCtrl.globalSystemPrompt.value);
    _worker = ever(widget.chatCtrl.globalSystemPrompt, (String value) {
      if (_controller.text != value) {
        _controller.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        );
      }
    });
  }

  @override
  void dispose() {
    _worker.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        TextField(
          controller: _controller,
          maxLines: 4,
          style: TextStyle(fontSize: 13.5, color: context.text, height: 1.5),
          decoration: InputDecoration(
            hintText: 'e.g. You are a helpful assistant...',
            hintStyle: TextStyle(color: context.textD),
            filled: true,
            fillColor: context.bgCard,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: context.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: context.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: context.text, width: 1.2),
            ),
          ),
          onChanged: (v) {
            widget.chatCtrl.setGlobalSystemPrompt(v);
            if (!_showSaved) {
              setState(() => _showSaved = true);
            }
          },
        ),
        if (_showSaved)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Saved automatically',
              style: TextStyle(fontSize: 11.5, color: context.greenText),
            ),
          ),
      ],
    );
  }
}

class _EdgeEngineSettingsCard extends StatefulWidget {
  final ChatStorageService storage;
  const _EdgeEngineSettingsCard({required this.storage});

  @override
  State<_EdgeEngineSettingsCard> createState() =>
      _EdgeEngineSettingsCardState();
}

class _EdgeEngineSettingsCardState extends State<_EdgeEngineSettingsCard> {
  late EngineType _engineType;
  late int _standardCtx;
  late int _edgeCtx;
  late int _edgeThreads;
  late int _edgeBatch;
  late int _edgeMicroBatch;

  @override
  void initState() {
    super.initState();
    _engineType = widget.storage.engineType;
    _standardCtx = widget.storage.contextSize;
    _edgeCtx = widget.storage.edgeContextSize;
    _edgeThreads = widget.storage.edgeThreads;
    _edgeBatch = widget.storage.edgeBatchSize;
    _edgeMicroBatch = widget.storage.edgeMicroBatchSize;
  }

  void _setEngine(EngineType next) {
    final llm = Get.find<LlmService>();
    if (llm.isLoadingModel.value) {
      Get.snackbar(
        'Model Loading',
        'Wait for or cancel the current model load before switching engines.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }

    setState(() => _engineType = next);
    llm.setEngineType(next);
    Get.snackbar(
      'Engine Selected',
      'Reload your model to apply ${next.displayName}.',
      snackPosition: SnackPosition.BOTTOM,
      duration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final llm = Get.find<LlmService>();
    final modelCtrl = Get.find<ModelController>();

    return Obx(() {
      final liveEngine = llm.activeEngineType.value;
      final effectiveEngine = llm.isLoadingModel.value ? _engineType : liveEngine;
      if (_engineType != effectiveEngine && !llm.isLoadingModel.value) {
        _engineType = effectiveEngine;
      }
      final isEdge = _engineType == EngineType.edge;
      final loading = llm.isLoadingModel.value;
      final caps = llm.engineCapabilities.value;
      final stats = llm.runtimeStats.value;
      final insp = llm.lastInspection.value;
      final loadedMismatch = llm.isLoaded.value &&
          !loading &&
          (stats.engineType != _engineType ||
              (isEdge && stats.contextSize != _edgeCtx) ||
              (!isEdge && stats.contextSize != _standardCtx));

      final metricParts = <String>[];
      if (stats.loadMs > 0) {
        metricParts.add('Load: ${stats.loadMs.toStringAsFixed(0)} ms');
      }
      if (stats.lastTtftMs > 0) {
        metricParts.add('TTFT: ${stats.lastTtftMs.toStringAsFixed(0)} ms');
      }
      final genTps = stats.nativeEvalTokensPerSecond > 0
          ? stats.nativeEvalTokensPerSecond
          : stats.lastTokensPerSecond;
      if (genTps > 0) {
        metricParts.add('Gen: ${genTps.toStringAsFixed(1)} t/s');
      }

      return Container(
        decoration: BoxDecoration(
          color: context.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isEdge
                ? AppColors.orange.withValues(alpha: 0.45)
                : context.border,
          ),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.memory_rounded,
                  size: 18,
                  color: isEdge ? context.orangeText : context.text,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Inference Engine',
                    style: TextStyle(
                      color: context.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (isEdge)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.orange.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'LOW-RAM',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: context.orangeText,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _engineChip('Standard Engine', EngineType.standard, loading),
                const SizedBox(width: 8),
                _engineChip('Edge (Low-RAM)', EngineType.edge, loading),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              isEdge
                  ? 'Memory-safe profile over ${caps.runtimeName} (OS mmap, CPU-only guard, smaller ctx/batch/ubatch, conservative threads).'
                  : 'Balanced default profile over ${caps.runtimeName} (OS mmap).',
              style: TextStyle(fontSize: 11.5, color: context.textM, height: 1.4),
            ),
            const SizedBox(height: 14),
            if (!isEdge)
              _sliderRow(
                label: 'Context Size',
                valueText: '$_standardCtx tokens',
                value: _standardCtx.toDouble().clamp(512, 8192),
                min: 512,
                max: 8192,
                divisions: 15,
                activeColor: context.primaryFill,
                onChanged: (v) {
                  final val = (v / 512).round() * 512;
                  setState(() => _standardCtx = val);
                  widget.storage.contextSize = val;
                },
              )
            else ...[
              _sliderRow(
                label: 'Edge Context Size',
                valueText: '$_edgeCtx tokens',
                value: _edgeCtx.toDouble().clamp(256, 2048),
                min: 256,
                max: 2048,
                divisions: 7,
                activeColor: AppColors.orange,
                onChanged: (v) {
                  final val = (v / 256).round() * 256;
                  setState(() => _edgeCtx = val);
                  widget.storage.edgeContextSize = val;
                },
              ),
              _sliderRow(
                label: 'Edge Threads',
                valueText: '$_edgeThreads',
                value: _edgeThreads.toDouble().clamp(1, 8),
                min: 1,
                max: 8,
                divisions: 7,
                activeColor: AppColors.orange,
                onChanged: (v) {
                  final val = v.round();
                  setState(() => _edgeThreads = val);
                  widget.storage.edgeThreads = val;
                },
              ),
              _sliderRow(
                label: 'Edge Batch Size',
                valueText: '$_edgeBatch',
                value: _edgeBatch.toDouble().clamp(32, 512),
                min: 32,
                max: 512,
                divisions: 15,
                activeColor: AppColors.orange,
                onChanged: (v) {
                  final val = (v / 32).round() * 32;
                  setState(() => _edgeBatch = val);
                  widget.storage.edgeBatchSize = val;
                },
              ),
              _sliderRow(
                label: 'Edge Micro-Batch (ubatch)',
                valueText: '$_edgeMicroBatch',
                value: _edgeMicroBatch.toDouble().clamp(16, 128),
                min: 16,
                max: 128,
                divisions: 7,
                activeColor: AppColors.orange,
                onChanged: (v) {
                  final val = (v / 16).round() * 16;
                  setState(() => _edgeMicroBatch = val);
                  widget.storage.edgeMicroBatchSize = val;
                },
              ),
            ],
            const SizedBox(height: 12),
            Divider(height: 1, color: context.borderFaint),
            const SizedBox(height: 10),
            Text(
              'Active Runtime (${caps.runtimeName})',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: context.textM,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (caps.memoryMappedWeights) _capBadge(context, 'OS mmap'),
                if (caps.moeMetadataDetection)
                  _capBadge(context, 'GGUF MoE Detect'),
                if (caps.cpuOnlyOffloadGuard)
                  _capBadge(context, 'CPU-Only Guard'),
                if (caps.conservativeEdgeTuning)
                  _capBadge(context, 'Low-RAM Tuning'),
              ],
            ),
            if (insp != null) ...[
              const SizedBox(height: 10),
              Text(
                'Last Inspected: ${insp.compatibility.text} '
                '(${insp.architecture ?? 'unknown'}, '
                '${insp.quantizationLabel ?? 'n/a'}, '
                '${insp.isMoe ? 'MoE' : 'Dense'})',
                style: TextStyle(fontSize: 11.5, color: context.textM),
              ),
            ],
            if (llm.isLoaded.value) ...[
              const SizedBox(height: 8),
              Text(
                'Backend: ${stats.backendName} · GPU layers: ${stats.resolvedGpuLayers}'
                '${stats.usedCpuFallback ? ' (CPU fallback)' : ''}'
                '${metricParts.isNotEmpty ? '\n${metricParts.join(' · ')}' : ''}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                  color: context.text,
                  height: 1.4,
                ),
              ),
            ],
            if (loadedMismatch) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    final fname = llm.loadedModelFilename;
                    if (fname.isNotEmpty) {
                      modelCtrl.loadModel(fname, engineType: _engineType);
                    }
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Reload Model with New Settings'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.orange,
                    foregroundColor: AppColors.onOrange,
                    elevation: 0,
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    });
  }

  Widget _engineChip(String label, EngineType type, bool disabled) {
    final selected = _engineType == type;
    final fill = type == EngineType.edge ? AppColors.orange : context.primaryFill;
    final fg =
        type == EngineType.edge ? AppColors.onOrange : context.onPrimaryFill;
    return Expanded(
      child: InkWell(
        onTap: disabled ? null : () => _setEngine(type),
        borderRadius: BorderRadius.circular(10),
        child: Opacity(
          opacity: disabled ? 0.5 : 1.0,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(
              color: selected ? fill : context.bgPanel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? fill : context.border,
              ),
            ),
            child: Center(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: selected ? fg : context.text,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required Color activeColor,
    required ValueChanged<double> onChanged,
  }) {
    final safeValue = value.clamp(min, max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 12.5, color: context.text),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
                color: context.textM,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: activeColor,
            inactiveTrackColor: context.border,
            thumbColor: activeColor,
            overlayColor: activeColor.withValues(alpha: 0.14),
          ),
          child: Slider(
            value: safeValue,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  Widget _capBadge(BuildContext context, String label) {
    final greenInk = context.greenText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.green.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.green.withValues(alpha: 0.28)),
      ),
      child: Text(
        '✓ $label',
        style: TextStyle(
          fontSize: 10.5,
          color: greenInk,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
