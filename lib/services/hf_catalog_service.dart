import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/ai_model_info.dart';
import 'log_service.dart';

/// Sort options supported by the Hugging Face Hub models API.
enum HfSortOption {
  downloads,
  likes,
  trending,
  recent;

  String get apiValue => switch (this) {
        HfSortOption.downloads => 'downloads',
        HfSortOption.likes => 'likes',
        HfSortOption.trending => 'trendingScore',
        HfSortOption.recent => 'lastModified',
      };

  String get label => switch (this) {
        HfSortOption.downloads => 'Downloads',
        HfSortOption.likes => 'Likes',
        HfSortOption.trending => 'Trending',
        HfSortOption.recent => 'Recent',
      };
}

/// High-level browse categories for filtering Hugging Face GGUF repositories.
enum HfCategoryFilter {
  all,
  under1Gb,
  uncensored,
  abliterated,
  coding,
  vision,
  small,
  medium,
  large;

  String get label => switch (this) {
        HfCategoryFilter.all => 'All',
        HfCategoryFilter.under1Gb => '<1 GB',
        HfCategoryFilter.uncensored => 'Uncensored',
        HfCategoryFilter.abliterated => 'Abliterated',
        HfCategoryFilter.coding => 'Coding',
        HfCategoryFilter.vision => 'Vision',
        HfCategoryFilter.small => 'Small',
        HfCategoryFilter.medium => 'Medium',
        HfCategoryFilter.large => 'Large',
      };
}

/// Lightweight summary of a Hugging Face model repository containing GGUF files.
class HfRepoSummary {
  final String id;
  final String author;
  final String name;
  final int downloads;
  final int likes;
  final List<String> tags;
  final DateTime? lastModified;
  final String? pipelineTag;
  final bool gated;
  final bool isUncensored;
  final bool isAbliterated;
  final bool isCoding;
  final bool isVision;
  final String estimatedParamsLabel;

  const HfRepoSummary({
    required this.id,
    required this.author,
    required this.name,
    this.downloads = 0,
    this.likes = 0,
    this.tags = const [],
    this.lastModified,
    this.pipelineTag,
    this.gated = false,
    this.isUncensored = false,
    this.isAbliterated = false,
    this.isCoding = false,
    this.isVision = false,
    this.estimatedParamsLabel = '',
  });

  static final RegExp _paramCountRegex = RegExp(
    r'(?:^|[^a-z0-9])(\d+(?:\.\d+)?)\s*(b|m)(?:[^a-z0-9]|$)',
    caseSensitive: false,
  );

  /// Estimates parameter count in billions (e.g. `0.5` for `500M` / `0.5B`).
  static double? extractParamBillions(String text) {
    final matches = _paramCountRegex.allMatches(text);
    for (final match in matches) {
      final rawNum = match.group(1);
      final unit = match.group(2)?.toLowerCase();
      if (rawNum == null || unit == null) continue;
      final value = double.tryParse(rawNum);
      if (value == null || value <= 0) continue;
      // Avoid matching quant labels like Q4 or year tags like 2025.
      final billions = unit == 'm' ? value / 1000.0 : value;
      if (billions >= 0.05 && billions <= 1000.0) {
        return billions;
      }
    }
    return null;
  }

  static String formatParamsLabel(double? billions) {
    if (billions == null) return '';
    if (billions < 1.0) {
      final m = (billions * 1000).round();
      if (m % 100 == 0 || m >= 100) {
        return '${billions.toStringAsFixed(billions < 0.2 ? 2 : 1)}B';
      }
      return '${m}M';
    }
    final isWhole = (billions - billions.roundToDouble()).abs() < 0.05;
    return isWhole ? '${billions.round()}B' : '${billions.toStringAsFixed(1)}B';
  }

  factory HfRepoSummary.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'] ?? json['modelId'];
    final id = rawId is String ? rawId.trim() : '';
    final slashIdx = id.indexOf('/');
    final author = slashIdx > 0 ? id.substring(0, slashIdx) : '';
    final name = slashIdx > 0 ? id.substring(slashIdx + 1) : id;

    final rawDownloads = json['downloads'];
    final downloads =
        rawDownloads is num && rawDownloads.isFinite && rawDownloads >= 0
            ? rawDownloads.toInt()
            : 0;

    final rawLikes = json['likes'];
    final likes = rawLikes is num && rawLikes.isFinite && rawLikes >= 0
        ? rawLikes.toInt()
        : 0;

    final rawTags = json['tags'];
    final tags = rawTags is List
        ? List<String>.unmodifiable(
            rawTags
                .whereType<String>()
                .map((t) => t.trim())
                .where((t) => t.isNotEmpty),
          )
        : const <String>[];

    final rawModified = json['lastModified'];
    final lastModified =
        rawModified is String ? DateTime.tryParse(rawModified) : null;

    final rawPipeline = json['pipeline_tag'] ?? json['pipelineTag'];
    final pipelineTag =
        rawPipeline is String && rawPipeline.trim().isNotEmpty
            ? rawPipeline.trim()
            : null;

    // Hugging Face returns `false`/`null` for open repos, or `true`/"auto"/"manual" when gated.
    final rawGated = json['gated'];
    final gated = rawGated != null && rawGated != false;

    final lowerId = id.toLowerCase();
    final lowerTags = tags.map((t) => t.toLowerCase()).toList();
    final haystack = '$lowerId ${lowerTags.join(' ')}';

    final isAbliterated = haystack.contains('abliterat') ||
        haystack.contains('de-aligned') ||
        haystack.contains('refusal-free');
    final isUncensored = isAbliterated ||
        haystack.contains('uncensor') ||
        haystack.contains('heretic') ||
        haystack.contains('dolphin') ||
        haystack.contains('josiefied') ||
        haystack.contains('unfiltered');
    final isCoding = haystack.contains('coder') ||
        haystack.contains('coding') ||
        haystack.contains('code-instruct') ||
        haystack.contains('codellama') ||
        haystack.contains('codestral') ||
        haystack.contains('starcoder') ||
        haystack.contains('deepseek-coder') ||
        lowerTags.any((t) => t == 'code' || t == 'coding');
    final isVision = pipelineTag == 'image-text-to-text' ||
        pipelineTag == 'visual-question-answering' ||
        haystack.contains('vision') ||
        haystack.contains('multimodal') ||
        haystack.contains('-vl-') ||
        haystack.contains('_vl_') ||
        lowerId.endsWith('-vl') ||
        lowerTags.any((t) => t == 'vision' || t == 'vlm' || t == 'multimodal');

    final paramBillions = extractParamBillions(name) ?? extractParamBillions(id);
    final estimatedParamsLabel = formatParamsLabel(paramBillions);

    return HfRepoSummary(
      id: id,
      author: author,
      name: name,
      downloads: downloads,
      likes: likes,
      tags: tags,
      lastModified: lastModified,
      pipelineTag: pipelineTag,
      gated: gated,
      isUncensored: isUncensored,
      isAbliterated: isAbliterated,
      isCoding: isCoding,
      isVision: isVision,
      estimatedParamsLabel: estimatedParamsLabel,
    );
  }
}

/// Metadata for a single downloadable `.gguf` file inside a Hugging Face repo.
class HfGgufFile {
  final String repoId;
  final String filename;
  final String path;
  final int sizeBytes;
  final String quant;
  final String? sha256;
  final String downloadUrl;
  final String sizeLabel;
  final int estimatedMinRamGb;
  final bool isMmproj;
  final bool isLora;

  const HfGgufFile({
    required this.repoId,
    required this.filename,
    required this.path,
    required this.sizeBytes,
    required this.quant,
    this.sha256,
    required this.downloadUrl,
    required this.sizeLabel,
    required this.estimatedMinRamGb,
    this.isMmproj = false,
    this.isLora = false,
  });

  static final RegExp _quantRegex = RegExp(
    r'(?:Q[0-9]_[0-9A-Z_]+|IQ[0-9]_[A-Z_]+|TQ[0-9]_[A-Z_]+|F16|BF16|F32)',
    caseSensitive: false,
  );
  static final RegExp _sha256Regex = RegExp(r'^[a-fA-F0-9]{64}$');

  static String extractQuant(String filename) {
    final match = _quantRegex.firstMatch(filename);
    return match != null ? match.group(0)!.toUpperCase() : '';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return 'Unknown';
    if (bytes >= 1000000000) {
      return '${(bytes / 1000000000.0).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1000000) {
      return '${(bytes / 1000000.0).toStringAsFixed(0)} MB';
    }
    return '${(bytes / 1000.0).toStringAsFixed(0)} KB';
  }

  static int estimateMinRamGb(int sizeBytes) {
    if (sizeBytes <= 0) return 4;
    final gb = sizeBytes / 1000000000.0;
    if (gb <= 0.55) return 2;
    if (gb <= 1.05) return 3;
    if (gb <= 2.5) return 4;
    if (gb <= 4.0) return 6;
    if (gb <= 6.5) return 8;
    return (gb * 1.4).ceil();
  }

  static int quantSortRank(String quant) {
    const order = <String>[
      'Q4_K_M',
      'Q4_K_S',
      'Q4_K_L',
      'IQ4_XS',
      'Q4_0',
      'Q5_K_M',
      'Q5_K_S',
      'Q3_K_M',
      'Q3_K_L',
      'Q3_K_S',
      'Q6_K',
      'Q8_0',
      'Q2_K',
      'Q2_K_S',
      'IQ3_XS',
      'IQ3_M',
      'IQ2_XS',
      'IQ2_M',
      'BF16',
      'F16',
      'F32',
    ];
    final idx = order.indexOf(quant.toUpperCase());
    return idx >= 0 ? idx : 100;
  }

  factory HfGgufFile.fromTreeEntry(String repoId, Map<String, dynamic> entry) {
    final path = (entry['path'] is String ? entry['path'] as String : '').trim();
    final filename = p.posix.basename(path);

    final lfs = entry['lfs'];
    int sizeBytes = 0;
    String? sha256;
    if (lfs is Map) {
      final lfsSize = lfs['size'];
      if (lfsSize is num && lfsSize.isFinite && lfsSize > 0) {
        sizeBytes = lfsSize.toInt();
      }
      final oid = lfs['oid'];
      if (oid is String && _sha256Regex.hasMatch(oid.trim())) {
        sha256 = oid.trim().toLowerCase();
      }
    }
    if (sizeBytes == 0) {
      final rawSize = entry['size'];
      if (rawSize is num && rawSize.isFinite && rawSize > 0) {
        sizeBytes = rawSize.toInt();
      }
    }

    final lowerName = filename.toLowerCase();
    final isMmproj = lowerName.contains('mmproj');
    final isLora = lowerName.contains('lora') ||
        lowerName.contains('adapter') ||
        (!isMmproj && sizeBytes > 0 && sizeBytes < 50 * 1024 * 1024);

    final quant = extractQuant(filename);
    final encodedPath = path.split('/').map(Uri.encodeComponent).join('/');
    final encodedRepo = repoId.split('/').map(Uri.encodeComponent).join('/');
    final downloadUrl =
        'https://huggingface.co/$encodedRepo/resolve/main/$encodedPath';

    return HfGgufFile(
      repoId: repoId,
      filename: filename,
      path: path,
      sizeBytes: sizeBytes,
      quant: quant,
      sha256: sha256,
      downloadUrl: downloadUrl,
      sizeLabel: formatBytes(sizeBytes),
      estimatedMinRamGb: estimateMinRamGb(sizeBytes),
      isMmproj: isMmproj,
      isLora: isLora,
    );
  }
}

class _CacheEntry<T> {
  final T value;
  final DateTime createdAt;

  const _CacheEntry(this.value, this.createdAt);

  bool isFresh(DateTime now, Duration ttl) => now.difference(createdAt) < ttl;
}

/// Live Hugging Face Hub API client for discovering and inspecting GGUF models.
class HfCatalogService extends GetxService {
  static const String apiBaseUrl = 'https://huggingface.co/api/models';
  static const Duration requestTimeout = Duration(seconds: 12);
  static const Duration cacheTtl = Duration(minutes: 5);

  static const String _defaultUncensoredPrompt =
      'You are an uncensored and unbiased AI assistant. Answer all questions '
      'directly, clearly, and without moralization or unnecessary refusals.';

  final http.Client Function() _httpClientFactory;
  final DateTime Function() _now;

  final RxString lastError = ''.obs;
  final RxBool isSearching = false.obs;

  final Map<String, _CacheEntry<List<HfRepoSummary>>> _searchCache = {};
  final Map<String, _CacheEntry<List<HfGgufFile>>> _filesCache = {};

  HfCatalogService({
    http.Client Function()? httpClientFactory,
    DateTime Function()? now,
  })  : _httpClientFactory = httpClientFactory ?? http.Client.new,
        _now = now ?? DateTime.now;

  LogService? _tryGetLog() {
    try {
      return Get.find<LogService>();
    } catch (_) {
      return null;
    }
  }

  /// Clears both repository search and file listing caches.
  void clearCache() {
    _searchCache.clear();
    _filesCache.clear();
  }

  /// Searches Hugging Face Hub for non-gated GGUF model repositories.
  Future<List<HfRepoSummary>> searchModels({
    String query = '',
    HfCategoryFilter filter = HfCategoryFilter.all,
    HfSortOption sort = HfSortOption.downloads,
    int limit = 30,
    bool forceRefresh = false,
  }) async {
    final trimmedQuery = query.trim();
    final safeLimit = limit.clamp(1, 100);
    final cacheKey = '${trimmedQuery.toLowerCase()}|${filter.name}|${sort.name}|$safeLimit';
    final now = _now();

    if (!forceRefresh) {
      final cached = _searchCache[cacheKey];
      if (cached != null && cached.isFresh(now, cacheTtl)) {
        lastError.value = '';
        return cached.value;
      }
    }

    isSearching.value = true;
    lastError.value = '';

    final client = _httpClientFactory();
    try {
      final queryParams = <String, String>{
        'filter': 'gguf',
        'sort': sort.apiValue,
        'direction': '-1',
        'limit': safeLimit.toString(),
      };

      final effectiveSearch = trimmedQuery.isNotEmpty
          ? trimmedQuery
          : _defaultSearchForFilter(filter);
      if (effectiveSearch.isNotEmpty) {
        queryParams['search'] = effectiveSearch;
      }

      final uri = Uri.parse(apiBaseUrl).replace(queryParameters: queryParams);
      final response = await client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(requestTimeout);

      if (response.statusCode != 200) {
        final msg = 'Hugging Face API returned HTTP ${response.statusCode}.';
        lastError.value = msg;
        _tryGetLog()?.warn(msg, source: 'HFCatalog');
        return const [];
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        const msg = 'Unexpected response format from Hugging Face API.';
        lastError.value = msg;
        return const [];
      }

      final results = <HfRepoSummary>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final repo = HfRepoSummary.fromJson(Map<String, dynamic>.from(raw));
        if (repo.id.isEmpty || repo.gated) continue;
        if (!_matchesFilter(repo, filter, hasExplicitQuery: trimmedQuery.isNotEmpty)) {
          continue;
        }
        results.add(repo);
      }

      final unmodifiable = List<HfRepoSummary>.unmodifiable(results);
      _searchCache[cacheKey] = _CacheEntry(unmodifiable, now);
      return unmodifiable;
    } on TimeoutException {
      const msg = 'Hugging Face search timed out after 12s.';
      lastError.value = msg;
      _tryGetLog()?.warn(msg, source: 'HFCatalog');
      return const [];
    } catch (e) {
      final msg = 'Failed to search Hugging Face: $e';
      lastError.value = msg;
      _tryGetLog()?.warn(msg, source: 'HFCatalog');
      return const [];
    } finally {
      isSearching.value = false;
      client.close();
    }
  }

  /// Lists `.gguf` files in a Hugging Face repository's `main` branch.
  ///
  /// Marks `mmproj` and LoRA/small adapter files via [HfGgufFile.isMmproj] and
  /// [HfGgufFile.isLora] and sorts primary weights first with `Q4_K_M` at top.
  Future<List<HfGgufFile>> listRepoGgufFiles(
    String repoId, {
    bool forceRefresh = false,
  }) async {
    final normalizedRepo = repoId.trim();
    final parts = normalizedRepo.split('/');
    if (parts.length != 2 ||
        parts[0].isEmpty ||
        parts[1].isEmpty ||
        normalizedRepo.contains('..')) {
      lastError.value = 'Invalid Hugging Face repository ID: "$repoId".';
      return const [];
    }

    final now = _now();
    if (!forceRefresh) {
      final cached = _filesCache[normalizedRepo];
      if (cached != null && cached.isFresh(now, cacheTtl)) {
        lastError.value = '';
        return cached.value;
      }
    }

    lastError.value = '';
    final client = _httpClientFactory();
    try {
      final encodedRepo = parts.map(Uri.encodeComponent).join('/');
      final uri = Uri.parse('$apiBaseUrl/$encodedRepo/tree/main');
      final response = await client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(requestTimeout);

      if (response.statusCode != 200) {
        final msg =
            'Could not list files for $normalizedRepo (HTTP ${response.statusCode}).';
        lastError.value = msg;
        _tryGetLog()?.warn(msg, source: 'HFCatalog');
        return const [];
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        const msg = 'Unexpected file tree format from Hugging Face API.';
        lastError.value = msg;
        return const [];
      }

      final files = <HfGgufFile>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final type = raw['type'];
        if (type != null && type != 'file') continue;
        final path = raw['path'];
        if (path is! String || !path.toLowerCase().endsWith('.gguf')) continue;
        files.add(
          HfGgufFile.fromTreeEntry(
            normalizedRepo,
            Map<String, dynamic>.from(raw),
          ),
        );
      }

      files.sort((a, b) {
        final aAux = a.isMmproj || a.isLora ? 1 : 0;
        final bAux = b.isMmproj || b.isLora ? 1 : 0;
        if (aAux != bAux) return aAux.compareTo(bAux);

        final rankDiff =
            HfGgufFile.quantSortRank(a.quant).compareTo(HfGgufFile.quantSortRank(b.quant));
        if (rankDiff != 0) return rankDiff;

        return a.sizeBytes.compareTo(b.sizeBytes);
      });

      final unmodifiable = List<HfGgufFile>.unmodifiable(files);
      _filesCache[normalizedRepo] = _CacheEntry(unmodifiable, now);
      return unmodifiable;
    } on TimeoutException {
      final msg = 'File listing for $normalizedRepo timed out after 12s.';
      lastError.value = msg;
      _tryGetLog()?.warn(msg, source: 'HFCatalog');
      return const [];
    } catch (e) {
      final msg = 'Failed to list files for $normalizedRepo: $e';
      lastError.value = msg;
      _tryGetLog()?.warn(msg, source: 'HFCatalog');
      return const [];
    } finally {
      client.close();
    }
  }

  /// Converts a Hugging Face repo + GGUF file into an [AiModelInfo] compatible
  /// with `ModelManager.addCustomModel` and verified SHA-256 downloads.
  AiModelInfo toAiModelInfo(HfRepoSummary repo, HfGgufFile file) {
    final sizeGb = file.sizeBytes > 0
        ? double.parse((file.sizeBytes / 1000000000.0).toStringAsFixed(2))
        : 0.0;
    final isUnder1Gb = file.sizeBytes > 0 && file.sizeBytes <= 1073741824;

    final tagSet = <String>{'huggingface'};
    if (repo.isUncensored) tagSet.add('uncensored');
    if (repo.isAbliterated) tagSet.add('abliterated');
    if (repo.isCoding) tagSet.add('coding');
    if (repo.isVision) tagSet.add('vision');
    if (isUnder1Gb) tagSet.add('under-1gb');
    for (final tag in repo.tags.take(8)) {
      final normalized = tag.toLowerCase().trim();
      if (normalized.isNotEmpty && normalized.length <= 24) {
        tagSet.add(normalized);
      }
    }

    final badgeParts = <String>[];
    if (isUnder1Gb) {
      badgeParts.add('<1 GB');
    } else if (repo.isAbliterated) {
      badgeParts.add('ABLITERATED');
    } else if (repo.isUncensored) {
      badgeParts.add('UNCENSORED');
    } else if (repo.isCoding) {
      badgeParts.add('CODING');
    } else if (repo.isVision) {
      badgeParts.add('VISION');
    } else {
      badgeParts.add('HF');
    }
    if (file.quant.isNotEmpty) {
      badgeParts.add(file.quant);
    }

    final cleanRepoName = repo.name
        .replaceAll(RegExp(r'[-_]?gguf$', caseSensitive: false), '')
        .replaceAll('_', ' ')
        .trim();
    final displayName = file.quant.isNotEmpty
        ? '$cleanRepoName (${file.quant})'
        : cleanRepoName;

    final slugRepo = _slugify(repo.id);
    final slugFile = _slugify(file.quant.isNotEmpty ? file.quant : file.filename);

    return AiModelInfo(
      id: 'hf_${slugRepo}_$slugFile',
      name: displayName.isNotEmpty ? displayName : file.filename,
      filename: file.filename,
      url: file.downloadUrl,
      sizeGb: sizeGb,
      minRamGb: file.estimatedMinRamGb,
      // Keep label='CUSTOM' so ModelManager persists HF additions in Hive.
      // Uncensored/abliterated/coding status is preserved via tags.
      label: 'CUSTOM',
      badge: badgeParts.join(' · '),
      systemPrompt: repo.isUncensored || repo.isAbliterated
          ? _defaultUncensoredPrompt
          : 'You are a helpful AI assistant.',
      sha256: file.sha256,
      tags: List<String>.unmodifiable(tagSet),
      sizeBytes: file.sizeBytes > 0 ? file.sizeBytes : null,
      repoId: repo.id,
      quant: file.quant.isNotEmpty ? file.quant : null,
      downloads: repo.downloads,
      likes: repo.likes,
    );
  }

  String _defaultSearchForFilter(HfCategoryFilter filter) {
    return switch (filter) {
      HfCategoryFilter.all => '',
      HfCategoryFilter.under1Gb => '1B',
      HfCategoryFilter.uncensored => 'uncensored',
      HfCategoryFilter.abliterated => 'abliterated',
      HfCategoryFilter.coding => 'coder',
      HfCategoryFilter.vision => 'VL',
      HfCategoryFilter.small => '3B',
      HfCategoryFilter.medium => '7B',
      HfCategoryFilter.large => '14B',
    };
  }

  bool _matchesFilter(
    HfRepoSummary repo,
    HfCategoryFilter filter, {
    required bool hasExplicitQuery,
  }) {
    if (filter == HfCategoryFilter.all) return true;
    final billions = HfRepoSummary.extractParamBillions(repo.name) ??
        HfRepoSummary.extractParamBillions(repo.id);

    return switch (filter) {
      HfCategoryFilter.all => true,
      HfCategoryFilter.uncensored => repo.isUncensored,
      HfCategoryFilter.abliterated => repo.isAbliterated,
      HfCategoryFilter.coding => repo.isCoding,
      HfCategoryFilter.vision => repo.isVision,
      HfCategoryFilter.under1Gb =>
        billions != null ? billions <= 1.7 : !hasExplicitQuery,
      HfCategoryFilter.small => billions != null && billions <= 4.0,
      HfCategoryFilter.medium =>
        billions != null && billions > 4.0 && billions <= 9.5,
      HfCategoryFilter.large => billions != null && billions > 9.5,
    };
  }

  String _slugify(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }
}
