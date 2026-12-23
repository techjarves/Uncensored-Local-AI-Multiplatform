import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// A part of a document that may help to answer a question.
class KnowledgePassage {
  final String document;

  /// The headings above the passage, such as `Persistence › Services`.
  final String section;
  final String text;

  const KnowledgePassage({
    required this.document,
    required this.section,
    required this.text,
  });
}

/// Passages end at the first blank line after this many bytes.
const _passageBytes = 800;
const _maxPassageBytes = 1600;

/// How much of the question a passage must cover, counting rare words more.
///
/// Questions with only one or two words must be covered completely.
const _minCoverage = 0.5;

/// Common words that say little about the subject of a question.
final _commonWords = {
  for (final word
      in 'a about all also am an and any anything are as at be been but by can '
              'could did do does doing don else even every explain for from '
              'get give go good had has have hello help here hey hi how i if in '
              'into is it its just know let like look lot made make many me '
              'mean more most much my need no not now of off ok on one only or '
              'other our out over please re same say see should show so some '
              'something tell than thank thanks that the their them then there '
              'these they thing this those to today too up us use used using ve '
              'very want was way we were what when where which while who why '
              'will with work would write yes you your '
              // How to answer, rather than what about.
              'answer brief briefly bullet detail detailed five four paragraph '
              'question reply sentence short shortly simply three two'
          .split(' '))
    _hashWord(utf8.encode(word)),
};

/// Finds the [count] passages in the text files at [paths] that fit
/// [question] best, or none when nothing fits well.
///
/// Every search reads the files, which takes a moment but needs no index and
/// keeps no text in memory. It blocks, so run it in another isolate.
List<KnowledgePassage> searchKnowledge(
  List<String> paths,
  String question, {
  int count = 3,
}) {
  final terms = <int, int>{};
  _forEachWord(utf8.encode(question), (hash, _) {
    if (_commonWords.contains(hash)) return;
    terms.putIfAbsent(hash, () => terms.length);
  });
  if (terms.isEmpty || count <= 0) return const [];

  final scan = _Scan(terms);
  for (final (i, path) in paths.indexed) {
    scan.read(i, File(path).readAsBytesSync());
  }

  return [
    for (final match in scan.best(count)) _load(paths[match.file], match),
  ];
}

KnowledgePassage _load(String path, _Match match) {
  final file = File(path).openSync();
  try {
    String read((int, int) range) {
      file.setPositionSync(range.$1);
      return utf8.decode(
        file.readSync(range.$2 - range.$1),
        allowMalformed: true,
      );
    }

    return KnowledgePassage(
      document: documentName(path),
      section: [
        for (final heading in match.headings)
          read(heading).replaceAll(RegExp(r'^#+\s*|[\s#]+$'), ''),
      ].join(' › '),
      text: read((match.start, match.end)).trim(),
    );
  } finally {
    file.closeSync();
  }
}

/// The name of the file that the user added, which is stored with `.txt`.
String documentName(String path) {
  final name = path.split(Platform.pathSeparator).last;
  return name.endsWith('.txt') ? name.substring(0, name.length - 4) : name;
}

/// A passage with at least one word of the question.
class _Match {
  final int file;
  final int start;
  final int end;
  final int words;
  final List<(int, int)> headings;

  /// How often each word of the question is used.
  final Uint16List counts;

  _Match(
    this.file,
    this.start,
    this.end,
    this.words,
    this.headings,
    this.counts,
  );
}

/// Splits files into passages and counts the words of the question in them.
class _Scan {
  final Map<int, int> terms;
  final matches = <_Match>[];
  var passages = 0;
  var totalWords = 0;

  _Scan(this.terms);

  void read(int file, Uint8List bytes) {
    // The current heading of each level, with the question words it has.
    final headings = List<((int, int), Uint16List)?>.filled(6, null);
    var counts = Uint16List(terms.length);
    var words = 0;
    var start = 0;
    var inCode = false;

    void close(int end) {
      if (words > 0) {
        passages++;
        totalWords += words;
        for (final heading in headings.nonNulls) {
          for (var i = 0; i < counts.length; i++) {
            counts[i] += 2 * heading.$2[i];
          }
        }
        if (counts.any((count) => count > 0)) {
          matches.add(
            _Match(file, start, end, words, [
              for (final heading in headings.nonNulls) heading.$1,
            ], counts),
          );
          counts = Uint16List(terms.length);
        }
      }
      words = 0;
      start = end;
    }

    var line = 0;
    while (line < bytes.length) {
      var end = bytes.indexOf(0x0A, line);
      if (end < 0) end = bytes.length;

      final fence = _fenceEnd(bytes, line, end);
      if (fence > 0) {
        // A fence that names a language always starts code, even when the
        // fence before it was never closed.
        inCode = !_isBlank(bytes, fence, end) || !inCode;
      }
      final level = inCode ? 0 : _headingLevel(bytes, line, end);
      if (level > 0) {
        close(line);
        final found = Uint16List(terms.length);
        _forEachWord(
          bytes,
          (hash, _) {
            final term = terms[hash];
            if (term != null) found[term]++;
          },
          line,
          end,
        );
        headings[level - 1] = ((line, end), found);
        headings.fillRange(level, 6, null);
        start = end;
      } else {
        final isBlank = _isBlank(bytes, line, end);
        if (isBlank && line - start >= _passageBytes ||
            words > 0 && end - start > _maxPassageBytes) {
          close(line);
        }
        if (!isBlank) {
          _forEachWord(
            bytes,
            (hash, wordEnd) {
              words++;
              final term = terms[hash];
              if (term != null) counts[term]++;
              // Some files have a whole chapter in one line.
              if (wordEnd - start > _maxPassageBytes) close(wordEnd);
            },
            line,
            end,
          );
        }
      }
      line = end + 1;
    }
    close(bytes.length);
  }

  /// Ranks the matches with BM25, which favors rare words and short passages.
  List<_Match> best(int count) {
    if (matches.isEmpty) return const [];
    final weights = [
      for (var i = 0; i < terms.length; i++)
        () {
          final found = matches.where((match) => match.counts[i] > 0).length;
          return log(1 + (passages - found + 0.5) / (found + 0.5));
        }(),
    ];
    final needed =
        (terms.length > 2 ? _minCoverage : 0.99) *
        weights.reduce((a, b) => a + b);
    final averageWords = totalWords / passages;

    final scores = <(double, _Match)>[];
    for (final match in matches) {
      var score = 0.0;
      var covered = 0.0;
      final length = 0.3 + 0.9 * match.words / averageWords;
      for (var i = 0; i < weights.length; i++) {
        final used = match.counts[i];
        if (used == 0) continue;
        covered += weights[i];
        score += weights[i] * used * 2.2 / (used + length);
      }
      if (covered >= needed) scores.add((score, match));
    }
    scores.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, match) in scores.take(count)) match];
  }
}

int _hashWord(List<int> word) {
  var result = 0;
  _forEachWord(word, (hash, _) => result = hash);
  return result;
}

/// Calls [onWord] with a hash of each word in UTF-8 text and where it ends.
///
/// Ignores the case of Latin letters, and an `s` at the end of longer words.
void _forEachWord(
  List<int> bytes,
  void Function(int hash, int end) onWord, [
  int start = 0,
  int? end,
]) {
  const seed = 0x811C9DC5;
  final stop = end ?? bytes.length;
  var hash = seed;
  var shorter = seed; // The hash without the last letter
  var length = 0;
  var last = 0;
  var i = start;
  while (i <= stop) {
    var byte = i < stop ? bytes[i] : 0x20;
    if (byte >= 0x41 && byte <= 0x5A) byte |= 0x20;
    // Dashes, quotes and bullets are three bytes that start with E2 80.
    final isPunctuation = byte == 0xE2 && i + 2 < stop && bytes[i + 1] == 0x80;
    final isLetter =
        !isPunctuation &&
        (byte >= 0x61 && byte <= 0x7A ||
            byte >= 0x30 && byte <= 0x39 ||
            byte == 0x5F ||
            byte >= 0x80);
    if (isLetter) {
      shorter = hash;
      // The last two letters, to tell "class" from "files".
      last = (last & 0xFF) << 8 | byte;
      hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
      length++;
    } else if (length > 0) {
      final isPlural = length > 3 && last & 0xFF == 0x73 && last >> 8 != 0x73;
      onWord(isPlural ? shorter : hash, i);
      hash = seed;
      length = 0;
      last = 0;
    }
    i += isPunctuation ? 3 : 1;
  }
}

bool _isBlank(Uint8List bytes, int start, int end) {
  for (var i = start; i < end; i++) {
    if (bytes[i] > 0x20) return false;
  }
  return true;
}

/// Where the marks of a code fence such as ```` ```dart ```` end, or 0.
int _fenceEnd(Uint8List bytes, int start, int end) {
  while (start < end && bytes[start] == 0x20) {
    start++;
  }
  final isFence =
      end - start >= 3 &&
      bytes[start] == 0x60 &&
      bytes[start + 1] == 0x60 &&
      bytes[start + 2] == 0x60;
  return isFence ? start + 3 : 0;
}

/// The level of a Markdown heading such as `## Title`, or 0 for other lines.
int _headingLevel(Uint8List bytes, int start, int end) {
  var level = 0;
  while (start + level < end && bytes[start + level] == 0x23) {
    level++;
  }
  final isHeading =
      level >= 1 &&
      level <= 6 &&
      start + level < end &&
      bytes[start + level] == 0x20;
  return isHeading ? level : 0;
}
