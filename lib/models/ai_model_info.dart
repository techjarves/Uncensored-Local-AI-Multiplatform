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

    return AiModelInfo(
      id: id,
      name: name,
      filename: filename,
      url: url,
      sizeGb: sizeGb is num ? sizeGb.toDouble() : 0.0,
      minRamGb: minRamGb is num ? minRamGb.toInt() : 4,
      label: json['label'] is String ? json['label'] as String : 'STANDARD',
      badge: json['badge'] is String ? json['badge'] as String : '',
      systemPrompt:
          json['systemPrompt'] is String ? json['systemPrompt'] as String : '',
      recommended: json['recommended'] is bool ? json['recommended'] as bool : false,
      sha256: json['sha256'] is String && (json['sha256'] as String).isNotEmpty
          ? (json['sha256'] as String).toLowerCase()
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
      };

  bool get isUncensored => label == 'UNCENSORED';
  bool get isStandard => label == 'STANDARD';
  bool get isCustom => label == 'CUSTOM';
}
