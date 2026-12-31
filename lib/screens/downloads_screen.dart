import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/model_controller.dart';
import '../controllers/theme_controller.dart';
import '../models/ai_model_info.dart';
import '../models/download_state.dart';
import '../services/model_manager.dart';
import '../theme/app_colors.dart';
import '../widgets/ownmind_face.dart';

enum _DownloadsFilter {
  all('All'),
  active('Active'),
  paused('Paused'),
  completed('Completed'),
  failed('Failed');

  final String label;
  const _DownloadsFilter(this.label);
}

/// Dedicated page displaying all active downloads, active file imports,
/// paused/resumable `.part` files on disk, and recent session download history.
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  _DownloadsFilter _filter = _DownloadsFilter.all;
  late final ModelManager _manager;
  late final ModelController _modelCtrl;

  @override
  void initState() {
    super.initState();
    _manager = Get.find<ModelManager>();
    _modelCtrl = Get.find<ModelController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _manager.scanPartialDownloads();
    });
  }

  OwnMindIndicatorMode _indicatorMode() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().indicatorMode.value;
    }
    return OwnMindIndicatorMode.face;
  }

  OwnMindThinkingStyle _thinkingStyle() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().thinkingStyle.value;
    }
    return OwnMindThinkingStyle.matrixSweep;
  }

  OwnMindFacePack _facePack() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().facePack.value;
    }
    return OwnMindFacePack.capsule;
  }

  void _confirmDiscardPartial(PartialDownloadInfo item) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: context.border),
        ),
        title: Text(
          'Discard partial download?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: context.text,
          ),
        ),
        content: Text(
          'This removes ${item.downloadedStr} of saved data for ${item.title}. You will need to start from 0% next time.',
          style: TextStyle(fontSize: 13.5, color: context.textM, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Keep', style: TextStyle(color: context.textM)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _manager.deletePartialDownload(item.filename);
            },
            child: Text(
              'Discard',
              style: TextStyle(
                color: context.redText,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: context.bg,
      body: Obx(() {
        // Subscribe to live download progress ticks.
        _manager.tick.value;

        final activeList = _manager.activeDownloads.values
            .where((d) => d.isActive)
            .toList()
          ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
        final isImporting = _modelCtrl.isImportingModel.value;
        final partials = _manager.partialDownloads.toList();
        final partialNames = partials.map((p) => p.filename).toSet();

        final completedList = _manager.downloadHistory
            .where((h) => h.phase == DownloadPhase.completed)
            .toList();
        final failedList = _manager.downloadHistory
            .where(
              (h) =>
                  h.phase == DownloadPhase.failed ||
                  (h.phase == DownloadPhase.cancelled &&
                      !partialNames.contains(h.filename)),
            )
            .toList();

        final activeCount = activeList.length + (isImporting ? 1 : 0);
        final pausedCount = partials.length;
        final completedCount = completedList.length;
        final failedCount = failedList.length;
        final totalCount =
            activeCount + pausedCount + completedCount + failedCount;
        final hasHistory = completedCount > 0 || failedCount > 0;

        final showActive =
            _filter == _DownloadsFilter.all || _filter == _DownloadsFilter.active;
        final showPaused =
            _filter == _DownloadsFilter.all || _filter == _DownloadsFilter.paused;
        final showCompleted = _filter == _DownloadsFilter.all ||
            _filter == _DownloadsFilter.completed;
        final showFailed =
            _filter == _DownloadsFilter.all || _filter == _DownloadsFilter.failed;

        final visibleCount = (showActive ? activeCount : 0) +
            (showPaused ? pausedCount : 0) +
            (showCompleted ? completedCount : 0) +
            (showFailed ? failedCount : 0);

        return Column(
          children: [
            // ── Editorial top bar ─────────────────────────────
            Container(
              padding: EdgeInsets.fromLTRB(12, topInset, 12, 8),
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
                    _TopBarIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onPressed: () => Get.back(),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'Downloads',
                        style: AppColors.serifStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: context.text,
                          letterSpacing: -0.35,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (activeCount > 0) ...[
                      const SizedBox(width: 8),
                      Semantics(
                        liveRegion: true,
                        label: '$activeCount active downloads',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: context.primaryFill,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$activeCount active',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: context.onPrimaryFill,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    _TopBarIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: 'Refresh paused downloads',
                      onPressed: () => _manager.scanPartialDownloads(),
                    ),
                    if (hasHistory) ...[
                      const SizedBox(width: 6),
                      _TopBarIconButton(
                        icon: Icons.delete_sweep_outlined,
                        tooltip: 'Clear history',
                        onPressed: () => _manager.clearDownloadHistory(),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // ── Filter bar (visible when any item exists) ────
            if (totalCount > 0)
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Row(
                      children: [
                        _filterChip(_DownloadsFilter.all, totalCount),
                        const SizedBox(width: 8),
                        _filterChip(_DownloadsFilter.active, activeCount),
                        const SizedBox(width: 8),
                        _filterChip(_DownloadsFilter.paused, pausedCount),
                        const SizedBox(width: 8),
                        _filterChip(
                          _DownloadsFilter.completed,
                          completedCount,
                        ),
                        const SizedBox(width: 8),
                        _filterChip(_DownloadsFilter.failed, failedCount),
                      ],
                    ),
                  ),
                ),
              ),

            // ── Main body ────────────────────────────────────
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: visibleCount == 0
                      ? _buildEmptyState(context, hasAnyItems: totalCount > 0)
                      : ListView(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            16,
                            24 + bottomInset,
                          ),
                          children: [
                            if (showActive && activeList.isNotEmpty) ...[
                              _buildSummaryCard(context, activeList),
                              const SizedBox(height: 16),
                            ],
                            if (showActive &&
                                (isImporting || activeList.isNotEmpty)) ...[
                              _sectionHeader(
                                context,
                                'In Progress',
                                count: activeCount,
                              ),
                              const SizedBox(height: 8),
                              if (isImporting) _buildImportCard(context),
                              for (final state in activeList)
                                _buildActiveCard(context, state),
                              const SizedBox(height: 12),
                            ],
                            if (showPaused && partials.isNotEmpty) ...[
                              _sectionHeader(
                                context,
                                'Paused & Resumable',
                                count: pausedCount,
                              ),
                              const SizedBox(height: 8),
                              for (final part in partials)
                                _buildPartialCard(context, part),
                              const SizedBox(height: 12),
                            ],
                            if (showCompleted && completedList.isNotEmpty) ...[
                              _sectionHeader(
                                context,
                                'Completed',
                                count: completedCount,
                              ),
                              const SizedBox(height: 8),
                              for (final item in completedList)
                                _buildCompletedCard(context, item),
                              const SizedBox(height: 12),
                            ],
                            if (showFailed && failedList.isNotEmpty) ...[
                              _sectionHeader(
                                context,
                                'Failed & Cancelled',
                                count: failedCount,
                              ),
                              const SizedBox(height: 8),
                              for (final item in failedList)
                                _buildFailedCard(context, item),
                            ],
                          ],
                        ),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _filterChip(_DownloadsFilter f, int count) {
    final selected = _filter == f;
    return Semantics(
      selected: selected,
      button: true,
      label: '${f.label}, $count items',
      child: Material(
        color: selected ? context.primaryFill : context.bgCard,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: () => setState(() => _filter = f),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? context.primaryFill : context.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  f.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? context.onPrimaryFill : context.textM,
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? context.onPrimaryFill.withValues(alpha: 0.18)
                          : context.bgPanel,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: selected ? context.onPrimaryFill : context.text,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(
    BuildContext context,
    String title, {
    required int count,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: context.textD,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '· $count',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: context.textD,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(
    BuildContext context,
    List<DownloadState> activeList,
  ) {
    final received =
        activeList.fold<double>(0, (sum, s) => sum + s.receivedBytes);
    final expected = activeList.fold<double>(
      0,
      (sum, s) => sum + (s.totalBytes > 0 ? s.totalBytes : 0),
    );
    final speed =
        activeList.fold<double>(0, (sum, s) => sum + s.speedBytesPerSec);
    final hasExpected = expected > 0;
    final progress = hasExpected ? (received / expected).clamp(0.0, 1.0) : 0.0;
    final pct = (progress * 100).round();
    final anyDownloading =
        activeList.any((s) => s.phase == DownloadPhase.downloading);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.border),
        boxShadow: context.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              OwnMindStatusIcon(
                mode: _indicatorMode(),
                style: _thinkingStyle(),
                facePack: _facePack(),
                mood: OwnMindFaceMood.loading,
                size: 22,
                color: context.text,
                backgroundColor: context.bgCard,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      activeList.length == 1
                          ? 'Downloading 1 model'
                          : 'Downloading ${activeList.length} models',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      hasExpected
                          ? '${DownloadState.formatBytes(received)} of ${DownloadState.formatBytes(expected)}'
                          : DownloadState.formatBytes(received),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.textM,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasExpected)
                Text(
                  '$pct%',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    color: context.text,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: anyDownloading && hasExpected ? progress : null,
              minHeight: 7,
              backgroundColor: context.bgPanel,
              valueColor: AlwaysStoppedAnimation<Color>(context.primaryFill),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.speed_rounded, size: 15, color: context.textM),
              const SizedBox(width: 5),
              Text(
                speed > 0
                    ? '${DownloadState.formatBytes(speed)}/s'
                    : (anyDownloading ? 'Calculating…' : 'Preparing…'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  fontFamily: 'monospace',
                  color: context.textM,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _manager.cancelAllDownloads(),
                icon: Icon(
                  Icons.pause_circle_outline_rounded,
                  size: 16,
                  color: context.text,
                ),
                label: Text(
                  'Pause all',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: context.text,
                  ),
                ),
                style: TextButton.styleFrom(
                  backgroundColor: context.bgPanel,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: BorderSide(color: context.border),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImportCard(BuildContext context) {
    final name = _modelCtrl.importFilename.value ?? 'Local GGUF Model';
    final msg = _modelCtrl.importStatusMsg.value;
    final progress = _modelCtrl.importProgress.value;
    final pct = (progress * 100).round();

    return _cardShell(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _iconBadge(context, Icons.file_download_outlined, context.text),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      msg.isNotEmpty ? msg : 'Importing local file…',
                      style: TextStyle(fontSize: 12, color: context.textM),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _statusPill(context, 'IMPORTING', context.text, context.bgPanel),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress > 0 ? progress.clamp(0.0, 1.0) : null,
              minHeight: 6,
              backgroundColor: context.bgPanel,
              valueColor: AlwaysStoppedAnimation<Color>(context.primaryFill),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                pct > 0 ? '$pct%' : 'Copying…',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace',
                  color: context.textM,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => _modelCtrl.cancelImport(),
                style: TextButton.styleFrom(
                  foregroundColor: context.redText,
                  minimumSize: const Size(0, 36),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActiveCard(BuildContext context, DownloadState state) {
    final (phaseLabel, phaseColor) = switch (state.phase) {
      DownloadPhase.connecting => ('CONNECTING', context.textM),
      DownloadPhase.resuming => ('RESUMING', context.orangeText),
      DownloadPhase.verifying => ('VERIFYING', context.orangeText),
      _ => ('DOWNLOADING', context.greenText),
    };
    final isIndeterminate = state.isConnecting ||
        state.isVerifying ||
        (state.totalBytes <= 0 && state.receivedBytes <= 0);
    final pct = state.percent.toStringAsFixed(state.percent >= 10 ? 0 : 1);

    return _cardShell(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _iconBadge(
                context,
                state.isVerifying
                    ? Icons.verified_user_outlined
                    : Icons.downloading_rounded,
                context.text,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                        letterSpacing: -0.15,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _subtitleFor(
                        filename: state.filename,
                        repoId: state.repoId,
                        quant: state.quant,
                      ),
                      style: TextStyle(fontSize: 11.5, color: context.textD),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _statusPill(
                context,
                phaseLabel,
                phaseColor,
                phaseColor.withValues(alpha: 0.12),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: isIndeterminate ? null : state.progress,
              minHeight: 6,
              backgroundColor: context.bgPanel,
              valueColor: AlwaysStoppedAnimation<Color>(context.primaryFill),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      state.totalBytes > 0
                          ? '${state.downloadedStr} / ${state.totalStr}'
                          : state.downloadedStr,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: context.text,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (!isIndeterminate && state.totalBytes > 0)
                      Text(
                        '$pct%',
                        style: TextStyle(
                          fontSize: 12,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: context.text,
                        ),
                      ),
                    if (state.speedBytesPerSec > 0)
                      Text(
                        state.speedStr,
                        style: TextStyle(
                          fontSize: 12,
                          fontFamily: 'monospace',
                          color: context.textM,
                        ),
                      ),
                    if (state.eta.inSeconds > 0)
                      Text(
                        'ETA ${state.etaStr}',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.textD,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _modelCtrl.cancelDownload(state.filename),
                icon: const Icon(Icons.pause_rounded, size: 16),
                label: const Text('Pause'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.text,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  side: BorderSide(color: context.border),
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
  }

  Widget _buildPartialCard(BuildContext context, PartialDownloadInfo item) {
    final hasTotal = item.totalBytes > 0;
    final pct = item.percent.toStringAsFixed(item.percent >= 10 ? 0 : 1);

    return _cardShell(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _iconBadge(
                context,
                Icons.pause_circle_outline_rounded,
                context.orangeText,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                        letterSpacing: -0.15,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _subtitleFor(
                        filename: item.filename,
                        repoId: item.modelInfo?.repoId,
                        quant: item.modelInfo?.quant,
                      ),
                      style: TextStyle(fontSize: 11.5, color: context.textD),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _statusPill(
                context,
                'PAUSED',
                context.orangeText,
                AppColors.orange.withValues(alpha: 0.14),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: hasTotal ? item.progress : 0.0,
              minHeight: 6,
              backgroundColor: context.bgPanel,
              valueColor: AlwaysStoppedAnimation<Color>(context.orangeText),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  hasTotal
                      ? '${item.downloadedStr} / ${item.totalStr} · $pct%'
                      : '${item.downloadedStr} saved on disk',
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: context.textM,
                  ),
                ),
              ),
              Tooltip(
                message: 'Discard partial file',
                child: IconButton(
                  onPressed: () => _confirmDiscardPartial(item),
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 19,
                    color: context.redText,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(44, 44),
                  ),
                ),
              ),
              if (item.canResume) ...[
                const SizedBox(width: 4),
                ElevatedButton.icon(
                  onPressed: () => _modelCtrl.downloadModel(item.modelInfo!),
                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                  label: const Text('Resume'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.primaryFill,
                    foregroundColor: context.onPrimaryFill,
                    elevation: 0,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCompletedCard(BuildContext context, DownloadState item) {
    final isDownloaded = _manager.downloadedModels.contains(item.filename);
    return _cardShell(
      context,
      child: Row(
        children: [
          _iconBadge(
            context,
            Icons.check_circle_outline_rounded,
            context.greenText,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: context.text,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.totalBytes > 0 ? item.totalStr : item.downloadedStr} · Verified GGUF',
                  style: TextStyle(fontSize: 12, color: context.textM),
                ),
              ],
            ),
          ),
          if (isDownloaded) ...[
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: () => _modelCtrl.loadModel(item.filename),
              style: ElevatedButton.styleFrom(
                backgroundColor: context.primaryFill,
                foregroundColor: context.onPrimaryFill,
                elevation: 0,
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Load',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
          IconButton(
            tooltip: 'Dismiss',
            onPressed: () => _manager.removeFromDownloadHistory(item.filename),
            icon: Icon(Icons.close_rounded, size: 18, color: context.textD),
            style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
          ),
        ],
      ),
    );
  }

  Widget _buildFailedCard(BuildContext context, DownloadState item) {
    final isCancelled = item.phase == DownloadPhase.cancelled;
    final accent = isCancelled ? context.textM : context.redText;
    final AiModelInfo? model = item.modelInfo;

    return _cardShell(
      context,
      borderColor: isCancelled
          ? context.border
          : AppColors.red.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _iconBadge(
                context,
                isCancelled
                    ? Icons.cancel_outlined
                    : Icons.error_outline_rounded,
                accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.text,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isCancelled
                          ? 'Cancelled'
                          : ModelController.formatErrorMessage(
                              item.errorMessage ?? 'Download failed.',
                            ),
                      style: TextStyle(fontSize: 12, color: accent),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: () =>
                    _manager.removeFromDownloadHistory(item.filename),
                icon: Icon(Icons.close_rounded, size: 18, color: context.textD),
                style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
              ),
            ],
          ),
          if (model != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: () => _modelCtrl.downloadModel(model),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Retry'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.text,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  side: BorderSide(color: context.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context, {
    required bool hasAnyItems,
  }) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: context.bgPanel,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: context.border),
            ),
            child: Icon(
              Icons.download_done_rounded,
              size: 30,
              color: context.textM,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            hasAnyItems ? 'Nothing in ${_filter.label}' : 'No active downloads',
            style: AppColors.serifStyle(
              fontSize: 22,
              fontWeight: FontWeight.w500,
              color: context.text,
              letterSpacing: -0.3,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            hasAnyItems
                ? 'Switch to All to see your other downloads and paused files.'
                : 'Any model you download from Curated or Hugging Face Hub will appear here with live progress, speed, and pause/resume controls.',
            style: TextStyle(
              fontSize: 13.5,
              color: context.textM,
              height: 1.5,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: hasAnyItems
                ? () => setState(() => _filter = _DownloadsFilter.all)
                : () => Get.back(),
            icon: Icon(
              hasAnyItems ? Icons.filter_list_off_rounded : Icons.explore_outlined,
              size: 17,
            ),
            label: Text(hasAnyItems ? 'Show All' : 'Browse Models'),
            style: ElevatedButton.styleFrom(
              backgroundColor: context.primaryFill,
              foregroundColor: context.onPrimaryFill,
              elevation: 0,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardShell(
    BuildContext context, {
    required Widget child,
    Color? borderColor,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? context.border),
        boxShadow: context.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.025),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: child,
    );
  }

  Widget _iconBadge(BuildContext context, IconData icon, Color color) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: context.bgPanel,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: context.borderFaint),
      ),
      child: Icon(icon, size: 19, color: color),
    );
  }

  Widget _statusPill(
    BuildContext context,
    String text,
    Color fg,
    Color bg,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: fg,
        ),
      ),
    );
  }

  String _subtitleFor({
    required String filename,
    String? repoId,
    String? quant,
  }) {
    final parts = <String>[];
    if (quant != null && quant.isNotEmpty) parts.add(quant);
    if (repoId != null && repoId.isNotEmpty) {
      parts.add(repoId);
    } else {
      parts.add(filename);
    }
    return parts.join(' · ');
  }
}

class _TopBarIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _TopBarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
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
}
