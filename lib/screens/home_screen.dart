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

  // Scaffold key for drawer
  final GlobalKey<ScaffoldState> _mobileScaffoldKey =
      GlobalKey<ScaffoldState>();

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

  KeyEventResult _handleInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      final isDesktopPlatform =
          !Platform.isAndroid && !Platform.isIOS;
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
            color: Colors.black.withValues(alpha: 0.55),
            child: Center(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Container(
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: context.bgPanel,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.3),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.accent.withValues(alpha: 0.1),
                          blurRadius: 40,
                          spreadRadius: 5,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 80,
                          height: 80,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              SizedBox(
                                width: 80,
                                height: 80,
                                child: CircularProgressIndicator(
                                  value: progress <= 0
                                      ? null
                                      : progress.clamp(0.0, 1.0),
                                  strokeWidth: 5,
                                  backgroundColor: context.border,
                                  valueColor: const AlwaysStoppedAnimation(
                                    AppColors.accent,
                                  ),
                                ),
                              ),
                              if (percent > 0)
                                Text(
                                  '$percent%',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: context.text,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.hourglass_empty_rounded,
                                  size: 24,
                                  color: context.textD,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          displayName,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: context.text,
                          ),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          msg.isNotEmpty ? msg : 'Importing file…',
                          style: TextStyle(fontSize: 12, color: context.textM),
                          textAlign: TextAlign.center,
                        ),
                        if (showAndroidLargeHint) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Large models (5GB+) can take 30–50 seconds for Android to cache. Please wait.',
                            style: TextStyle(
                              fontSize: 11,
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
                                borderRadius: BorderRadius.circular(10),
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

  /// Unified loading & error banner shown on BOTH mobile and desktop.
  Widget _buildUnifiedLoadingBanner() {
    return Obx(() {
      if (_llm.isLoadingModel.value) {
        final stage = _llm.loadingStage.value;
        final msg = _llm.loadingStatusMsg.value;
        final elapsed = _llm.loadingElapsedSeconds.value;
        final isIndet = _llm.isLoadingIndeterminate.value;
        final progress = _llm.loadingProgress.value;
        final cpuFallback = _llm.usedCpuFallback.value ||
            stage == LoadStage.fallingBackToCpu;
        final stalled = _llm.isLoadingStalled.value &&
            !_modelCtrl.stallDismissed.value;
        final orangeInk = context.orangeText;
        final label = msg.isNotEmpty ? msg : ModelController.labelForStage(stage);

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.orange.withValues(alpha: 0.1),
            border: Border(
              bottom: BorderSide(color: AppColors.orange.withValues(alpha: 0.35)),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(AppColors.orange),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 12, color: context.text),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.orange.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      ModelController.formatElapsed(elapsed),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                        color: orangeInk,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton.icon(
                    onPressed: _modelCtrl.cancelLoadModel,
                    style: TextButton.styleFrom(
                      foregroundColor: context.redText,
                      minimumSize: const Size(56, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.stop_circle_outlined, size: 16),
                    label: const Text(
                      'Stop',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: (isIndet || progress <= 0.0)
                      ? null
                      : progress.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: context.border,
                  valueColor: const AlwaysStoppedAnimation(AppColors.orange),
                ),
              ),
              if (cpuFallback) ...[
                const SizedBox(height: 6),
                Text(
                  'GPU load failed — falling back to CPU (safe mode).',
                  style: TextStyle(fontSize: 11, color: orangeInk),
                ),
              ] else if (elapsed >= 20 && !stalled) ...[
                const SizedBox(height: 4),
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
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Taking longer than expected (>60s):',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: orangeInk,
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _modelCtrl.dismissStallWarning,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        foregroundColor: context.text,
                        side: BorderSide(color: context.border),
                      ),
                      child: const Text('Keep Waiting',
                          style: TextStyle(fontSize: 11)),
                    ),
                    OutlinedButton(
                      onPressed: _modelCtrl.cancelLoadModel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        foregroundColor: context.redText,
                        side: BorderSide(
                          color: AppColors.red.withValues(alpha: 0.4),
                        ),
                      ),
                      child:
                          const Text('Cancel', style: TextStyle(fontSize: 11)),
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
                        minimumSize: const Size(0, 34),
                        backgroundColor: AppColors.orange,
                        foregroundColor: AppColors.onOrange,
                        elevation: 0,
                      ),
                      child: const Text('Try Edge (CPU)',
                          style: TextStyle(fontSize: 11)),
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.red.withValues(alpha: 0.08),
            border: Border(
              bottom: BorderSide(color: AppColors.red.withValues(alpha: 0.3)),
            ),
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
                  minimumSize: const Size(48, 36),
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
  // MOBILE LAYOUT — Bottom nav with 3 tabs + drawer for chat history
  // ═══════════════════════════════════════════════════════════════
  Widget _buildMobileLayout() {
    return Scaffold(
      key: _mobileScaffoldKey,
      backgroundColor: context.bg,
      resizeToAvoidBottomInset: true,
      drawer: Drawer(
        backgroundColor: context.bg,
        child: SafeArea(
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: context.border, width: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        gradient: AppColors.accentGradient,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.bolt_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Chat History',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(
                        Icons.edit_square,
                        size: 20,
                        color: context.textM,
                      ),
                      onPressed: () {
                        _chatCtrl.newChat();
                        Navigator.pop(context);
                      },
                      tooltip: 'New Chat',
                    ),
                  ],
                ),
              ),
              Expanded(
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
                  showNewChatButton: false,
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _mobileTabIndex,
          children: [
            _buildMobileChatTab(),
            const ModelLibraryScreen(embedded: true),
            const SettingsScreen(embedded: true),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: context.bg,
          border: Border(top: BorderSide(color: context.border, width: 0.5)),
        ),
        child: NavigationBar(
          selectedIndex: _mobileTabIndex,
          onDestinationSelected: (i) => setState(() => _mobileTabIndex = i),
          backgroundColor: Colors.transparent,
          elevation: 0,
          indicatorColor: AppColors.accent.withValues(alpha: 0.15),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          height: 64,
          destinations: [
            NavigationDestination(
              icon: Icon(Icons.chat_outlined, color: context.textM),
              selectedIcon: Icon(
                Icons.chat_rounded,
                color: context.accentText,
              ),
              label: 'Chat',
            ),
            NavigationDestination(
              icon: Icon(Icons.widgets_outlined, color: context.textM),
              selectedIcon: Icon(
                Icons.widgets_rounded,
                color: context.accentText,
              ),
              label: 'Models',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined, color: context.textM),
              selectedIcon: Icon(
                Icons.settings_rounded,
                color: context.accentText,
              ),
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
        // Single SafeArea lives on parent Scaffold body — avoid double top padding.
        _buildMobileTopBar(),
        _buildUnifiedLoadingBanner(),
        Expanded(child: _buildChatArea()),
      ],
    );
  }

  Widget _buildMobileTopBar() {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: context.bg,
        border: Border(bottom: BorderSide(color: context.border, width: 0.5)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.menu_rounded, size: 22, color: context.textM),
            onPressed: () => _mobileScaffoldKey.currentState?.openDrawer(),
            tooltip: 'Chat History',
          ),
          Expanded(
            child: Center(
              child: Obx(() {
                final fname = _llm.loadedModelFilename.isNotEmpty
                    ? _llm.loadedModelFilename
                    : _modelCtrl.selectedModelFilename.value;
                final info = fname != null
                    ? _modelCtrl.getModelInfo(fname)
                    : null;
                final loaded = _llm.isLoaded.value;
                final isLoading = _llm.isLoadingModel.value;
                final elapsed =
                    ModelController.formatElapsed(_llm.loadingElapsedSeconds.value);
                final label = isLoading
                    ? 'Loading · $elapsed'
                    : loaded
                        ? (info?.name ?? fname ?? 'Model')
                        : 'Select model';

                return InkWell(
                  onTap: () => _showModelPicker(context),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isLoading
                                ? AppColors.orange
                                : loaded
                                    ? AppColors.green
                                    : AppColors.red,
                          ),
                        ),
                        Flexible(
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight:
                                  loaded ? FontWeight.w600 : FontWeight.w500,
                              color: loaded ? context.text : context.textM,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: context.textM,
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
          IconButton(
            icon: Icon(Icons.edit_square, size: 20, color: context.textM),
            onPressed: () => _chatCtrl.newChat(),
            tooltip: 'New Chat',
          ),
        ],
      ),
    );
  }

  void _showModelPicker(BuildContext context) {
    if (_modelCtrl.downloadedModels.isEmpty) {
      setState(() => _mobileTabIndex = 1);
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: context.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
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
            final elapsed =
                ModelController.formatElapsed(_llm.loadingElapsedSeconds.value);

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: context.textD,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Text(
                        'Select Model',
                        style: TextStyle(
                          fontSize: 16,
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
                              fontSize: 13,
                              color: context.orangeText,
                            ),
                          ),
                        ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(context);
                          setState(() => _mobileTabIndex = 1);
                        },
                        child: Text(
                          'Browse All',
                          style: TextStyle(
                            fontSize: 13,
                            color: context.accentText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: downloaded.map((filename) {
                      final info = _modelCtrl.getModelInfo(filename);
                      final isActive =
                          isAnyLoaded && loadedFilename == filename;
                      final isLoading =
                          isAnyLoading && loadingFilename == filename;
                      final subtitleParts = <String>[];
                      if (info != null && info.sizeGb > 0) {
                        subtitleParts
                            .add('${info.sizeGb.toStringAsFixed(2)} GB');
                      }
                      if (info != null && info.minRamGb > 0) {
                        subtitleParts.add('Min ${info.minRamGb} GB RAM');
                      }

                      return ListTile(
                        dense: true,
                        leading: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: isActive
                                ? AppColors.green.withValues(alpha: 0.15)
                                : isLoading
                                    ? AppColors.orange.withValues(alpha: 0.15)
                                    : context.bgHover,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: isLoading
                              ? const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.orange,
                                  ),
                                )
                              : Icon(
                                  isActive
                                      ? Icons.check_rounded
                                      : Icons.smart_toy_outlined,
                                  size: 16,
                                  color: isActive
                                      ? context.greenText
                                      : context.textM,
                                ),
                        ),
                        title: Text(
                          info?.name ?? filename,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                isActive ? FontWeight.w600 : FontWeight.w400,
                            color: context.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: subtitleParts.isNotEmpty
                            ? Text(
                                subtitleParts.join(' • '),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: context.textD,
                                ),
                              )
                            : null,
                        trailing: isActive
                            ? Text(
                                'Active',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: context.greenText,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : isLoading
                                ? Text(
                                    elapsed,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'monospace',
                                      color: context.orangeText,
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

  // ═══════════════════════════════════════════════════════════════
  // DESKTOP LAYOUT — Sidebar + Top bar + Unified Loading Banner
  // ═══════════════════════════════════════════════════════════════
  Widget _buildDesktopLayout() {
    return Scaffold(
      backgroundColor: context.bg,
      body: Row(
        children: [
          if (_sidebarOpen)
            SizedBox(
              width: 260,
              child: Container(
                decoration: BoxDecoration(
                  color: context.bgSidebar,
                  border: Border(
                    right: BorderSide(color: context.border, width: 0.5),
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
                _buildUnifiedLoadingBanner(),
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
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: context.bg,
        border: Border(bottom: BorderSide(color: context.border, width: 0.5)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              _sidebarOpen
                  ? Icons.view_sidebar_rounded
                  : Icons.view_sidebar_outlined,
              size: 20,
              color: context.textM,
            ),
            onPressed: () => setState(() => _sidebarOpen = !_sidebarOpen),
            tooltip: 'Toggle sidebar',
          ),
          const SizedBox(width: 8),

          // Model selector dropdown — wrapped in Flexible to avoid RenderFlex overflow.
          Flexible(
            child: Obx(() {
              final loaded = _llm.isLoaded.value;
              final loadedName = _llm.loadedModelFilename;
              final selectedName = _modelCtrl.selectedModelFilename.value;
              final fname = loaded && loadedName.isNotEmpty
                  ? loadedName
                  : selectedName;
              final info =
                  fname != null ? _modelCtrl.getModelInfo(fname) : null;
              final baseLabel = info?.name ?? (fname ?? 'Select Model');
              final displayLabel = !loaded && fname != null
                  ? '$baseLabel (unloaded)'
                  : baseLabel;

              return InkWell(
                onTap: () => Get.toNamed('/models'),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: context.bgHover.withValues(alpha: 0.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          displayLabel,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: loaded ? context.text : context.textM,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: context.textM,
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),

          const SizedBox(width: 12),
          const Spacer(),

          // Engine status (single source of truth: LlmService)
          Obx(() {
            final isLoading = _llm.isLoadingModel.value;
            final isLoaded = _llm.isLoaded.value;
            final elapsed =
                ModelController.formatElapsed(_llm.loadingElapsedSeconds.value);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isLoading
                        ? AppColors.orange
                        : isLoaded
                            ? AppColors.green
                            : AppColors.red,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  isLoading
                      ? 'Loading · $elapsed'
                      : isLoaded
                          ? 'Ready'
                          : 'No Model',
                  style: TextStyle(fontSize: 12, color: context.textD),
                ),
                if (isLoaded && !isLoading) ...[
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Unload model from memory',
                    child: TextButton.icon(
                      onPressed: () => _modelCtrl.unloadCurrentModel(),
                      style: TextButton.styleFrom(
                        foregroundColor: context.orangeText,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.eject_rounded, size: 15),
                      label:
                          const Text('Unload', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
                if (_llm.isGenerating.value) ...[
                  const SizedBox(width: 10),
                  Text(
                    '${_llm.tokensPerSecond.value.toStringAsFixed(1)} t/s',
                    style: TextStyle(fontSize: 12, color: context.textM),
                  ),
                ],
              ],
            );
          }),

          const SizedBox(width: 4),
          Obx(
            () => IconButton(
              icon: Icon(
                _themeCtrl.isDarkMode
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
                size: 20,
                color: context.textM,
              ),
              onPressed: () => _themeCtrl.toggleTheme(),
              tooltip: 'Toggle theme',
            ),
          ),
          IconButton(
            icon: Icon(Icons.settings_outlined, size: 20, color: context.textM),
            onPressed: () => Get.toNamed('/settings'),
            tooltip: 'Settings',
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // SHARED — Chat area used by both layouts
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
              padding: const EdgeInsets.symmetric(vertical: 16),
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
        _buildInputArea(),
      ],
    );
  }

  Widget _buildWelcome() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                gradient: AppColors.accentGradient,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.bolt_rounded,
                size: 32,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'How can I help you?',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: context.text,
              ),
            ),
            const SizedBox(height: 8),
            Obx(
              () => Text(
                _llm.isLoaded.value
                    ? 'Type a message below to get started.'
                    : 'Load a model from the Models tab to begin chatting.',
                style: TextStyle(fontSize: 14, color: context.textM),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputArea() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Container(
        decoration: BoxDecoration(
          color: context.bgInput,
          border: Border.all(color: context.border),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color:
                  Colors.black.withValues(alpha: context.isDark ? 0.15 : 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Focus(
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
                      height: 1.4,
                    ),
                    decoration: InputDecoration(
                      hintText: loaded
                          ? 'Ask anything...'
                          : 'Load a model first to chat…',
                      hintStyle: TextStyle(color: context.textD),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.fromLTRB(24, 14, 8, 14),
                    ),
                    onSubmitted: (_) => _send(),
                  );
                }),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 6, bottom: 4),
              child: Obx(() {
                final isGen = _chatCtrl.isGenerating.value;
                final canSend = _llm.isLoaded.value && _hasInputText;
                if (isGen) {
                  return _circleButton(
                    icon: Icons.stop_rounded,
                    color: AppColors.redButtonFill,
                    onTap: _chatCtrl.stopGeneration,
                    tooltip: 'Stop generation',
                  );
                }
                return _circleButton(
                  icon: Icons.arrow_upward_rounded,
                  color: canSend
                      ? AppColors.accentButtonFill
                      : context.border,
                  iconColor: canSend ? Colors.white : context.textD,
                  onTap: canSend ? _send : null,
                  tooltip: !_llm.isLoaded.value
                      ? 'Load a model first'
                      : 'Send message',
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circleButton({
    required IconData icon,
    required Color color,
    Color iconColor = Colors.white,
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
            child: Icon(icon, size: 20, color: iconColor),
          ),
        ),
      ),
    );
  }
}
