import 'package:hive/hive.dart';

part 'attachment_model.g.dart';

/// A file attached to a chat message, stored as the text read from it, or a
/// passage that the app found for the message in the knowledge library.
@HiveType(typeId: 3)
class AttachmentModel extends HiveObject {
  @HiveField(0)
  final String name;

  @HiveField(1)
  final String text;

  /// Characters in the whole file, which can be more than [text] keeps.
  @HiveField(2)
  final int fullLength;

  /// Characters of [text] the model was given for its latest reply.
  @HiveField(3)
  int usedLength;

  /// Whether the app added this from the knowledge library.
  @HiveField(4, defaultValue: false)
  final bool isPassage;

  AttachmentModel({
    required this.name,
    required this.text,
    int? fullLength,
    int? usedLength,
    this.isPassage = false,
  }) : fullLength = fullLength ?? text.length,
       usedLength = usedLength ?? text.length;

  bool get isComplete => usedLength >= fullLength;

  /// How much of the file the model was given, from 0 to 100.
  int get usedPercent {
    if (isComplete) return 100;
    if (usedLength <= 0) return 0;
    return (usedLength * 100 ~/ fullLength).clamp(1, 99);
  }

  /// The file as the model sees it.
  String toPrompt() {
    if (isPassage) {
      if (usedLength <= 0) return '';
      return '--- Reference: $name ---\n'
          '${text.substring(0, usedLength)}\n'
          '--- End of reference ---';
    }
    if (usedLength <= 0 && !isComplete) {
      return '[The file "$name" is attached, but there was no room for its '
          'text.]';
    }
    return [
      '--- Start of file: $name ---',
      text.substring(0, usedLength),
      '--- End of file: $name ---',
      if (!isComplete)
        '[Only the first $usedPercent% of this file fits. The rest is '
            'missing.]',
    ].join('\n');
  }
}
