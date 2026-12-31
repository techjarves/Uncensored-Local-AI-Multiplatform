import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/model_controller.dart';
import '../controllers/theme_controller.dart';
import '../models/ai_model_info.dart';
import '../models/download_state.dart';
import '../services/hf_catalog_service.dart';
import '../services/inference/inference_engine.dart';
import '../services/llm_service.dart';
import '../services/model_manager.dart';
import '../theme/app_colors.dart';
import '../widgets/model_card.dart';
import '../widgets/ownmind_face.dart';
import 'downloads_screen.dart';

class ModelLibraryScreen extends StatelessWidget {
  final bool embedded;
  final int initialTab;

  const ModelLibraryScreen({
    super.key,
    this.embedded = false,
    this.initialTab = 0,
  });

  @override
  Widget build(BuildContext context) {
    final body = _ModelLibraryBody(
      showBackButton: !embedded,
      initialTab: initialTab,
    );
    if (embedded) return body;
    return Scaffold(
      backgroundColor: context.bg,
      body: body,
    );
  }
}

enum _CuratedFilter {
  all('All'),
  downloaded('Downloaded'),
  under1Gb('< 1 GB'),
  uncensored('Uncensored'),
  coding('Coding'),
  midSize('2–5 GB'),
  largeSize('5+ GB');

  final String label;
  const _CuratedFilter(this.label);
}

class _ModelLibraryBody extends StatefulWidget {
  final bool showBackButton;
  final int initialTab;

  const _ModelLibraryBody({
    this.showBackButton = false,
    this.initialTab = 0,
  });

  @override
  State<_ModelLibraryBody> createState() => _ModelLibraryBodyState();
}

class _ModelLibraryBodyState extends State<_ModelLibraryBody> {
  late int _activeTab; // 0 = Curated, 1 = Hugging Face Hub
  _CuratedFilter _curatedFilter = _CuratedFilter.all;
  final _curatedSearchCtrl = TextEditingController();
  String _curatedQuery = '';

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 1);
    _curatedSearchCtrl.addListener(() {
      final next = _curatedSearchCtrl.text.trim();
      if (next != _curatedQuery) {
        setState(() => _curatedQuery = next);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _ModelLibraryBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      _activeTab = widget.initialTab.clamp(0, 1);
    }
  }

  @override
  void dispose() {
    _curatedSearchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = Get.find<ModelController>();
    final manager = Get.find<ModelManager>();
    final llm = Get.find<LlmService>();

    return Column(
      children: [
        // ── Editorial top bar ─────────────────────────────
        Container(
          padding: EdgeInsets.only(
            top: widget.showBackButton ? MediaQuery.of(context).padding.top : 0,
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
                if (widget.showBackButton) ...[
                  _topBarIconBtn(
                    context,
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onPressed: () => Get.back(),
                  ),
                  const SizedBox(width: 10),
                ],
                Text(
                  'Models',
                  style: AppColors.serifStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: context.text,
                    letterSpacing: -0.35,
                  ),
                ),
                const Spacer(),
                _DownloadsButton(manager: manager, ctrl: ctrl),
                const SizedBox(width: 8),
                _ImportButton(ctrl: ctrl),
              ],
            ),
          ),
        ),

        // ── Monochrome segmented tab switch ──────────────
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: context.bgPanel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.border),
                ),
                child: Row(
                  children: [
                    _segmentTab(context, 0, 'Curated', Icons.star_outline_rounded),
                    _segmentTab(
                      context,
                      1,
                      'Hugging Face Hub',
                      Icons.travel_explore_rounded,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // ── Slim live active downloads strip (only when downloading) ──
        _ActiveDownloadsBanner(manager: manager, ctrl: ctrl),

        // ── Active tab body ──────────────────────────────
        Expanded(
          child: IndexedStack(
            index: _activeTab,
            children: [
              _buildCuratedTab(context, ctrl, manager, llm),
              _HfHubTab(
                modelCtrl: ctrl,
                manager: manager,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _topBarIconBtn(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.border),
            ),
            child: Icon(icon, size: 19, color: context.text),
          ),
        ),
      ),
    );
  }

  Widget _segmentTab(
    BuildContext context,
    int index,
    String label,
    IconData icon,
  ) {
    final selected = _activeTab == index;
    return Expanded(
      child: Material(
        color: selected ? context.bgCard : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        elevation: selected && !context.isDark ? 0.5 : 0,
        child: InkWell(
          onTap: () => setState(() => _activeTab = index),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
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
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? context.text : context.textM,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCuratedTab(
    BuildContext context,
    ModelController ctrl,
    ModelManager manager,
    LlmService llm,
  ) {
    return Column(
      children: [
        // Search bar
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: TextField(
                controller: _curatedSearchCtrl,
                style: TextStyle(fontSize: 14, color: context.text),
                decoration: InputDecoration(
                  hintText: 'Search curated & saved models…',
                  hintStyle: TextStyle(color: context.textD, fontSize: 13.5),
                  prefixIcon:
                      Icon(Icons.search_rounded, size: 20, color: context.textM),
                  suffixIcon: _curatedQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: context.textM,
                          ),
                          onPressed: () => _curatedSearchCtrl.clear(),
                        )
                      : null,
                  filled: true,
                  fillColor: context.bgCard,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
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
              ),
            ),
          ),
        ),

        // Filter chips
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final f in _CuratedFilter.values)
                    _curatedChip(context, f),
                ],
              ),
            ),
          ),
        ),

        // Model list
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Obx(() {
                final allCatalog = ctrl.catalog.toList();
                final downloaded = manager.downloadedModels.toList();
                final showLocal = _curatedFilter == _CuratedFilter.all ||
                    _curatedFilter == _CuratedFilter.downloaded;
                final q = _curatedQuery.toLowerCase();

                // Compute uncatalogued local files BEFORE empty checks!
                final localOnly = showLocal
                    ? downloaded.where((f) {
                        if (allCatalog.any((m) => m.filename == f)) return false;
                        if (q.isEmpty) return true;
                        return f.toLowerCase().contains(q);
                      }).toList()
                    : <String>[];

                // Apply filter
                var filtered = allCatalog.where((m) {
                  switch (_curatedFilter) {
                    case _CuratedFilter.downloaded:
                      return downloaded.contains(m.filename);
                    case _CuratedFilter.under1Gb:
                      return m.isUnder1Gb;
                    case _CuratedFilter.uncensored:
                      return m.isUncensored;
                    case _CuratedFilter.coding:
                      return m.isCoding;
                    case _CuratedFilter.midSize:
                      return m.sizeGb >= 2.0 && m.sizeGb <= 5.0;
                    case _CuratedFilter.largeSize:
                      return m.sizeGb > 5.0;
                    case _CuratedFilter.all:
                      return true;
                  }
                }).toList();

                if (q.isNotEmpty) {
                  filtered = filtered.where((m) {
                    final haystack = [
                      m.name,
                      m.filename,
                      m.badge,
                      m.label,
                      m.repoId ?? '',
                      m.quant ?? '',
                      ...m.tags,
                    ].join(' ').toLowerCase();
                    return haystack.contains(q);
                  }).toList();
                }

                // Sort actually loaded model to the top.
                final loadedName =
                    llm.isLoaded.value ? llm.loadedModelFilename : '';
                if (loadedName.isNotEmpty) {
                  filtered.sort((a, b) {
                    if (a.filename == loadedName) return -1;
                    if (b.filename == loadedName) return 1;
                    return 0;
                  });
                }

                final totalCount = filtered.length + localOnly.length;

                if (allCatalog.isEmpty && localOnly.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.widgets_outlined,
                          size: 44,
                          color: context.textD,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'No models in catalog.',
                          style: TextStyle(color: context.textM, fontSize: 14),
                        ),
                      ],
                    ),
                  );
                }

                if (totalCount == 0) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.filter_list_off_rounded,
                            size: 40,
                            color: context.textD,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No curated models match this filter.',
                            style: TextStyle(color: context.textM, fontSize: 14),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () {
                              setState(() {
                                _curatedFilter = _CuratedFilter.all;
                                _curatedSearchCtrl.clear();
                                _activeTab = 1;
                              });
                            },
                            icon: const Icon(Icons.travel_explore_rounded, size: 17),
                            label: const Text('Search Hugging Face Hub'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: context.text,
                              side: BorderSide(color: context.border),
                              minimumSize: const Size(0, 44),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                  children: [
                    Row(
                      children: [
                        Text(
                          '${_curatedFilter == _CuratedFilter.all ? "Curated" : _curatedFilter.label} · $totalCount',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: context.textM,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => setState(() => _activeTab = 1),
                          icon: const Icon(Icons.travel_explore_rounded, size: 15),
                          label: const Text(
                            'Browse HF Hub',
                            style: TextStyle(fontSize: 12),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: context.text,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Uncatalogued local .gguf files unified with ModelCard!
                    for (final fname in localOnly)
                      _ReactiveModelCard(
                        key: ValueKey('local:$fname'),
                        model: AiModelInfo(
                          id: 'local_$fname',
                          name: fname.replaceAll(
                            RegExp(r'\.gguf$', caseSensitive: false),
                            '',
                          ),
                          filename: fname,
                          url: 'local',
                          sizeGb: 0,
                          minRamGb: 0,
                          label: 'CUSTOM',
                          badge: 'LOCAL',
                          systemPrompt: '',
                        ),
                        ctrl: ctrl,
                        manager: manager,
                        llm: llm,
                        onDelete: (m) => _confirmDelete(context, ctrl, llm, m),
                        onRemoveCustom: null,
                      ),

                    for (final model in filtered)
                      _ReactiveModelCard(
                        key: ValueKey(model.filename),
                        model: model,
                        ctrl: ctrl,
                        manager: manager,
                        llm: llm,
                        onDelete: (m) => _confirmDelete(context, ctrl, llm, m),
                        onRemoveCustom: model.isCustom
                            ? (m) => _confirmRemoveCustom(context, ctrl, llm, m)
                            : null,
                      ),
                  ],
                );
              }),
            ),
          ),
        ),
      ],
    );
  }

  Widget _curatedChip(BuildContext context, _CuratedFilter filter) {
    final selected = _curatedFilter == filter;
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 6, bottom: 6),
      child: FilterChip(
        label: Text(
          filter.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? context.onPrimaryFill : context.textM,
          ),
        ),
        selected: selected,
        onSelected: (_) => setState(() => _curatedFilter = filter),
        selectedColor: context.primaryFill,
        backgroundColor: context.bgCard,
        side: BorderSide(
          color: selected ? context.primaryFill : context.border,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  void _confirmDelete(
    BuildContext context,
    ModelController ctrl,
    LlmService llm,
    AiModelInfo model,
  ) {
    final isLoaded =
        llm.isLoaded.value && llm.loadedModelFilename == model.filename;
    final isLoading = llm.isLoadingModel.value &&
        llm.loadingModelFilename.value == model.filename;
    final extra = isLoading
        ? '\n\nThis model is currently loading. Deleting it will cancel the load.'
        : isLoaded
            ? '\n\nThis model is currently loaded and will be unloaded.'
            : '';
    final sizeInfo = model.sizeGb > 0
        ? ' (${model.sizeGb.toStringAsFixed(2)} GB will be freed)'
        : '';

    Get.dialog(
      AlertDialog(
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete Model File', style: TextStyle(color: context.text)),
        content: Text(
          'Delete ${model.name}?$sizeInfo$extra',
          style: TextStyle(color: context.textM),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('Cancel', style: TextStyle(color: context.textM)),
          ),
          ElevatedButton(
            onPressed: () {
              ctrl.deleteModel(model.filename);
              Get.back();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.redButtonFill,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmRemoveCustom(
    BuildContext context,
    ModelController ctrl,
    LlmService llm,
    AiModelInfo model,
  ) {
    final isLoaded =
        llm.isLoaded.value && llm.loadedModelFilename == model.filename;
    final isLoading = llm.isLoadingModel.value &&
        llm.loadingModelFilename.value == model.filename;
    final extra = isLoading
        ? '\n\nThis model is currently loading and will be cancelled.'
        : isLoaded
            ? '\n\nThis model is currently loaded and will be unloaded.'
            : '';

    Get.dialog(
      AlertDialog(
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Remove Custom Model',
          style: TextStyle(color: context.text),
        ),
        content: Text(
          'Remove "${model.name}" from your library?\nThis will also delete the downloaded file if any.$extra',
          style: TextStyle(color: context.textM),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('Cancel', style: TextStyle(color: context.textM)),
          ),
          ElevatedButton(
            onPressed: () {
              ctrl.deleteCustomModel(model);
              Get.back();
              Get.snackbar(
                'Removed',
                '${model.name} removed from library.',
                snackPosition: SnackPosition.BOTTOM,
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.redButtonFill,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Live Hugging Face Hub Browser Tab
// ═════════════════════════════════════════════════════════════════════════════

class _HfHubTab extends StatefulWidget {
  final ModelController modelCtrl;
  final ModelManager manager;

  const _HfHubTab({
    required this.modelCtrl,
    required this.manager,
  });

  @override
  State<_HfHubTab> createState() => _HfHubTabState();
}

class _HfHubTabState extends State<_HfHubTab> {
  late final HfCatalogService _hf;
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  HfCategoryFilter _category = HfCategoryFilter.all;
  HfSortOption _sort = HfSortOption.downloads;
  List<HfRepoSummary> _repos = const [];
  bool _loading = false;
  bool _hasFetchedOnce = false;
  String? _error;
  int _searchSeq = 0;

  @override
  void initState() {
    super.initState();
    _hf = Get.isRegistered<HfCatalogService>()
        ? Get.find<HfCatalogService>()
        : HfCatalogService();
    _runSearch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _runSearch();
    });
  }

  Future<void> _runSearch({bool forceRefresh = false}) async {
    final seq = ++_searchSeq;
    setState(() {
      _loading = true;
      _error = null;
    });

    final results = await _hf.searchModels(
      query: _searchCtrl.text,
      filter: _category,
      sort: _sort,
      limit: 30,
      forceRefresh: forceRefresh,
    );

    if (!mounted || seq != _searchSeq) return;
    final err = _hf.lastError.value;
    setState(() {
      _repos = results;
      _loading = false;
      _hasFetchedOnce = true;
      _error = err.isNotEmpty ? err : null;
    });
  }

  String _formatCount(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000.0).toStringAsFixed(1)}M';
    }
    if (count >= 1000) {
      return '${(count / 1000.0).toStringAsFixed(1)}K';
    }
    return count.toString();
  }

  void _openRepoFiles(HfRepoSummary repo) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _HfRepoFilesSheet(
        repo: repo,
        hf: _hf,
        modelCtrl: widget.modelCtrl,
        manager: widget.manager,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Search + sort row
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: _onSearchChanged,
                      onSubmitted: (_) => _runSearch(),
                      style: TextStyle(fontSize: 14, color: context.text),
                      decoration: InputDecoration(
                        hintText: 'Search Hugging Face GGUF models…',
                        hintStyle:
                            TextStyle(color: context.textD, fontSize: 13.5),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: context.textM,
                        ),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                tooltip: 'Clear search',
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: context.textM,
                                ),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  _runSearch();
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: context.bgCard,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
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
                          borderSide:
                              BorderSide(color: context.text, width: 1.2),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<HfSortOption>(
                    tooltip: 'Sort repositories',
                    initialValue: _sort,
                    color: context.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: context.border),
                    ),
                    onSelected: (option) {
                      setState(() => _sort = option);
                      _runSearch();
                    },
                    itemBuilder: (_) => [
                      for (final opt in HfSortOption.values)
                        PopupMenuItem<HfSortOption>(
                          value: opt,
                          child: Row(
                            children: [
                              Icon(
                                opt == _sort
                                    ? Icons.check_rounded
                                    : Icons.sort_rounded,
                                size: 16,
                                color: opt == _sort
                                    ? context.text
                                    : context.textD,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                opt.label,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: opt == _sort
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: context.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: context.bgCard,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: context.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.sort_rounded,
                            size: 18,
                            color: context.text,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _sort.label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: context.text,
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
        ),

        // Category chips
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final cat in HfCategoryFilter.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, top: 6, bottom: 6),
                      child: FilterChip(
                        label: Text(
                          cat.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: _category == cat
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: _category == cat
                                ? context.onPrimaryFill
                                : context.textM,
                          ),
                        ),
                        selected: _category == cat,
                        onSelected: (_) {
                          setState(() => _category = cat);
                          _runSearch();
                        },
                        selectedColor: context.primaryFill,
                        backgroundColor: context.bgCard,
                        side: BorderSide(
                          color: _category == cat
                              ? context.primaryFill
                              : context.border,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        showCheckmark: false,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),

        // Results area
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: _buildResults(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildResults(BuildContext context) {
    if (_loading) {
      final hasTheme = Get.isRegistered<ThemeController>();
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: hasTheme
              ? Obx(() {
                  final tc = Get.find<ThemeController>();
                  return OwnMindThinkingIndicator(
                    label: 'Searching Hugging Face Hub…',
                    mode: tc.indicatorMode.value,
                    style: tc.thinkingStyle.value,
                    facePack: tc.facePack.value,
                    mood: OwnMindFaceMood.curious,
                    size: 30,
                    color: context.text,
                  );
                })
              : OwnMindThinkingIndicator(
                  label: 'Searching Hugging Face Hub…',
                  mode: OwnMindIndicatorMode.face,
                  mood: OwnMindFaceMood.curious,
                  size: 30,
                  color: context.text,
                ),
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 40,
                color: context.textD,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: context.textM, fontSize: 13.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () => _runSearch(forceRefresh: true),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry Search'),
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
            ],
          ),
        ),
      );
    }

    if (_hasFetchedOnce && _repos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off_rounded, size: 40, color: context.textD),
              const SizedBox(height: 12),
              Text(
                'No matching GGUF repositories found.',
                style: TextStyle(color: context.textM, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Try a broader query or switch category to All.',
                style: TextStyle(color: context.textD, fontSize: 12.5),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: context.primaryFill,
      onRefresh: () => _runSearch(forceRefresh: true),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        itemCount: _repos.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '${_repos.length} repositories · sorted by ${_sort.label.toLowerCase()}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: context.textM,
                ),
              ),
            );
          }
          final repo = _repos[index - 1];
          return _buildRepoCard(context, repo);
        },
      ),
    );
  }

  Widget _buildRepoCard(BuildContext context, HfRepoSummary repo) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.border),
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
      child: InkWell(
        onTap: () => _openRepoFiles(repo),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Tags row
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (repo.estimatedParamsLabel.isNotEmpty)
                    _repoBadge(context, repo.estimatedParamsLabel, strong: true),
                  if (repo.isAbliterated)
                    _repoSemanticBadge(
                      context,
                      'ABLITERATED',
                      AppColors.red,
                      context.redText,
                    )
                  else if (repo.isUncensored)
                    _repoSemanticBadge(
                      context,
                      'UNCENSORED',
                      AppColors.red,
                      context.redText,
                    ),
                  if (repo.isCoding) _repoBadge(context, 'CODING'),
                  if (repo.isVision) _repoBadge(context, 'VISION'),
                ],
              ),
              if (repo.estimatedParamsLabel.isNotEmpty ||
                  repo.isUncensored ||
                  repo.isAbliterated ||
                  repo.isCoding ||
                  repo.isVision)
                const SizedBox(height: 10),

              Text(
                repo.name,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: context.text,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                repo.author.isNotEmpty ? repo.author : repo.id,
                style: TextStyle(fontSize: 12, color: context.textD),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Icon(Icons.download_rounded, size: 14, color: context.textM),
                  const SizedBox(width: 4),
                  Text(
                    _formatCount(repo.downloads),
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textM,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(width: 14),
                  Icon(
                    Icons.favorite_outline_rounded,
                    size: 13.5,
                    color: context.textM,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _formatCount(repo.likes),
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textM,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const Spacer(),
                  ElevatedButton.icon(
                    onPressed: () => _openRepoFiles(repo),
                    icon: const Icon(Icons.folder_open_rounded, size: 15),
                    label: const Text(
                      'View GGUF Files',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.primaryFill,
                      foregroundColor: context.onPrimaryFill,
                      elevation: 0,
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _repoBadge(
    BuildContext context,
    String text, {
    bool strong = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: strong ? context.bgHover : context.bgPanel,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: context.borderFaint),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
          color: strong ? context.text : context.textM,
        ),
      ),
    );
  }

  Widget _repoSemanticBadge(
    BuildContext context,
    String text,
    Color base,
    Color fg,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: base.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _HfRepoFilesSheet extends StatefulWidget {
  final HfRepoSummary repo;
  final HfCatalogService hf;
  final ModelController modelCtrl;
  final ModelManager manager;

  const _HfRepoFilesSheet({
    required this.repo,
    required this.hf,
    required this.modelCtrl,
    required this.manager,
  });

  @override
  State<_HfRepoFilesSheet> createState() => _HfRepoFilesSheetState();
}

class _HfRepoFilesSheetState extends State<_HfRepoFilesSheet> {
  List<HfGgufFile> _files = const [];
  bool _loading = true;
  bool _showAuxFiles = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  Future<void> _loadFiles({bool forceRefresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final files = await widget.hf.listRepoGgufFiles(
      widget.repo.id,
      forceRefresh: forceRefresh,
    );
    if (!mounted) return;
    final err = widget.hf.lastError.value;
    setState(() {
      _files = files;
      _loading = false;
      _error = err.isNotEmpty ? err : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final primaryFiles =
        _files.where((f) => !f.isMmproj && !f.isLora).toList();
    final auxFiles = _files.where((f) => f.isMmproj || f.isLora).toList();
    final visibleFiles = _showAuxFiles ? _files : primaryFiles;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: context.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.repo.name,
                          style: AppColors.serifStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: context.text,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.repo.id,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textD,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: context.textM),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: context.borderFaint),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
                child: OwnMindThinkingIndicator(
                  label: 'Loading GGUF files…',
                  mode: Get.isRegistered<ThemeController>()
                      ? Get.find<ThemeController>().indicatorMode.value
                      : OwnMindIndicatorMode.face,
                  style: Get.isRegistered<ThemeController>()
                      ? Get.find<ThemeController>().thinkingStyle.value
                      : OwnMindThinkingStyle.matrixSweep,
                  facePack: Get.isRegistered<ThemeController>()
                      ? Get.find<ThemeController>().facePack.value
                      : OwnMindFacePack.capsule,
                  mood: OwnMindFaceMood.loading,
                  size: 28,
                  color: context.text,
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      style: TextStyle(color: context.textM, fontSize: 13.5),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton.icon(
                      onPressed: () => _loadFiles(forceRefresh: true),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: context.primaryFill,
                        foregroundColor: context.onPrimaryFill,
                        elevation: 0,
                      ),
                    ),
                  ],
                ),
              )
            else if (_files.isEmpty)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'No .gguf files found in this repository\'s main branch.',
                  style: TextStyle(color: context.textM, fontSize: 13.5),
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              if (auxFiles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: Row(
                    children: [
                      Text(
                        '${primaryFiles.length} model files',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.textM,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () =>
                            setState(() => _showAuxFiles = !_showAuxFiles),
                        child: Text(
                          _showAuxFiles
                              ? 'Hide mmproj/LoRA (${auxFiles.length})'
                              : 'Show mmproj/LoRA (${auxFiles.length})',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textM,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                  itemCount: visibleFiles.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final file = visibleFiles[idx];
                    final isAux = file.isMmproj || file.isLora;
                    final isUnder1Gb =
                        file.sizeBytes > 0 && file.sizeBytes <= 1073741824;

                    return Obx(() {
                      final safeName = widget.manager.sanitizeFilename(file.filename);
                      final isDownloaded =
                          widget.manager.downloadedModels.contains(safeName);
                      final isDownloading =
                          widget.manager.activeDownloads.containsKey(safeName);

                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: context.bgCard,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: context.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (file.quant.isNotEmpty)
                                  _filePill(context, file.quant, strong: true),
                                if (isUnder1Gb && !isAux)
                                  _filePill(context, '< 1 GB'),
                                if (file.isMmproj)
                                  _filePill(context, 'MMPROJ (AUX)'),
                                if (file.isLora)
                                  _filePill(context, 'LORA / ADAPTER'),
                                if (file.sha256 != null &&
                                    file.sha256!.isNotEmpty)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.verified_user_outlined,
                                        size: 13,
                                        color: context.greenText,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        'sha256',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: context.greenText,
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              file.filename,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                fontFamily: 'monospace',
                                color: context.text,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text(
                                  '${file.sizeLabel} · ~${file.estimatedMinRamGb} GB RAM',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.textM,
                                  ),
                                ),
                                const Spacer(),
                                if (isDownloaded)
                                  OutlinedButton.icon(
                                    onPressed: () {
                                      Navigator.pop(context);
                                      widget.modelCtrl.loadModel(safeName);
                                    },
                                    icon: Icon(
                                      Icons.play_arrow_rounded,
                                      size: 16,
                                      color: context.greenText,
                                    ),
                                    label: Text(
                                      'Load',
                                      style: TextStyle(
                                        color: context.greenText,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(
                                        color: AppColors.green
                                            .withValues(alpha: 0.5),
                                      ),
                                      minimumSize: const Size(0, 40),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                  )
                                else if (isDownloading)
                                  TextButton.icon(
                                    onPressed: () =>
                                        widget.modelCtrl.cancelDownload(safeName),
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Downloading…'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: context.orangeText,
                                      minimumSize: const Size(0, 40),
                                    ),
                                  )
                                else
                                  ElevatedButton.icon(
                                    onPressed: () {
                                      Navigator.pop(context);
                                      widget.modelCtrl.addAndDownloadHfModel(
                                        widget.repo,
                                        file,
                                      );
                                    },
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Download',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: context.primaryFill,
                                      foregroundColor: context.onPrimaryFill,
                                      elevation: 0,
                                      minimumSize: const Size(0, 40),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    });
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _filePill(
    BuildContext context,
    String text, {
    bool strong = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: strong ? context.bgHover : context.bgPanel,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: context.borderFaint),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
          color: strong ? context.text : context.textM,
        ),
      ),
    );
  }
}

/// Isolated reactive wrapper so per-second loading/download ticks only rebuild
/// the affected card — never the whole catalog list or its animations.
class _ReactiveModelCard extends StatelessWidget {
  final AiModelInfo model;
  final ModelController ctrl;
  final ModelManager manager;
  final LlmService llm;
  final ValueChanged<AiModelInfo> onDelete;
  final ValueChanged<AiModelInfo>? onRemoveCustom;

  const _ReactiveModelCard({
    super.key,
    required this.model,
    required this.ctrl,
    required this.manager,
    required this.llm,
    required this.onDelete,
    required this.onRemoveCustom,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isActiveDownload =
          manager.activeDownloads.containsKey(model.filename);
      if (isActiveDownload) {
        // ignore: unused_local_variable
        final _ = manager.tick.value;
      }
      final dlState = manager.getDownloadState(model.filename);
      final isDl = manager.downloadedModels.contains(model.filename);
      final isThisLoaded =
          llm.isLoaded.value && llm.loadedModelFilename == model.filename;
      final isThisLoading = llm.isLoadingModel.value &&
          llm.loadingModelFilename.value == model.filename;
      final stalled = isThisLoading &&
          llm.isLoadingStalled.value &&
          !ctrl.stallDismissed.value;

      return ModelCard(
        model: model,
        isDownloaded: isDl,
        isCurrentlyDownloading: isActiveDownload,
        downloadState: dlState,
        isLoaded: isThisLoaded,
        isLoadingModel: isThisLoading,
        loadingStatusMsg: isThisLoading ? llm.loadingStatusMsg.value : '',
        loadingProgress: isThisLoading ? llm.loadingProgress.value : 0.0,
        loadingStage: isThisLoading ? llm.loadingStage.value : LoadStage.idle,
        loadingElapsedSeconds:
            isThisLoading ? llm.loadingElapsedSeconds.value : 0,
        isLoadingIndeterminate:
            isThisLoading ? llm.isLoadingIndeterminate.value : true,
        usedCpuFallback: isThisLoading ? llm.usedCpuFallback.value : false,
        isLoadingStalled: stalled,
        errorMessage: ctrl.getModelError(model.filename),
        inspection: ctrl.inspections[model.filename],
        onDownload: () => ctrl.downloadModel(model),
        onCancelDownload: () => ctrl.cancelDownload(model.filename),
        onLoad: () => ctrl.loadModel(model.filename),
        onDelete: () => onDelete(model),
        onRemoveCustom:
            onRemoveCustom != null ? () => onRemoveCustom!(model) : null,
        onCancelLoad: () => ctrl.cancelLoadModel(),
        onUnload: () => ctrl.unloadCurrentModel(),
        onDismissError: () => ctrl.clearModelError(model.filename),
        onKeepWaiting: () => ctrl.dismissStallWarning(),
        onTryEdge: () {
          ctrl.cancelLoadModel();
          ctrl.loadModel(model.filename, engineType: EngineType.edge);
        },
      );
    });
  }
}

/// Editorial top-bar Downloads button with live active badge/progress ring.
class _DownloadsButton extends StatelessWidget {
  final ModelManager manager;
  final ModelController ctrl;
  const _DownloadsButton({required this.manager, required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      manager.tick.value;
      final activeList =
          manager.activeDownloads.values.where((s) => s.isActive).toList();
      final isImporting = ctrl.isImportingModel.value;
      final activeCount = activeList.length + (isImporting ? 1 : 0);
      final pausedCount = manager.partialDownloads.length;

      final expected = activeList.fold<double>(
        0,
        (sum, s) => sum + (s.totalBytes > 0 ? s.totalBytes : 0),
      );
      final received =
          activeList.fold<double>(0, (sum, s) => sum + s.receivedBytes);
      final ringProgress =
          expected > 0 ? (received / expected).clamp(0.0, 1.0) : null;

      final semanticLabel = activeCount > 0
          ? 'Downloads, $activeCount active'
          : pausedCount > 0
              ? 'Downloads, $pausedCount paused'
              : 'Downloads';

      return Semantics(
        button: true,
        label: semanticLabel,
        child: Tooltip(
          message: semanticLabel,
          child: Material(
            color: activeCount > 0 ? context.bgPanel : context.bgCard,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: () => Get.to(() => const DownloadsScreen()),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: activeCount > 0 ? context.text : context.border,
                    width: activeCount > 0 ? 1.2 : 1.0,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (activeCount > 0)
                      SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          value: ringProgress,
                          strokeWidth: 2.2,
                          backgroundColor: context.border,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(context.text),
                        ),
                      ),
                    Icon(
                      Icons.download_rounded,
                      size: activeCount > 0 ? 15 : 19,
                      color: context.text,
                    ),
                    if (activeCount > 0)
                      Positioned(
                        top: 3,
                        right: 3,
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: context.primaryFill,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Center(
                            child: Text(
                              '$activeCount',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: context.onPrimaryFill,
                                height: 1.0,
                              ),
                            ),
                          ),
                        ),
                      )
                    else if (pausedCount > 0)
                      Positioned(
                        top: 7,
                        right: 7,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: context.orangeText,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Slim live strip shown below the tab switch only while downloads are active.
class _ActiveDownloadsBanner extends StatelessWidget {
  final ModelManager manager;
  final ModelController ctrl;
  const _ActiveDownloadsBanner({required this.manager, required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      manager.tick.value;
      final activeList =
          manager.activeDownloads.values.where((s) => s.isActive).toList();
      final isImporting = ctrl.isImportingModel.value;
      final count = activeList.length + (isImporting ? 1 : 0);
      if (count == 0) return const SizedBox.shrink();

      final received =
          activeList.fold<double>(0, (sum, s) => sum + s.receivedBytes);
      final expected = activeList.fold<double>(
        0,
        (sum, s) => sum + (s.totalBytes > 0 ? s.totalBytes : 0),
      );
      final speed =
          activeList.fold<double>(0, (sum, s) => sum + s.speedBytesPerSec);
      final hasExpected = expected > 0;
      final progress =
          hasExpected ? (received / expected).clamp(0.0, 1.0) : null;
      final pct = hasExpected ? (progress! * 100).round() : 0;

      final label = activeList.length == 1
          ? activeList.first.title
          : count == 1 && isImporting
              ? 'Importing local model…'
              : '$count downloads in progress';

      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Material(
              color: context.bgCard,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                onTap: () => Get.to(() => const DownloadsScreen()),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.border),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.downloading_rounded,
                            size: 18,
                            color: context.text,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: context.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (hasExpected)
                            Text(
                              '$pct%',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'monospace',
                                color: context.text,
                              ),
                            ),
                          if (speed > 0) ...[
                            const SizedBox(width: 6),
                            Text(
                              '${DownloadState.formatBytes(speed)}/s',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                                color: context.textM,
                              ),
                            ),
                          ],
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: context.textM,
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: context.bgPanel,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            context.primaryFill,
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
      );
    });
  }
}

/// Monochrome pill button for the import action
class _ImportButton extends StatelessWidget {
  final ModelController ctrl;
  const _ImportButton({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.primaryFill,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: () => _showImportOptions(context),
        borderRadius: BorderRadius.circular(22),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, size: 18, color: context.onPrimaryFill),
              const SizedBox(width: 4),
              Text(
                'Import',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.onPrimaryFill,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showImportOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: context.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                'Import Model',
                style: AppColors.serifStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: context.text,
                ),
              ),
              const SizedBox(height: 14),
              _importTile(
                context,
                icon: Icons.file_open_outlined,
                title: 'Import .gguf File',
                subtitle: 'Select a single local model file',
                onTap: () {
                  Navigator.pop(context);
                  ctrl.importModelFromFile();
                },
              ),
              _importTile(
                context,
                icon: Icons.folder_open_outlined,
                title: 'Import from Folder',
                subtitle: 'Scan a folder for .gguf files',
                onTap: () {
                  Navigator.pop(context);
                  ctrl.importFromDirectory();
                },
              ),
              _importTile(
                context,
                icon: Icons.link_rounded,
                title: 'Add from URL',
                subtitle: 'Download a .gguf model from an HTTPS URL',
                onTap: () {
                  Navigator.pop(context);
                  Get.dialog(_AddUrlDialog(ctrl: ctrl));
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _importTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: context.bgPanel,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.border),
        ),
        child: Icon(icon, color: context.text, size: 20),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: context.text,
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: context.textD, fontSize: 12),
      ),
      onTap: onTap,
    );
  }
}

/// Stateful dialog so TextEditingControllers dispose safely in `dispose()`
/// (after the route exit animation finishes) and HEAD probe shows a spinner.
class _AddUrlDialog extends StatefulWidget {
  final ModelController ctrl;
  const _AddUrlDialog({required this.ctrl});

  @override
  State<_AddUrlDialog> createState() => _AddUrlDialogState();
}

class _AddUrlDialogState extends State<_AddUrlDialog> {
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    final url = _urlCtrl.text.trim();
    if (name.isEmpty || url.isEmpty) {
      setState(() => _error = 'Please enter both a model name and HTTPS URL.');
      return;
    }
    if (!url.toLowerCase().startsWith('https://')) {
      setState(() => _error = 'URL must start with https://');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await widget.ctrl.addCustomUrlModel(name: name, url: url);
      if (mounted) Get.back();
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = ModelController.formatErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.bgCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        'Add Model from URL',
        style: TextStyle(color: context.text, fontWeight: FontWeight.w600),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              enabled: !_submitting,
              style: TextStyle(color: context.text, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Model Name',
                labelStyle: TextStyle(color: context.textM, fontSize: 13),
                hintText: 'e.g. Mistral 7B Uncensored',
                hintStyle: TextStyle(color: context.textD),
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
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              enabled: !_submitting,
              style: TextStyle(color: context.text, fontSize: 14),
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Download URL (HTTPS)',
                labelStyle: TextStyle(color: context.textM, fontSize: 13),
                hintText: 'https://huggingface.co/.../model.gguf',
                hintStyle: TextStyle(color: context.textD),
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
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(fontSize: 12, color: context.redText),
              ),
            ],
            if (_submitting) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.primaryFill,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Checking URL & model size…',
                      style: TextStyle(fontSize: 12, color: context.textM),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Get.back(),
          child: Text('Cancel', style: TextStyle(color: context.textM)),
        ),
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: context.primaryFill,
            foregroundColor: context.onPrimaryFill,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: _submitting
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.onPrimaryFill,
                  ),
                )
              : const Text('Add Model'),
        ),
      ],
    );
  }
}
