import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:percent_indicator/linear_percent_indicator.dart';

import '../models/ai_model_info.dart';
import '../models/download_state.dart';
import '../routes/app_routes.dart';
import '../services/inference/inference_engine.dart';
import '../theme/app_colors.dart';

class ModelCard extends StatelessWidget {
  final AiModelInfo model;
  final bool isDownloaded;
  final bool isCurrentlyDownloading;
  final DownloadState? downloadState;
  final bool isLoaded;
  final bool isLoadingModel;
  final String loadingStatusMsg;
  final double loadingProgress;
  final LoadStage loadingStage;
  final int loadingElapsedSeconds;
  final bool isLoadingIndeterminate;
  final bool usedCpuFallback;
  final bool isLoadingStalled;
  final String? errorMessage;
  final ModelInspectionResult? inspection;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;
  final VoidCallback onLoad;
  final VoidCallback onDelete;
  final VoidCallback? onRemoveCustom;
  final VoidCallback? onCancelLoad;
  final VoidCallback? onUnload;
  final VoidCallback? onDismissError;
  final VoidCallback? onTryEdge;
  final VoidCallback? onKeepWaiting;

  const ModelCard({
    super.key,
    required this.model,
    required this.isDownloaded,
    required this.isCurrentlyDownloading,
    this.downloadState,
    required this.isLoaded,
    required this.isLoadingModel,
    this.loadingStatusMsg = '',
    this.loadingProgress = 0.0,
    this.loadingStage = LoadStage.idle,
    this.loadingElapsedSeconds = 0,
    this.isLoadingIndeterminate = true,
    this.usedCpuFallback = false,
    this.isLoadingStalled = false,
    this.errorMessage,
    this.inspection,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onLoad,
    required this.onDelete,
    this.onRemoveCustom,
    this.onCancelLoad,
    this.onUnload,
    this.onDismissError,
    this.onTryEdge,
    this.onKeepWaiting,
  });

  static String _fmtElapsed(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get _sizeLabel {
    if (model.sizeGb <= 0) return 'Unknown size';
    return '${model.sizeGb.toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final orangeInk = context.orangeText;
    final greenInk = context.greenText;
    final hasError = errorMessage != null && errorMessage!.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isLoaded
            ? AppColors.accent.withValues(alpha: 0.05)
            : context.bgPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasError
              ? AppColors.red.withValues(alpha: 0.5)
              : isLoaded
                  ? AppColors.accent.withValues(alpha: 0.5)
                  : isLoadingModel
                      ? AppColors.orange.withValues(alpha: 0.5)
                      : isCurrentlyDownloading
                          ? AppColors.orange.withValues(alpha: 0.4)
                          : context.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header row ────────────────────────────────────────
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _labelBadge(context, model.label, model.isUncensored),
                if (model.badge.isNotEmpty) _accentBadge(context, model.badge),
                if (inspection != null)
                  _inspectionBadge(context, inspection!),
                if (isLoaded)
                  _statusBadge(
                    'LOADED',
                    AppColors.green,
                    greenInk,
                    Icons.check_circle,
                  ),
                if (isLoadingModel)
                  _statusBadge(
                    'LOADING',
                    AppColors.orange,
                    orangeInk,
                    Icons.hourglass_top_rounded,
                  ),
                if (isCurrentlyDownloading)
                  _statusBadge(
                    downloadState?.isVerifying == true
                        ? 'VERIFYING'
                        : (downloadState == null || downloadState!.isConnecting)
                            ? 'CONNECTING'
                            : downloadState!.isResuming
                                ? 'RESUMING'
                                : 'DOWNLOADING',
                    AppColors.orange,
                    orangeInk,
                    downloadState?.isVerifying == true
                        ? Icons.verified_user_outlined
                        : Icons.downloading_rounded,
                  ),
              ],
            ),

            const SizedBox(height: 12),

            // ── Model name ────────────────────────────────────────
            Text(
              model.name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: context.text,
              ),
            ),

            const SizedBox(height: 6),

            // ── Size and RAM ──────────────────────────────────────
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.storage_rounded, size: 14, color: context.textD),
                    const SizedBox(width: 4),
                    Text(
                      _sizeLabel,
                      style: TextStyle(fontSize: 12, color: context.textM),
                    ),
                  ],
                ),
                if (model.minRamGb > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.memory_rounded, size: 14, color: context.textD),
                      const SizedBox(width: 4),
                      Text(
                        'Min ${model.minRamGb} GB RAM',
                        style: TextStyle(fontSize: 12, color: context.textM),
                      ),
                    ],
                  ),
                if (isDownloaded && !isCurrentlyDownloading)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded, size: 14, color: greenInk),
                      const SizedBox(width: 4),
                      Text(
                        'Downloaded',
                        style: TextStyle(
                          fontSize: 12,
                          color: greenInk,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
              ],
            ),

            // ── Dismissible inline error banner ───────────────────
            if (hasError && !isLoadingModel && !isCurrentlyDownloading) ...[
              const SizedBox(height: 12),
              _buildErrorBanner(context, errorMessage!),
            ],

            const SizedBox(height: 16),

            // ── Loading progress ──────────────────────────────────
            if (isLoadingModel) ...[
              _buildLoadingProgress(context),
              const SizedBox(height: 8),
            ],

            // ── Download progress with honest phases ──────────────
            if (isCurrentlyDownloading) ...[
              _buildDownloadProgress(context, downloadState),
              const SizedBox(height: 8),
            ],

            // ── Action buttons ────────────────────────────────────
            if (!isCurrentlyDownloading && !isLoadingModel)
              _buildActions(context),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    final redInk = context.redText;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.red.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 16, color: redInk),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.text,
                    height: 1.35,
                  ),
                ),
              ),
              if (onDismissError != null)
                IconButton(
                  tooltip: 'Dismiss error',
                  onPressed: onDismissError,
                  icon: Icon(Icons.close_rounded, size: 16, color: context.textM),
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: isDownloaded ? onLoad : onDownload,
                style: TextButton.styleFrom(
                  foregroundColor: redInk,
                  minimumSize: const Size(48, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('Retry', style: TextStyle(fontSize: 12)),
              ),
              TextButton.icon(
                onPressed: () => Get.toNamed(AppRoutes.logs),
                style: TextButton.styleFrom(
                  foregroundColor: context.textM,
                  minimumSize: const Size(48, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.article_outlined, size: 15),
                label: const Text('View Logs', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingProgress(BuildContext context) {
    final orangeInk = context.orangeText;
    final showIndeterminate = isLoadingIndeterminate || loadingProgress <= 0.0;
    final elapsedText = _fmtElapsed(loadingElapsedSeconds);
    final stageText = loadingStatusMsg.isNotEmpty
        ? loadingStatusMsg
        : _defaultStageLabel(loadingStage);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Honest progress bar: indeterminate when native backend has no %
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: showIndeterminate ? null : loadingProgress.clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: context.border,
            valueColor: const AlwaysStoppedAnimation(AppColors.orange),
          ),
        ),
        const SizedBox(height: 10),

        // Status row
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.orange.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                elapsedText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'monospace',
                  color: orangeInk,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                stageText,
                style: TextStyle(fontSize: 12, color: context.textM),
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
              ),
            ),
            if (onCancelLoad != null)
              TextButton.icon(
                onPressed: onCancelLoad,
                style: TextButton.styleFrom(
                  foregroundColor: context.redText,
                  minimumSize: const Size(64, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                icon: const Icon(Icons.stop_circle_outlined, size: 16),
                label: const Text(
                  'Stop',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),

        if (usedCpuFallback || loadingStage == LoadStage.fallingBackToCpu) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 14, color: orangeInk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'GPU load failed — falling back to CPU (safe mode).',
                  style: TextStyle(fontSize: 11, color: orangeInk),
                ),
              ),
            ],
          ),
        ],

        if (loadingElapsedSeconds >= 20 && !isLoadingStalled) ...[
          const SizedBox(height: 6),
          Text(
            'Large models can take 30–90 seconds on mobile RAM.',
            style: TextStyle(
              fontSize: 11,
              color: context.textD,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],

        if (isLoadingStalled) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.orange.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Taking longer than expected (>60s).',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: orangeInk,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (onKeepWaiting != null)
                      OutlinedButton(
                        onPressed: onKeepWaiting,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          foregroundColor: context.text,
                          side: BorderSide(color: context.border),
                        ),
                        child: const Text('Keep Waiting',
                            style: TextStyle(fontSize: 12)),
                      ),
                    if (onCancelLoad != null)
                      OutlinedButton(
                        onPressed: onCancelLoad,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          foregroundColor: context.redText,
                          side: BorderSide(
                            color: AppColors.red.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Text('Cancel',
                            style: TextStyle(fontSize: 12)),
                      ),
                    if (onTryEdge != null)
                      ElevatedButton(
                        onPressed: onTryEdge,
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          backgroundColor: AppColors.orange,
                          foregroundColor: AppColors.onOrange,
                          elevation: 0,
                        ),
                        child: const Text('Try Edge (CPU)',
                            style: TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  String _defaultStageLabel(LoadStage stage) {
    return switch (stage) {
      LoadStage.idle => 'Loading…',
      LoadStage.unloadingPrevious => 'Unloading previous model…',
      LoadStage.inspecting => 'Inspecting GGUF header…',
      LoadStage.allocating => 'Allocating memory…',
      LoadStage.loadingWeights => 'Loading weights…',
      LoadStage.fallingBackToCpu => 'GPU failed — retrying on CPU…',
      LoadStage.warmingUp => 'Warming up…',
      LoadStage.ready => 'Ready',
      LoadStage.cancelled => 'Cancelled',
      LoadStage.failed => 'Failed',
    };
  }

  Widget _buildDownloadProgress(BuildContext context, DownloadState? ds) {
    final accentInk = context.accentText;

    // Handle null downloadState or indeterminate phases honestly.
    final isConnecting = ds == null || ds.isConnecting;
    final isResuming = ds != null && ds.isResuming;
    final isVerifying = ds != null && ds.isVerifying;

    if (isConnecting || isResuming || isVerifying) {
      final phaseText = isVerifying
          ? 'Verifying GGUF & SHA-256…'
          : isResuming
              ? 'Resuming download…'
              : 'Connecting…';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: null,
              minHeight: 6,
              backgroundColor: context.border,
              valueColor: const AlwaysStoppedAnimation(AppColors.accent),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(AppColors.accent),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  phaseText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: accentInk,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: onCancelDownload,
                style: TextButton.styleFrom(
                  foregroundColor: context.redText,
                  minimumSize: const Size(64, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.close_rounded, size: 16),
                label: const Text('Cancel', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Determinate download bar
        LinearPercentIndicator(
          lineHeight: 6,
          percent: ds.progress.clamp(0.0, 1.0),
          backgroundColor: context.border,
          linearGradient: const LinearGradient(
            colors: [AppColors.accent, Color(0xFF8B5CF6)],
          ),
          barRadius: const Radius.circular(3),
          padding: EdgeInsets.zero,
          animation: false,
        ),
        const SizedBox(height: 8),

        // Stats row
        Row(
          children: [
            Text(
              '${ds.percent.toStringAsFixed(1)}%',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: accentInk,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '⚡ ${ds.speedStr}',
                style: TextStyle(fontSize: 11, color: accentInk),
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: onCancelDownload,
              style: TextButton.styleFrom(
                foregroundColor: context.redText,
                minimumSize: const Size(64, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.close_rounded, size: 16),
              label: const Text('Cancel', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 4),

        // Stats detail row
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              '${ds.downloadedStr} / ${ds.totalStr}',
              style: TextStyle(fontSize: 11, color: context.textM),
            ),
            if (ds.totalBytes > ds.receivedBytes)
              Text(
                '${ds.remainingStr} left',
                style: TextStyle(fontSize: 11, color: context.textD),
              ),
            if (ds.speedBytesPerSec > 0 && ds.totalBytes > ds.receivedBytes)
              Text(
                'ETA: ${ds.etaStr}',
                style: TextStyle(fontSize: 11, color: context.textD),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildActions(BuildContext context) {
    final greenInk = context.greenText;
    final orangeInk = context.orangeText;

    final Widget removeIcon = IconButton(
      onPressed: onRemoveCustom,
      icon: const Icon(Icons.remove_circle_outline, size: 20),
      color: context.redText,
      tooltip: 'Remove from library',
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    );

    return Row(
      children: [
        if (!isDownloaded) ...[
          Expanded(
            child: ElevatedButton.icon(
              onPressed: onDownload,
              icon: const Icon(Icons.download_rounded, size: 16),
              label: Text(
                model.sizeGb > 0
                    ? 'Download (${model.sizeGb.toStringAsFixed(2)} GB)'
                    : 'Download',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    context.isDark ? context.text : AppColors.accentButtonFill,
                foregroundColor: context.isDark ? context.bg : Colors.white,
                elevation: 0,
                minimumSize: const Size(0, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          if (model.isCustom && onRemoveCustom != null) ...[
            const SizedBox(width: 8),
            removeIcon,
          ],
        ],

        if (isDownloaded && !isLoaded) ...[
          Expanded(
            child: ElevatedButton.icon(
              onPressed: onLoad,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Load Model'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.greenButtonFill,
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size(0, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (model.isCustom && onRemoveCustom != null)
            removeIcon
          else
            IconButton(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              color: context.textD,
              tooltip: 'Delete model file',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            ),
        ],

        if (isDownloaded && isLoaded) ...[
          Expanded(
            child: OutlinedButton.icon(
              onPressed: null,
              icon: Icon(Icons.check_circle_rounded, size: 16, color: greenInk),
              label: Text('Active', style: TextStyle(color: greenInk)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: greenInk),
                minimumSize: const Size(0, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (onUnload != null)
            Tooltip(
              message: 'Unload model from memory',
              child: Material(
                color: AppColors.orange.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  onTap: onUnload,
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: Icon(
                        Icons.eject_rounded,
                        size: 20,
                        color: orangeInk,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (model.isCustom && onRemoveCustom != null) ...[
            const SizedBox(width: 8),
            removeIcon,
          ],
        ],
      ],
    );
  }

  Widget _labelBadge(BuildContext context, String label, bool isUncensored) {
    final bg = isUncensored ? AppColors.uncensored : AppColors.standard;
    final fg = isUncensored ? context.uncensoredText : context.standardText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: fg,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _accentBadge(BuildContext context, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: context.accentText,
        ),
      ),
    );
  }

  Widget _inspectionBadge(BuildContext context, ModelInspectionResult insp) {
    final isBad = !insp.isValidGguf ||
        insp.compatibility == ModelCompatibilityLabel.unsupported ||
        insp.compatibility == ModelCompatibilityLabel.insufficientResources;
    final isWarn = insp.compatibility == ModelCompatibilityLabel.experimental ||
        insp.isMoe;
    final bg = isBad
        ? AppColors.red
        : isWarn
            ? AppColors.orange
            : AppColors.green;
    final fg = isBad
        ? context.redText
        : isWarn
            ? context.orangeText
            : context.greenText;
    final quant = insp.quantizationLabel != null
        ? ' • ${insp.quantizationLabel}'
        : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '${insp.compatibility.text}$quant',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  Widget _statusBadge(
    String text,
    Color bgBase,
    Color fgColor,
    IconData icon,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgBase.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fgColor),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }
}
