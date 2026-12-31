import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../controllers/chat_controller.dart';
import '../controllers/model_controller.dart';
import '../controllers/theme_controller.dart';
import '../routes/app_routes.dart';
import '../services/inference/inference_engine.dart';
import '../services/llm_service.dart';
import '../theme/app_colors.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_sidebar.dart';
import '../widgets/ownmind_face.dart';
import '../widgets/ownmind_logo.dart';
import 'model_library_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _chatCtrl = Get.find<ChatController>();
  final _modelCtrl = Get.find<ModelController>();
  final _llm = Get.find<LlmService>();
  final _themeCtrl = Get.find<ThemeController>();
  final _msgController = TextEditingController();
  final _scrollController = ScrollController();
  final _inputFocusNode = FocusNode();

  bool _sidebarOpen = true;
  bool _autoScrollToBottom = true;
  bool _hasInputText = false;
  String? _lastRenderedChatId;
  Worker? _streamScrollWorker;
  int _lastJumpMs = 0;

  // Mobile bottom nav index: 0=Chat, 1=Models, 2=Settings
  int _mobileTabIndex = 0;
  int _modelsInitialTab = 0;

  final GlobalKey<ScaffoldState> _mobileScaffoldKey =
      GlobalKey<ScaffoldState>();

  static const _starterPrompts = <(String label, String prompt, IconData icon)>[
    ('Summarize', 'Summarize this clearly in 5 bullet points: ', Icons.notes_rounded),
    ('Write code', 'Write clean, well-commented code for: ', Icons.code_rounded),
    ('Brainstorm', 'Brainstorm 6 creative and practical ideas for: ', Icons.lightbulb_outline_rounded),
    ('Explain simply', 'Explain this simply like I am new to it: ', Icons.auto_stories_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleChatScroll);
    _msgController.addListener(_handleInputChanged);
    // Throttled jumpTo during streaming — never fights 200ms animateTo every 40ms.
    _streamScrollWorker = ever(_chatCtrl.streamingText, (_) {
      if (!_autoScrollToBottom) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastJumpMs < 80) return;
      _lastJumpMs = now;
      _jumpToBottom();
    });
  }

  @override
  void dispose() {
    _streamScrollWorker?.dispose();
    _msgController.removeListener(_handleInputChanged);
    _scrollController.removeListener(_handleChatScroll);
    _scrollController.dispose();
    _msgController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  String _timeGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  String _shortModelName(String? fname) {
    if (fname == null || fname.isEmpty) return 'Select model';
    final info = _modelCtrl.getModelInfo(fname);
    var name = info?.name ??
        fname.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');
    // Trim overly long parenthetical quantizations for tight pills
    if (name.length > 22) {
      name = '${name.substring(0, 21)}…';
    }
    return name;
  }

  void _handleInputChanged() {
    final hasText = _msgController.text.trim().isNotEmpty;
    if (hasText != _hasInputText) {
      setState(() => _hasInputText = hasText);
    }
  }

  void _handleChatScroll() {
    if (!_scrollController.hasClients) return;
    _autoScrollToBottom = _isNearBottom();
  }

  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final position = _scrollController.position;
    return position.maxScrollExtent - position.pixels <= 120;
  }

  void _jumpToBottom({bool force = false}) {
    if (!force && !_autoScrollToBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients && (force || _autoScrollToBottom)) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  void _send() {
    final text = _msgController.text.trim();
    if (text.isEmpty || !_llm.isLoaded.value || _chatCtrl.isGenerating.value) {
      return;
    }

    if (_chatCtrl.activeChat == null) {
      _chatCtrl.newChat();
    }

    _msgController.clear();
    _autoScrollToBottom = true;
    _chatCtrl.sendMessage(
      text,
      modelFilename: _modelCtrl.selectedModelFilename.value,
    );
    _jumpToBottom(force: true);
  }

  void _openModelsScreen({int tab = 0}) {
    final isDesktop = MediaQuery.of(context).size.width >= 768;
    if (isDesktop) {
      Get.to(() => ModelLibraryScreen(initialTab: tab));
    } else {
      setState(() {
        _modelsInitialTab = tab;
        _mobileTabIndex = 1;
      });
    }
  }

  KeyEventResult _handleInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      final isDesktopPlatform = !Platform.isAndroid && !Platform.isIOS;
      final shiftPressed = HardwareKeyboard.instance.isShiftPressed;
      if (isDesktopPlatform && !shiftPressed) {
        _send();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 768;

    return Stack(
      children: [
        if (isDesktop) _buildDesktopLayout() else _buildMobileLayout(),
        // ── Global model import overlay ──
        _buildImportOverlay(),
      ],
    );
  }

  Widget _topSquareButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.border),
              boxShadow: context.isDark
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.025),
                        blurRadius: 6,
                        offset: const Offset(0, 1),
                      ),
                    ],
            ),
            child: Icon(icon, size: 19, color: context.text),
          ),
        ),
      ),
    );
  }

  Widget _buildImportOverlay() {
    return Obx(() {
      if (!_modelCtrl.isImportingModel.value) return const SizedBox.shrink();

      final progress = _modelCtrl.importProgress.value;
      final percent = (progress * 100).clamp(0, 100).toInt();
      final msg = _modelCtrl.importStatusMsg.value;
      final filename = _modelCtrl.importFilename.value ?? 'Model';
      final sizeGb = _modelCtrl.importSizeGb.value;
      final showAndroidLargeHint =
          Platform.isAndroid && progress == 0 && sizeGb >= 5.0;

      final displayName = filename.toLowerCase().endsWith('.gguf')
          ? filename.substring(0, filename.length - 5)
          : filename;

      return PopScope(
        canPop: false,
        child: Material(
          color: Colors.transparent,
          child: Container(
            color: Colors.black.withValues(alpha: 0.50),
            child: Center(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Container(
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: context.bgCard,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: context.border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 36,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 78,
                          height: 78,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              SizedBox(
                                width: 78,
                                height: 78,
                                child: CircularProgressIndicator(
                                  value: progress <= 0
                                      ? null
                                      : progress.clamp(0.0, 1.0),
                                  strokeWidth: 4,
                                  backgroundColor: context.border,
                                  valueColor: AlwaysStoppedAnimation(
                                    context.primaryFill,
                                  ),
                                ),
                              ),
                              if (percent > 0)
                                Text(
                                  '$percent%',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    fontFamily: 'monospace',
                                    color: context.text,
                                  ),
                                )
                              else
                                OwnMindStatusIcon(
                                  mode: _themeCtrl.indicatorMode.value,
                                  style: _themeCtrl.thinkingStyle.value,
                                  size: 24,
                                  mood: OwnMindFaceMood.loading,
                                  facePack: _themeCtrl.facePack.value,
                                  color: context.text,
                                  backgroundColor: context.bgCard,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          displayName,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: context.text,
                          ),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          msg.isNotEmpty ? msg : 'Importing file…',
                          style: TextStyle(fontSize: 12.5, color: context.textM),
                          textAlign: TextAlign.center,
                        ),
                        if (showAndroidLargeHint) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Large models (5GB+) can take 30–50 seconds for Android to cache. Please wait.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.textD,
                              fontStyle: FontStyle.italic,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => _modelCtrl.cancelImport(),
                            icon: const Icon(Icons.close_rounded, size: 16),
                            label: const Text('Cancel'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: context.redText,
                              minimumSize: const Size(0, 44),
                              side: BorderSide(
                                color: AppColors.red.withValues(alpha: 0.4),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  /// Unified editorial loading & error banner shown on BOTH mobile and desktop.
  Widget _buildUnifiedLoadingBanner() {
    return Obx(() {
      if (_llm.isLoadingModel.value) {
        final stage = _llm.loadingStage.value;
        final msg = _llm.loadingStatusMsg.value;
        final elapsed = _llm.loadingElapsedSeconds.value;
        final isIndet = _llm.isLoadingIndeterminate.value;
        final progress = _llm.loadingProgress.value;
        final cpuFallback =
            _llm.usedCpuFallback.value || stage == LoadStage.fallingBackToCpu;
        final stalled =
            _llm.isLoadingStalled.value && !_modelCtrl.stallDismissed.value;
        final orangeInk = context.orangeText;
        final label =
            msg.isNotEmpty ? msg : ModelController.labelForStage(stage);
        final facePack = _themeCtrl.facePack.value;

        return Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.bgCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: stalled
                  ? AppColors.orange.withValues(alpha: 0.45)
                  : context.border,
            ),
            boxShadow: context.isDark
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  OwnMindStatusIcon(
                    mode: _themeCtrl.indicatorMode.value,
                    style: _themeCtrl.thinkingStyle.value,
                    size: 20,
                    mood: OwnMindFaceMood.loading,
                    facePack: facePack,
                    color: context.text,
                    backgroundColor: context.bgCard,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: context.text,
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: context.bgPanel,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: context.borderFaint),
                    ),
                    child: Text(
                      ModelController.formatElapsed(elapsed),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                        color: context.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: _modelCtrl.cancelLoadModel,
                    style: TextButton.styleFrom(
                      foregroundColor: context.redText,
                      minimumSize: const Size(48, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text(
                      'Stop',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: (isIndet || progress <= 0.0)
                      ? null
                      : progress.clamp(0.0, 1.0),
                  minHeight: 3.5,
                  backgroundColor: context.border,
                  valueColor: AlwaysStoppedAnimation(context.primaryFill),
                ),
              ),
              if (cpuFallback) ...[
                const SizedBox(height: 6),
                Text(
                  'GPU load failed — falling back to CPU (safe mode).',
                  style: TextStyle(fontSize: 11.5, color: orangeInk),
                ),
              ] else if (elapsed >= 20 && !stalled) ...[
                const SizedBox(height: 5),
                Text(
                  'Large models can take 30–90 seconds on mobile RAM.',
                  style: TextStyle(
                    fontSize: 11,
                    color: context.textD,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
              if (stalled) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Taking longer than expected (>60s):',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: orangeInk,
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _modelCtrl.dismissStallWarning,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        foregroundColor: context.text,
                        side: BorderSide(color: context.border),
                      ),
                      child: const Text(
                        'Keep Waiting',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _modelCtrl.cancelLoadModel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        foregroundColor: context.redText,
                        side: BorderSide(
                          color: AppColors.red.withValues(alpha: 0.4),
                        ),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        final fname = _llm.loadingModelFilename.value;
                        _modelCtrl.cancelLoadModel();
                        if (fname.isNotEmpty) {
                          _modelCtrl.loadModel(
                            fname,
                            engineType: EngineType.edge,
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        backgroundColor: context.primaryFill,
                        foregroundColor: context.onPrimaryFill,
                        elevation: 0,
                      ),
                      child: const Text(
                        'Try Edge (CPU)',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      }

      // Show inline dismissible error banner if last load failed.
      final err = _modelCtrl.loadError.value;
      if (err.isNotEmpty && !_llm.isLoaded.value) {
        final redInk = context.redText;
        final lastFile = _modelCtrl.selectedModelFilename.value;
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.red.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.red.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: redInk),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Load failed: $err',
                  style: TextStyle(fontSize: 12, color: context.text),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (lastFile != null)
                TextButton(
                  onPressed: () => _modelCtrl.loadModel(lastFile),
                  style: TextButton.styleFrom(
                    foregroundColor: redInk,
                    minimumSize: const Size(48, 36),
                  ),
                  child: const Text('Retry', style: TextStyle(fontSize: 12)),
                ),
              TextButton(
                onPressed: () => Get.toNamed(AppRoutes.logs),
                style: TextButton.styleFrom(
                  foregroundColor: context.textM,
                  minimumSize: const Size(44, 36),
                ),
                child: const Text('Logs', style: TextStyle(fontSize: 12)),
              ),
              IconButton(
                tooltip: 'Dismiss',
                icon: Icon(Icons.close_rounded, size: 16, color: context.textM),
                onPressed: () => _modelCtrl.loadError.value = '',
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              ),
            ],
          ),
        );
      }

      return const SizedBox.shrink();
    });
  }

  // ═══════════════════════════════════════════════════════════════
  // MOBILE LAYOUT
  // ═══════════════════════════════════════════════════════════════
  Widget _buildMobileLayout() {
    return Scaffold(
      key: _mobileScaffoldKey,
      backgroundColor: context.bg,
      resizeToAvoidBottomInset: true,
      drawer: Drawer(
        backgroundColor: context.bgSidebar,
        child: SafeArea(
          child: ChatSidebar(
            onNewChat: () {
              _chatCtrl.newChat();
              Navigator.pop(context);
            },
            onSelectChat: (id) {
              _chatCtrl.switchChat(id);
              Navigator.pop(context);
            },
            onDeleteChat: (id) => _chatCtrl.deleteChat(id),
            onCloseDrawer: () => Navigator.pop(context),
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _mobileTabIndex,
          children: [
            _buildMobileChatTab(),
            ModelLibraryScreen(
              embedded: true,
              initialTab: _modelsInitialTab,
            ),
            const SettingsScreen(embedded: true),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: context.bg,
          border: Border(top: BorderSide(color: context.borderFaint, width: 1)),
        ),
        child: NavigationBar(
          selectedIndex: _mobileTabIndex,
          onDestinationSelected: (i) => setState(() => _mobileTabIndex = i),
          backgroundColor: Colors.transparent,
          elevation: 0,
          indicatorColor: context.bgHover,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          height: 62,
          destinations: [
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline_rounded, color: context.textD),
              selectedIcon: Icon(Icons.chat_bubble_rounded, color: context.text),
              label: 'Chat',
            ),
            NavigationDestination(
              icon: Icon(Icons.layers_outlined, color: context.textD),
              selectedIcon: Icon(Icons.layers_rounded, color: context.text),
              label: 'Models',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_rounded, color: context.textD),
              selectedIcon: Icon(Icons.tune_rounded, color: context.text),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileChatTab() {
    return Column(
      children: [
        _buildMobileTopBar(),
        _buildUnifiedLoadingBanner(),
        Expanded(child: _buildChatArea()),
      ],
    );
  }

  Widget _buildMobileTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          _topSquareButton(
            context,
            icon: Icons.menu_rounded,
            tooltip: 'Chat History',
            onTap: () => _mobileScaffoldKey.currentState?.openDrawer(),
          ),
          const SizedBox(width: 10),
          Expanded(child: Center(child: _buildCenterStatusPill(isDesktop: false))),
          const SizedBox(width: 10),
          _topSquareButton(
            context,
            icon: Icons.edit_square,
            tooltip: 'New Chat',
            onTap: () => _chatCtrl.newChat(),
          ),
        ],
      ),
    );
  }

  Widget _buildCenterStatusPill({required bool isDesktop}) {
    return Obx(() {
      final loaded = _llm.isLoaded.value;
      final isLoading = _llm.isLoadingModel.value;
      final fname = _llm.loadedModelFilename.isNotEmpty
          ? _llm.loadedModelFilename
          : _modelCtrl.selectedModelFilename.value;
      final elapsed =
          ModelController.formatElapsed(_llm.loadingElapsedSeconds.value);

      final Color dotColor = isLoading
          ? AppColors.orange
          : loaded
              ? AppColors.green
              : context.textD;

      return Material(
        color: context.bgPanel,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          onTap: () => isDesktop
              ? _openModelsScreen(tab: 0)
              : _showModelPicker(context),
          borderRadius: BorderRadius.circular(24),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: context.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: isLoading
                      ? Text(
                          'Loading · $elapsed',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'monospace',
                            color: context.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : loaded
                          ? Text(
                              _shortModelName(fname),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: context.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: context.textM,
                                ),
                                children: [
                                  const TextSpan(text: 'OwnMind · '),
                                  TextSpan(
                                    text: 'Local',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: context.text,
                                      decoration: TextDecoration.underline,
                                      decorationColor: context.text.withValues(alpha: 0.35),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  // ═══════════════════════════════════════════════════════════════
  // DESKTOP LAYOUT
  // ═══════════════════════════════════════════════════════════════
  Widget _buildDesktopLayout() {
    return Scaffold(
      backgroundColor: context.bg,
      body: Row(
        children: [
          if (_sidebarOpen)
            SizedBox(
              width: 264,
              child: Container(
                decoration: BoxDecoration(
                  color: context.bgSidebar,
                  border: Border(
                    right: BorderSide(color: context.border, width: 1),
                  ),
                ),
                child: ChatSidebar(
                  onNewChat: () => _chatCtrl.newChat(),
                  onSelectChat: (id) => _chatCtrl.switchChat(id),
                  onDeleteChat: (id) => _chatCtrl.deleteChat(id),
                ),
              ),
            ),
          Expanded(
            child: Column(
              children: [
                _buildDesktopTopBar(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: _buildUnifiedLoadingBanner(),
                ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 800),
                      child: _buildChatArea(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        children: [
          _topSquareButton(
            context,
            icon: _sidebarOpen
                ? Icons.view_sidebar_rounded
                : Icons.view_sidebar_outlined,
            tooltip: 'Toggle sidebar',
            onTap: () => setState(() => _sidebarOpen = !_sidebarOpen),
          ),
          const SizedBox(width: 12),
          Expanded(child: Center(child: _buildCenterStatusPill(isDesktop: true))),
          const SizedBox(width: 12),
          Obx(() {
            final loaded = _llm.isLoaded.value && !_llm.isLoadingModel.value;
            if (!loaded) {
              return _topSquareButton(
                context,
                icon: Icons.edit_square,
                tooltip: 'New Chat',
                onTap: () => _chatCtrl.newChat(),
              );
            }
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _topSquareButton(
                  context,
                  icon: Icons.eject_rounded,
                  tooltip: 'Unload model',
                  onTap: () => _modelCtrl.unloadCurrentModel(),
                ),
                const SizedBox(width: 8),
                _topSquareButton(
                  context,
                  icon: Icons.edit_square,
                  tooltip: 'New Chat',
                  onTap: () => _chatCtrl.newChat(),
                ),
              ],
            );
          }),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // SHARED — Chat area, Empty State & Floating Composer Card
  // ═══════════════════════════════════════════════════════════════
  Widget _buildChatArea() {
    return Column(
      children: [
        Expanded(
          child: Obx(() {
            final chat = _chatCtrl.activeChat;
            if (chat == null || chat.messages.isEmpty) {
              return _buildWelcome();
            }

            if (_lastRenderedChatId != chat.id) {
              _lastRenderedChatId = chat.id;
              _autoScrollToBottom = true;
              _jumpToBottom(force: true);
            }

            final activeChatId = chat.id;
            final isGen = _chatCtrl.isGenerating.value;
            final streamingChatId = _chatCtrl.streamingChatId.value;
            final streamingKey = _chatCtrl.streamingMessageKey.value;
            final messages = chat.messages;

            return ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(vertical: 12),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final msg = messages[index];
                final msgKey = ChatController.keyForMessage(msg);
                final isStreaming = isGen &&
                    streamingChatId == activeChatId &&
                    streamingKey == msgKey;
                final isLastAi =
                    msg.isAssistant && index == messages.length - 1;
                return ChatBubble(
                  key: ValueKey('${activeChatId}_$msgKey'),
                  message: msg,
                  showSpeed: isLastAi,
                  isStreaming: isStreaming,
                );
              },
            );
          }),
        ),
        _buildFloatingComposer(),
      ],
    );
  }

  Widget _buildWelcome() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const OwnMindLogo(size: 56),
            const SizedBox(height: 20),
            Text(
              _timeGreeting(),
              style: AppColors.serifStyle(
                fontSize: 28,
                fontWeight: FontWeight.w500,
                color: context.text,
                letterSpacing: -0.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Obx(() {
              final pack = _themeCtrl.facePack.value;
              final loaded = _llm.isLoaded.value;
              final profile = _llm.activeSpeedProfile.value;
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: context.bgPanel,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: context.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OwnMindStatusIcon(
                      mode: _themeCtrl.indicatorMode.value,
                      style: _themeCtrl.thinkingStyle.value,
                      size: 16,
                      mood: loaded
                          ? OwnMindFaceMood.idle
                          : OwnMindFaceMood.sleepy,
                      facePack: pack,
                      color: context.text,
                      backgroundColor: context.bgCard,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      loaded
                          ? '${profile.displayName} · On-device'
                          : 'Private · 100% on-device',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: context.textM,
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 24),
            Obx(() {
              final loaded = _llm.isLoaded.value;
              final hasDownloaded = _modelCtrl.downloadedModels.isNotEmpty;

              if (loaded) {
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final item in _starterPrompts)
                      Material(
                        color: context.bgCard,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          onTap: () {
                            _msgController.text = item.$2;
                            _msgController.selection = TextSelection.collapsed(
                              offset: _msgController.text.length,
                            );
                            _inputFocusNode.requestFocus();
                          },
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: context.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(item.$3, size: 15, color: context.textM),
                                const SizedBox(width: 6),
                                Text(
                                  item.$1,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: context.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              }

              if (!hasDownloaded) {
                return ElevatedButton.icon(
                  onPressed: () => _openModelsScreen(tab: 0),
                  icon: const Icon(Icons.download_rounded, size: 17),
                  label: const Text(
                    'Download a fast <1 GB model',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.primaryFill,
                    foregroundColor: context.onPrimaryFill,
                    elevation: 0,
                    minimumSize: const Size(0, 46),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                );
              }

              return ElevatedButton.icon(
                onPressed: () => _showModelPicker(context),
                icon: const Icon(Icons.layers_rounded, size: 17),
                label: const Text(
                  'Select a model to start',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.primaryFill,
                  foregroundColor: context.onPrimaryFill,
                  elevation: 0,
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  /// Floating white rounded composer card matching the editorial reference.
  Widget _buildFloatingComposer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: Container(
        decoration: BoxDecoration(
          color: context.bgInput,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: context.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: context.isDark ? 0.24 : 0.045),
              blurRadius: 18,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(12, 6, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Prompt text field
            Focus(
              focusNode: _inputFocusNode,
              onKeyEvent: _handleInputKeyEvent,
              child: Obx(() {
                final loaded = _llm.isLoaded.value;
                return TextField(
                  controller: _msgController,
                  maxLines: 5,
                  minLines: 1,
                  textInputAction: TextInputAction.newline,
                  style: TextStyle(
                    fontSize: 15,
                    color: context.text,
                    height: 1.45,
                  ),
                  decoration: InputDecoration(
                    hintText: loaded
                        ? 'How can I help you today?'
                        : 'Load a model to start chatting…',
                    hintStyle: TextStyle(
                      color: context.textD,
                      fontSize: 14.5,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                  ),
                  onSubmitted: (_) => _send(),
                );
              }),
            ),

            // Bottom toolbar row: `+` | model dropdown pill | speed/face icon | Send/Stop
            Row(
              children: [
                // `+` quick actions button
                Tooltip(
                  message: 'Quick actions',
                  child: Material(
                    color: context.bgPanel,
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: () => _showQuickActionsSheet(context),
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Icon(
                          Icons.add_rounded,
                          size: 20,
                          color: context.text,
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 8),

                // Model selector dropdown pill
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Obx(() {
                      final loaded = _llm.isLoaded.value;
                      final fname = _llm.loadedModelFilename.isNotEmpty
                          ? _llm.loadedModelFilename
                          : _modelCtrl.selectedModelFilename.value;
                      final label = _shortModelName(fname);

                      return Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(18),
                        child: InkWell(
                          onTap: () => _showModelPicker(context),
                          borderRadius: BorderRadius.circular(18),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: loaded
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: loaded
                                          ? context.text
                                          : context.textM,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: context.textM,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),

                // Quick speed profile button
                Tooltip(
                  message: 'Speed profile',
                  child: InkWell(
                    onTap: () => _showSpeedProfileSheet(context),
                    borderRadius: BorderRadius.circular(20),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Icon(
                          Icons.bolt_rounded,
                          size: 19,
                          color: context.textM,
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 6),

                // Crisp circular monochrome Send / Stop button
                Obx(() {
                  final isGen = _chatCtrl.isGenerating.value;
                  final loaded = _llm.isLoaded.value;
                  final canSend = loaded && _hasInputText;

                  if (isGen) {
                    return _circleButton(
                      icon: Icons.stop_rounded,
                      color: context.primaryFill,
                      iconColor: context.onPrimaryFill,
                      onTap: _chatCtrl.stopGeneration,
                      tooltip: 'Stop generation',
                    );
                  }
                  return _circleButton(
                    icon: canSend
                        ? Icons.arrow_upward_rounded
                        : Icons.graphic_eq_rounded,
                    color: canSend
                        ? context.primaryFill
                        : loaded
                            ? context.primaryFill
                            : context.bgHover,
                    iconColor: canSend || loaded
                        ? context.onPrimaryFill
                        : context.textD,
                    onTap: canSend
                        ? _send
                        : loaded
                            ? () => _inputFocusNode.requestFocus()
                            : () => _showModelPicker(context),
                    tooltip: canSend
                        ? 'Send message'
                        : loaded
                            ? 'Type a prompt'
                            : 'Select a model first',
                  );
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _circleButton({
    required IconData icon,
    required Color color,
    required Color iconColor,
    required VoidCallback? onTap,
    required String tooltip,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 19, color: iconColor),
          ),
        ),
      ),
    );
  }

  void _showQuickActionsSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: context.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              _sheetTile(
                context,
                icon: Icons.layers_outlined,
                title: 'Load Model',
                subtitle: 'Pick a downloaded local GGUF',
                onTap: () {
                  Navigator.pop(context);
                  _showModelPicker(context);
                },
              ),
              _sheetTile(
                context,
                icon: Icons.travel_explore_rounded,
                title: 'Browse Hugging Face Hub',
                subtitle: 'Discover & download GGUF models',
                onTap: () {
                  Navigator.pop(context);
                  _openModelsScreen(tab: 1);
                },
              ),
              _sheetTile(
                context,
                icon: Icons.bolt_rounded,
                title: 'Speed Profile',
                subtitle: _llm.activeSpeedProfile.value.displayName,
                onTap: () {
                  Navigator.pop(context);
                  _showSpeedProfileSheet(context);
                },
              ),
              _sheetTile(
                context,
                icon: Icons.edit_square,
                title: 'New Chat',
                subtitle: 'Start a fresh conversation',
                onTap: () {
                  Navigator.pop(context);
                  _chatCtrl.newChat();
                },
              ),
              if (_chatCtrl.activeChat != null &&
                  _chatCtrl.activeChat!.messages.isNotEmpty)
                _sheetTile(
                  context,
                  icon: Icons.delete_outline_rounded,
                  title: 'Clear Current Chat',
                  subtitle: 'Remove this conversation',
                  isDanger: true,
                  onTap: () {
                    final id = _chatCtrl.activeChatId.value;
                    Navigator.pop(context);
                    if (id != null && id.isNotEmpty) {
                      _chatCtrl.deleteChat(id);
                    }
                    _chatCtrl.newChat();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSpeedProfileSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Obx(() {
            final current = _llm.activeSpeedProfile.value;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: context.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  'Speed Profile',
                  style: AppColors.serifStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: context.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Real llamadart 0.6.10 presets · KV Prefix Reuse enabled.',
                  style: TextStyle(fontSize: 12, color: context.textM),
                ),
                const SizedBox(height: 12),
                for (final profile in SpeedProfile.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: profile == current
                          ? context.bgPanel
                          : context.bgCard,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        onTap: () {
                          _llm.setSpeedProfile(profile);
                          Navigator.pop(context);
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: profile == current
                                  ? context.text
                                  : context.border,
                              width: profile == current ? 1.3 : 1.0,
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
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: context.text,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      profile.description,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: context.textM,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (profile == current)
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 20,
                                  color: context.text,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _sheetTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool isDanger = false,
  }) {
    final fg = isDanger ? context.redText : context.text;
    return ListTile(
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: context.bgPanel,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.border),
        ),
        child: Icon(icon, size: 19, color: fg),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: fg,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 12, color: context.textD),
      ),
      onTap: onTap,
    );
  }

  void _showModelPicker(BuildContext context) {
    if (_modelCtrl.downloadedModels.isEmpty) {
      _openModelsScreen(tab: 0);
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: context.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Obx(() {
            final downloaded = _modelCtrl.downloadedModels;
            final loadedFilename = _llm.loadedModelFilename;
            final isAnyLoaded = _llm.isLoaded.value;
            final isAnyLoading = _llm.isLoadingModel.value;
            final loadingFilename = _llm.loadingModelFilename.value;
            final elapsed = ModelController.formatElapsed(
              _llm.loadingElapsedSeconds.value,
            );
            final facePack = _themeCtrl.facePack.value;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: context.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      Text(
                        'Select Model',
                        style: AppColors.serifStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: context.text,
                        ),
                      ),
                      const Spacer(),
                      if (isAnyLoaded)
                        TextButton.icon(
                          onPressed: () {
                            _modelCtrl.unloadCurrentModel();
                            Navigator.pop(context);
                          },
                          icon: Icon(
                            Icons.eject_rounded,
                            size: 16,
                            color: context.orangeText,
                          ),
                          label: Text(
                            'Unload',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.orangeText,
                            ),
                          ),
                        ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(context);
                          _openModelsScreen(tab: 1);
                        },
                        child: Text(
                          'Open HF Hub',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: context.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: downloaded.map((filename) {
                      final info = _modelCtrl.getModelInfo(filename);
                      final isActive =
                          isAnyLoaded && loadedFilename == filename;
                      final isLoading =
                          isAnyLoading && loadingFilename == filename;
                      final isUnder1Gb = info != null && info.isUnder1Gb;
                      final subtitleParts = <String>[];
                      if (info != null && info.sizeGb > 0) {
                        subtitleParts.add(
                          info.sizeGb < 1.0
                              ? '${(info.sizeGb * 1000).round()} MB'
                              : '${info.sizeGb.toStringAsFixed(2)} GB',
                        );
                      }
                      if (info != null && info.minRamGb > 0) {
                        subtitleParts.add('${info.minRamGb} GB RAM');
                      }

                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: isActive ? context.bgPanel : context.bgCard,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isActive ? context.text : context.border,
                            width: isActive ? 1.2 : 1.0,
                          ),
                        ),
                        child: ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          leading: SizedBox(
                            width: 34,
                            height: 34,
                            child: Center(
                              child: isLoading
                                  ? OwnMindStatusIcon(
                                      mode: _themeCtrl.indicatorMode.value,
                                      style: _themeCtrl.thinkingStyle.value,
                                      size: 18,
                                      mood: OwnMindFaceMood.loading,
                                      facePack: facePack,
                                      color: context.text,
                                      backgroundColor: context.bgCard,
                                    )
                                  : isActive
                                      ? Icon(
                                          Icons.check_circle_rounded,
                                          size: 20,
                                          color: context.greenText,
                                        )
                                      : Icon(
                                          Icons.memory_rounded,
                                          size: 18,
                                          color: context.textM,
                                        ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  info?.name ?? filename,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: isActive
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: context.text,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isUnder1Gb) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: context.bgHover,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    '<1 GB',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: context.text,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          subtitle: subtitleParts.isNotEmpty
                              ? Text(
                                  subtitleParts.join(' · '),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: context.textD,
                                  ),
                                )
                              : null,
                          trailing: isActive
                              ? Text(
                                  'Active',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: context.greenText,
                                    fontWeight: FontWeight.w600,
                                  ),
                                )
                              : isLoading
                                  ? Text(
                                      elapsed,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontFamily: 'monospace',
                                        color: context.text,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    )
                                  : null,
                          onTap: () {
                            Navigator.pop(context);
                            if (!isActive && !isLoading) {
                              _modelCtrl.loadModel(filename);
                            }
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            );
          }),
        ),
      ),
    );
  }
}
