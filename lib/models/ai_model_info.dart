/// Represents a downloadable/loadable AI model from the catalog.
class AiModelInfo {
  final String id;
  final String name;
  final String filename;
  final String url;
  final double sizeGb;
  final int minRamGb;
  final String label; // UNCENSORED / STANDARD / CUSTOM
  final String badge; // RECOMMENDED, HERETIC, etc.
  final String systemPrompt;
  final bool recommended;
  final String? sha256;
  final List<String> tags;
  final int? sizeBytes;
  final String? repoId;
  final String? quant;
  final int? downloads;
  final int? likes;

  const AiModelInfo({
    required this.id,
    required this.name,
    required this.filename,
    required this.url,
    required this.sizeGb,
    required this.minRamGb,
    required this.label,
    required this.badge,
    required this.systemPrompt,
    this.recommended = false,
    this.sha256,
    this.tags = const [],
    this.sizeBytes,
    this.repoId,
    this.quant,
    this.downloads,
    this.likes,
  });

  factory AiModelInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final filename = json['filename'];
    final url = json['url'];
    final sizeGb = json['sizeGb'];
    final minRamGb = json['minRamGb'];

    if (id is! String || id.isEmpty) {
      throw const FormatException('Model entry missing valid id');
    }
    if (name is! String || name.isEmpty) {
      throw const FormatException('Model entry missing valid name');
    }
    if (filename is! String || filename.isEmpty) {
      throw const FormatException('Model entry missing valid filename');
    }
    if (url is! String) {
      throw const FormatException('Model entry missing valid url');
    }

    final rawBytes = json['sizeBytes'] ?? json['bytes'];
    final parsedBytes =
        rawBytes is num && rawBytes.isFinite && rawBytes > 0 ? rawBytes.toInt() : null;

    final rawTags = json['tags'];
    final parsedTags = rawTags is List
        ? List<String>.unmodifiable(
            rawTags
                .whereType<String>()
                .map((t) => t.trim())
                .where((t) => t.isNotEmpty),
          )
        : const <String>[];

    final rawRepoId = json['repoId'];
    final rawQuant = json['quant'];
    final rawDownloads = json['downloads'];
    final rawLikes = json['likes'];

    return AiModelInfo(
      id: id,
      name: name,
      filename: filename,
      url: url,
      sizeGb: sizeGb is num && sizeGb.isFinite ? sizeGb.toDouble() : 0.0,
      minRamGb: minRamGb is num && minRamGb.isFinite ? minRamGb.toInt() : 4,
      label: json['label'] is String ? json['label'] as String : 'STANDARD',
      badge: json['badge'] is String ? json['badge'] as String : '',
      systemPrompt:
          json['systemPrompt'] is String ? json['systemPrompt'] as String : '',
      recommended:
          json['recommended'] is bool ? json['recommended'] as bool : false,
      sha256: json['sha256'] is String && (json['sha256'] as String).isNotEmpty
          ? (json['sha256'] as String).toLowerCase()
          : null,
      tags: parsedTags,
      sizeBytes: parsedBytes,
      repoId: rawRepoId is String && rawRepoId.trim().isNotEmpty
          ? rawRepoId.trim()
          : null,
      quant: rawQuant is String && rawQuant.trim().isNotEmpty
          ? rawQuant.trim()
          : null,
      downloads: rawDownloads is num && rawDownloads.isFinite && rawDownloads >= 0
          ? rawDownloads.toInt()
          : null,
      likes: rawLikes is num && rawLikes.isFinite && rawLikes >= 0
          ? rawLikes.toInt()
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'filename': filename,
        'url': url,
        'sizeGb': sizeGb,
        'minRamGb': minRamGb,
        'label': label,
        'badge': badge,
        'systemPrompt': systemPrompt,
        'recommended': recommended,
        if (sha256 != null) 'sha256': sha256,
        if (tags.isNotEmpty) 'tags': tags,
        if (sizeBytes != null) 'sizeBytes': sizeBytes,
        if (repoId != null) 'repoId': repoId,
        if (quant != null) 'quant': quant,
        if (downloads != null) 'downloads': downloads,
        if (likes != null) 'likes': likes,
      };

  bool get isUnder1Gb =>
      sizeBytes != null ? sizeBytes! <= 1073741824 : sizeGb <= 1.0;

  bool get isUncensored =>
      label.toUpperCase() == 'UNCENSORED' ||
      tags.any((t) {
        final lower = t.toLowerCase();
        return lower == 'uncensored' ||
            lower == 'abliterated' ||
            lower == 'heretic';
      });

  bool get isCoding => tags.any((t) => t.toLowerCase().contains('cod'));

  bool get isStandard => label == 'STANDARD';
  bool get isCustom => label == 'CUSTOM';
}
