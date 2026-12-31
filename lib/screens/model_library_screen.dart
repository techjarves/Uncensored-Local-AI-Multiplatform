import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/model_controller.dart';
import '../models/ai_model_info.dart';
import '../services/inference/inference_engine.dart';
import '../services/llm_service.dart';
import '../services/model_manager.dart';
import '../theme/app_colors.dart';
import '../widgets/model_card.dart';

class ModelLibraryScreen extends StatelessWidget {
  final bool embedded;
  const ModelLibraryScreen({super.key, this.embedded = false});

  @override
  Widget build(BuildContext context) {
    if (embedded) {
      return const _ModelLibraryBody(showBackButton: false);
    }
    return Scaffold(
      backgroundColor: context.bg,
      body: const _ModelLibraryBody(showBackButton: true),
    );
  }
}

enum _Filter { all, downloaded, uncensored, custom }

class _ModelLibraryBody extends StatefulWidget {
  final bool showBackButton;
  const _ModelLibraryBody({this.showBackButton = false});

  @override
  State<_ModelLibraryBody> createState() => _ModelLibraryBodyState();
}

class _ModelLibraryBodyState extends State<_ModelLibraryBody> {
  _Filter _filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final ctrl = Get.find<ModelController>();
    final manager = Get.find<ModelManager>();
    final llm = Get.find<LlmService>();

    return Column(
      children: [
        // ── Top bar ──────────────────────────────────
        Container(
          padding: EdgeInsets.only(
            top: widget.showBackButton ? MediaQuery.of(context).padding.top : 0,
            left: 4,
            right: 4,
          ),
          decoration: BoxDecoration(
            color: context.bg,
            border: Border(
              bottom: BorderSide(color: context.border, width: 0.5),
            ),
          ),
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                if (widget.showBackButton)
                  IconButton(
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, color: context.text),
                    onPressed: () => Get.back(),
                  ),
                if (!widget.showBackButton) const SizedBox(width: 12),
                Text(
                  'Models',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: context.text,
                  ),
                ),
                const Spacer(),
                _ImportButton(ctrl: ctrl),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),

        // ── Filter chips ─────────────────────────────
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  _chip(context, 'All', _Filter.all),
                  _chip(context, 'Downloaded', _Filter.downloaded),
                  _chip(context, 'Uncensored', _Filter.uncensored),
                  _chip(context, 'Custom', _Filter.custom),
                ],
              ),
            ),
          ),
        ),

        // ── Body ─────────────────────────────────────
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Obx(() {
                final allCatalog = ctrl.catalog.toList();
                final downloaded = manager.downloadedModels.toList();
                final showLocal =
                    _filter == _Filter.all || _filter == _Filter.downloaded;

                // Compute uncatalogued local files BEFORE empty checks!
                final localOnly = showLocal
                    ? downloaded
                        .where((f) => !allCatalog.any((m) => m.filename == f))
                        .toList()
                    : <String>[];

                // Apply filter
                List<AiModelInfo> filtered;
                switch (_filter) {
                  case _Filter.downloaded:
                    filtered = allCatalog
                        .where((m) => downloaded.contains(m.filename))
                        .toList();
                    break;
                  case _Filter.uncensored:
                    filtered = allCatalog.where((m) => m.isUncensored).toList();
                    break;
                  case _Filter.custom:
                    filtered = allCatalog.where((m) => m.isCustom).toList();
                    break;
                  case _Filter.all:
                    filtered = allCatalog.toList();
                    break;
                }

                // Sort actually loaded model to the top.
                final loadedName = llm.isLoaded.value
                    ? llm.loadedModelFilename
                    : '';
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
                          size: 48,
                          color: context.textD,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'No models in catalog.',
                          style: TextStyle(color: context.textD, fontSize: 14),
                        ),
                      ],
                    ),
                  );
                }

                if (totalCount == 0) {
                  return Center(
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
                          'No models match this filter.',
                          style: TextStyle(color: context.textD, fontSize: 14),
                        ),
                      ],
                    ),
                  );
                }

                final countLabel =
                    '${_filter == _Filter.all ? "Available" : _filter.name[0].toUpperCase() + _filter.name.substring(1)} Models ($totalCount)';

                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    _sectionTitle(context, countLabel),
                    const SizedBox(height: 12),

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

                    // Catalog & custom models — each wrapped in its own Obx + ValueKey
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

                    const SizedBox(height: 24),
                  ],
                );
              }),
            ),
          ),
        ),
      ],
    );
  }

  Widget _chip(BuildContext context, String label, _Filter filter) {
    final selected = _filter == filter;
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
      child: FilterChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? Colors.white : context.textM,
          ),
        ),
        selected: selected,
        onSelected: (_) => setState(() => _filter = filter),
        selectedColor: AppColors.accentButtonFill,
        backgroundColor: context.bgPanel,
        side: BorderSide(
          color: selected ? AppColors.accentButtonFill : context.border,
        ),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: context.textM,
        letterSpacing: 0.3,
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
        backgroundColor: context.bgPanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete Model File', style: TextStyle(color: context.text)),
        content: Text(
          'Delete ${model.name}?$sizeInfo$extra',
          style: TextStyle(color: context.textM),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: Text('Cancel', style: TextStyle(color: context.textD)),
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
        backgroundColor: context.bgPanel,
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
            child: Text('Cancel', style: TextStyle(color: context.textD)),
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
      // Touch download tick only when this card is actively downloading.
      final isActiveDownload = manager.activeDownloads.containsKey(model.filename);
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

/// Pill button for the import action
class _ImportButton extends StatelessWidget {
  final ModelController ctrl;
  const _ImportButton({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.accentButtonFill,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: () => _showImportOptions(context),
        borderRadius: BorderRadius.circular(20),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, size: 18, color: Colors.white),
              SizedBox(width: 4),
              Text(
                'Import',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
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
                  color: context.textD,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                'Import Model',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: context.text,
                ),
              ),
              const SizedBox(height: 16),
              _importTile(
                context,
                icon: Icons.file_open_rounded,
                baseColor: AppColors.accent,
                fgColor: context.accentText,
                title: 'Import .gguf File',
                subtitle: 'Select a single model file',
                onTap: () {
                  Navigator.pop(context);
                  ctrl.importModelFromFile();
                },
              ),
              _importTile(
                context,
                icon: Icons.folder_open_rounded,
                baseColor: AppColors.green,
                fgColor: context.greenText,
                title: 'Import from Folder',
                subtitle: 'Scan folder for .gguf files',
                onTap: () {
                  Navigator.pop(context);
                  ctrl.importFromDirectory();
                },
              ),
              _importTile(
                context,
                icon: Icons.link_rounded,
                baseColor: AppColors.orange,
                fgColor: context.orangeText,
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
    required Color baseColor,
    required Color fgColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: baseColor.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: fgColor, size: 20),
      ),
      title: Text(title, style: TextStyle(color: context.text, fontSize: 15)),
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
      backgroundColor: context.bgPanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Add Model from URL',
        style: TextStyle(color: context.text),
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
                fillColor: context.bgInput,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: context.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: context.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppColors.accent),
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
                fillColor: context.bgInput,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: context.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: context.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppColors.accent),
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
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.accent,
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
          child: Text('Cancel', style: TextStyle(color: context.textD)),
        ),
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accentButtonFill,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Add Model'),
        ),
      ],
    );
  }
}
