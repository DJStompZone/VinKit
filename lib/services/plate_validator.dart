import 'dart:math' as math;
import 'dart:ui';

import 'package:vinkit_app/services/vin_ocr_service.dart';

/// Directory of US state and District of Columbia abbreviations and names
/// supported by the license plate lookup API.
abstract final class UsStates {
  /// Default state code used when no prior selection or OCR state is available.
  static const String defaultStateCode = 'MO';

  /// Ordered map of two-letter US state codes to full display names.
  static const Map<String, String> byCode = <String, String>{
    'AL': 'Alabama',
    'AK': 'Alaska',
    'AZ': 'Arizona',
    'AR': 'Arkansas',
    'CA': 'California',
    'CO': 'Colorado',
    'CT': 'Connecticut',
    'DE': 'Delaware',
    'DC': 'District of Columbia',
    'FL': 'Florida',
    'GA': 'Georgia',
    'HI': 'Hawaii',
    'ID': 'Idaho',
    'IL': 'Illinois',
    'IN': 'Indiana',
    'IA': 'Iowa',
    'KS': 'Kansas',
    'KY': 'Kentucky',
    'LA': 'Louisiana',
    'ME': 'Maine',
    'MD': 'Maryland',
    'MA': 'Massachusetts',
    'MI': 'Michigan',
    'MN': 'Minnesota',
    'MS': 'Mississippi',
    'MO': 'Missouri',
    'MT': 'Montana',
    'NE': 'Nebraska',
    'NV': 'Nevada',
    'NH': 'New Hampshire',
    'NJ': 'New Jersey',
    'NM': 'New Mexico',
    'NY': 'New York',
    'NC': 'North Carolina',
    'ND': 'North Dakota',
    'OH': 'Ohio',
    'OK': 'Oklahoma',
    'OR': 'Oregon',
    'PA': 'Pennsylvania',
    'RI': 'Rhode Island',
    'SC': 'South Carolina',
    'SD': 'South Dakota',
    'TN': 'Tennessee',
    'TX': 'Texas',
    'UT': 'Utah',
    'VT': 'Vermont',
    'VA': 'Virginia',
    'WA': 'Washington',
    'WV': 'West Virginia',
    'WI': 'Wisconsin',
    'WY': 'Wyoming',
  };

  /// Normalizes [rawCode] to a valid two-letter state code, or `null` if invalid.
  static String? normalizeCode(String? rawCode) {
    if (rawCode == null) {
      return null;
    }
    final upper = rawCode.trim().toUpperCase();
    return byCode.containsKey(upper) ? upper : null;
  }

  /// Returns the full state name for [code], falling back to [code] if unknown.
  static String nameFor(String code) {
    final upper = code.trim().toUpperCase();
    return byCode[upper] ?? upper;
  }
}

/// Validation outcome for a manually entered or scanned license plate and state.
class PlateValidationResult {
  /// Creates a [PlateValidationResult].
  const PlateValidationResult({
    required this.normalizedPlate,
    required this.normalizedState,
    required this.isValid,
    this.errorMessage,
  });

  /// Normalized uppercase alphanumeric plate string.
  final String normalizedPlate;

  /// Normalized two-letter US state code.
  final String normalizedState;

  /// Whether both plate and state are valid for API lookup.
  final bool isValid;

  /// User-facing validation error message when [isValid] is `false`.
  final String? errorMessage;
}

/// Scored license plate text candidate extracted from an OCR frame.
class PlateCandidate {
  /// Creates a [PlateCandidate].
  const PlateCandidate({
    required this.text,
    required this.score,
    required this.confidence,
    this.boundingBox = Rect.zero,
  });

  /// Normalized uppercase alphanumeric plate text.
  final String text;

  /// Heuristic quality score favoring centered, prominent alphanumeric plates.
  final int score;

  /// Mean OCR confidence expressed as `0..100`.
  final int confidence;

  /// Bounding box of the candidate in source image coordinates.
  final Rect boundingBox;
}

/// Result of parsing a single OCR frame for license plate candidates and state.
class PlateOcrExtraction {
  /// Creates a [PlateOcrExtraction].
  const PlateOcrExtraction({
    required this.candidates,
    this.detectedState,
  });

  /// Ranked license plate candidates from highest to lowest score.
  final List<PlateCandidate> candidates;

  /// Two-letter US state code detected from plate header/slogan text, if any.
  final String? detectedState;

  /// Highest-scoring candidate, or `null` when none were found.
  PlateCandidate? get topCandidate =>
      candidates.isEmpty ? null : candidates.first;
}

/// Multi-frame license plate consensus readout produced by [PlateFrameAssembler].
class PlateConsensus {
  /// Creates a [PlateConsensus].
  const PlateConsensus({
    required this.plate,
    required this.frames,
    required this.minCharAgreement,
    required this.exactMatches,
    required this.isLocked,
    this.detectedState,
    this.alternatives = const <String>[],
  });

  /// Consensus uppercase alphanumeric plate string.
  final String plate;

  /// Number of recent frames contributing to the consensus length.
  final int frames;

  /// Lowest per-character agreement ratio (`0.0..1.0`) across all positions.
  final double minCharAgreement;

  /// Number of frames whose top candidate exactly matched [plate].
  final int exactMatches;

  /// Whether the consensus meets the automatic lock threshold.
  final bool isLocked;

  /// Most-voted US state code detected across frames, if any.
  final String? detectedState;

  /// Top alternative plate readings observed across recent frames.
  final List<String> alternatives;
}

/// Validates license plate numbers and extracts plate numbers & US state codes
/// from on-device OCR text blocks.
class PlateValidator {
  /// Creates a [PlateValidator].
  const PlateValidator();

  /// Minimum alphanumeric length accepted for a license plate lookup.
  static const int minPlateLength = 2;

  /// Maximum alphanumeric length accepted for a license plate lookup.
  static const int maxPlateLength = 10;

  /// Minimum heuristic score required for a live OCR frame candidate.
  static const int minLiveCandidateScore = 55;

  static final RegExp _nonAlnum = RegExp(r'[^A-Z0-9]');
  static final RegExp _nonLetters = RegExp(r'[^A-Z]');
  static final RegExp _hasDigit = RegExp(r'\d');
  static final RegExp _hasLetter = RegExp(r'[A-Z]');

  static const Map<int, int> _lengthBonuses = <int, int>{
    2: -25,
    3: -12,
    4: -2,
    5: 8,
    6: 14,
    7: 14,
    8: 6,
  };

  static const Map<String, String> _stateSlogans = <String, String>{
    'SHOWME': 'MO',
    'LANDOFLINCOLN': 'IL',
    'SUNSHINESTATE': 'FL',
    'EMPIRE': 'NY',
    'LONESTAR': 'TX',
    'GARDENSTATE': 'NJ',
    'GOLDENSTATE': 'CA',
    'PEACHSTATE': 'GA',
    'GREATLAND': 'AK',
    'FIRSTINFLIGHT': 'NC',
    'LIVEFREEORDIE': 'NH',
  };

  static const Set<String> _blocklist = <String>{
    'LICENSE',
    'PLATE',
    'SAMPLE',
    'STATE',
    'UNITED',
    'STATES',
    'AMERICA',
    'DRIVE',
    'SAFE',
    'LIVE',
    'FREE',
    'OR',
    'DIE',
    'DEALER',
    'TEMP',
    'TEMPORARY',
    'EXPIRES',
    'EXP',
    'VISITOR',
    'WWW',
    'GOV',
    'COM',
    'DMV',
    'SHOWME',
    'SHOW',
    'ME',
    'LAND',
    'OF',
    'LINCOLN',
    'THE',
    'GREAT',
    'LAKES',
    'EMPIRE',
    'SUNSHINE',
    'GOLDEN',
    'PEACH',
    'BUCKEYE',
    'HOOSIER',
    'NATURAL',
    'WONDERFUL',
    'BEAUTIFUL',
    'FIRST',
    'FLIGHT',
    'ENCHANTMENT',
    'OUTDOORS',
    'BICENTENNIAL',
    'PASSENGER',
    'TRUCK',
    'COMMERCIAL',
  };

  static final List<(String code, String normalizedName)> _normalizedStates =
      UsStates.byCode.entries
          .map(
            (entry) => (
              entry.key,
              entry.value.toUpperCase().replaceAll(_nonLetters, ''),
            ),
          )
          .toList(growable: false);

  static final Set<String> _stateWords = _normalizedStates
      .map((entry) => entry.$2)
      .toSet();

  /// Strips non-alphanumeric characters and uppercases [rawPlate].
  String normalizePlate(String rawPlate) {
    return rawPlate.toUpperCase().replaceAll(_nonAlnum, '');
  }

  /// Validates a manually entered or scanned [rawPlate] and [rawState].
  PlateValidationResult validate({
    required String rawPlate,
    required String rawState,
  }) {
    final normalizedPlate = normalizePlate(rawPlate);
    final normalizedState = UsStates.normalizeCode(rawState);

    if (normalizedState == null) {
      return PlateValidationResult(
        normalizedPlate: normalizedPlate,
        normalizedState: rawState.trim().toUpperCase(),
        isValid: false,
        errorMessage: 'Select a valid US state.',
      );
    }
    if (normalizedPlate.isEmpty) {
      return PlateValidationResult(
        normalizedPlate: normalizedPlate,
        normalizedState: normalizedState,
        isValid: false,
        errorMessage: 'Enter a license plate number.',
      );
    }
    if (normalizedPlate.length < minPlateLength) {
      return PlateValidationResult(
        normalizedPlate: normalizedPlate,
        normalizedState: normalizedState,
        isValid: false,
        errorMessage: 'License plate must be at least $minPlateLength characters.',
      );
    }
    if (normalizedPlate.length > maxPlateLength) {
      return PlateValidationResult(
        normalizedPlate: normalizedPlate,
        normalizedState: normalizedState,
        isValid: false,
        errorMessage: 'License plate must be at most $maxPlateLength characters.',
      );
    }

    return PlateValidationResult(
      normalizedPlate: normalizedPlate,
      normalizedState: normalizedState,
      isValid: true,
    );
  }

  /// Extracts ranked license plate candidates and any recognized US state code
  /// from an on-device [VinOcrResult].
  PlateOcrExtraction extractFromOcrResult(VinOcrResult result) {
    final words = <_OcrWord>[];
    var maxX = result.imageSize.width;
    var maxY = result.imageSize.height;

    for (final block in result.blocks) {
      final rawTokens = block.text.trim().split(RegExp(r'\s+'));
      final validTokens = rawTokens
          .map(normalizePlate)
          .where((token) => token.isNotEmpty)
          .toList(growable: false);
      if (validTokens.isEmpty) {
        continue;
      }

      final box = _sanitizeBox(block.boundingBox);
      if (box.right > maxX) {
        maxX = box.right;
      }
      if (box.bottom > maxY) {
        maxY = box.bottom;
      }

      final conf = (block.confidence.clamp(0.0, 1.0) * 100.0);
      if (validTokens.length == 1 || box == Rect.zero) {
        for (final token in validTokens) {
          words.add(_OcrWord(text: token, conf: conf, box: box));
        }
      } else {
        final totalChars = validTokens.fold<int>(
          0,
          (sum, token) => sum + token.length,
        );
        var cursorX = box.left;
        for (final token in validTokens) {
          final sliceWidth = totalChars > 0
              ? box.width * (token.length / totalChars)
              : box.width / validTokens.length;
          final tokenBox = Rect.fromLTRB(
            cursorX,
            box.top,
            cursorX + sliceWidth,
            box.bottom,
          );
          cursorX += sliceWidth;
          words.add(_OcrWord(text: token, conf: conf, box: tokenBox));
        }
      }
    }

    if (words.isEmpty) {
      return const PlateOcrExtraction(candidates: <PlateCandidate>[]);
    }

    final width = maxX > 0 ? maxX : 1000.0;
    final height = maxY > 0 ? maxY : 500.0;
    final lines = _groupLines(words);
    final detectedState = _detectState(lines);
    final candidates = _pickCandidates(lines, width, height);

    return PlateOcrExtraction(
      candidates: candidates,
      detectedState: detectedState,
    );
  }

  Rect _sanitizeBox(Rect rect) {
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        !rect.right.isFinite ||
        !rect.bottom.isFinite ||
        rect.width < 0 ||
        rect.height < 0) {
      return Rect.zero;
    }
    return rect;
  }

  List<_OcrLine> _groupLines(List<_OcrWord> words) {
    final sorted = List<_OcrWord>.of(words)
      ..sort((a, b) => a.centerY.compareTo(b.centerY));
    final lines = <_OcrLine>[];

    for (final word in sorted) {
      _OcrLine? match;
      for (final line in lines) {
        final maxH = math.max(line.height, word.height);
        final tolerance = maxH > 0 ? 0.6 * maxH : 16.0;
        if ((line.centerY - word.centerY).abs() <= tolerance) {
          match = line;
          break;
        }
      }
      if (match != null) {
        match.words.add(word);
        match.centerY =
            match.words.fold<double>(0, (sum, w) => sum + w.centerY) /
            match.words.length;
        match.height = math.max(match.height, word.height);
      } else {
        lines.add(
          _OcrLine(
            centerY: word.centerY,
            height: word.height,
            words: <_OcrWord>[word],
          ),
        );
      }
    }

    for (final line in lines) {
      line.words.sort((a, b) => a.box.left.compareTo(b.box.left));
    }
    return lines;
  }

  String? _detectState(List<_OcrLine> lines) {
    String? bestCode;
    var bestLen = 0;

    void consider(String code, int scoreLen) {
      if (bestCode == null || scoreLen > bestLen) {
        bestCode = code;
        bestLen = scoreLen;
      }
    }

    for (final line in lines) {
      final joined = line.words
          .map((w) => w.text.replaceAll(_nonLetters, ''))
          .join();
      for (final (code, normalizedName) in _normalizedStates) {
        if (normalizedName.length >= 4 && joined.contains(normalizedName)) {
          consider(code, normalizedName.length);
        }
      }
      for (final entry in _stateSlogans.entries) {
        if (joined.contains(entry.key)) {
          consider(entry.value, math.max(1, entry.key.length - 3));
        }
      }
      for (final word in line.words) {
        final letters = word.text.replaceAll(_nonLetters, '');
        if (letters.length >= 6) {
          for (final (code, normalizedName) in _normalizedStates) {
            if (normalizedName.length >= 6 &&
                _levenshteinAtMostOne(letters, normalizedName) <= 1) {
              consider(code, normalizedName.length - 1);
            }
          }
        }
      }
    }
    return bestCode;
  }

  List<PlateCandidate> _pickCandidates(
    List<_OcrLine> lines,
    double imageWidth,
    double imageHeight,
  ) {
    final bestByText = <String, PlateCandidate>{};

    for (final line in lines) {
      final ws = line.words;
      for (var i = 0; i < ws.length; i++) {
        final buffer = StringBuffer();
        var confSum = 0.0;
        var chars = 0;
        var x0 = ws[i].box.left;
        var x1 = ws[i].box.right;
        var y0 = ws[i].box.top;
        var y1 = ws[i].box.bottom;

        final maxJ = math.min(ws.length, i + 3);
        for (var j = i; j < maxJ; j++) {
          final word = ws[j];
          if (j > i &&
              line.height > 0 &&
              word.box.left - ws[j - 1].box.right > 1.6 * line.height) {
            break;
          }
          final token = word.text;
          buffer.write(token);
          confSum += word.conf * token.length;
          chars += token.length;
          x0 = math.min(x0, word.box.left);
          x1 = math.max(x1, word.box.right);
          y0 = math.min(y0, word.box.top);
          y1 = math.max(y1, word.box.bottom);

          final text = buffer.toString();
          if (text.length > 8) {
            break;
          }
          if (text.length < minPlateLength) {
            continue;
          }

          final conf = chars > 0 ? confSum / chars : 0.0;
          final hasDigit = _hasDigit.hasMatch(text);
          final hasLetter = _hasLetter.hasMatch(text);
          var score = conf * 0.6;
          if (hasDigit && hasLetter) {
            score += 25;
          } else if (hasDigit) {
            score += 4;
          } else {
            score -= 8;
          }

          score += _lengthBonuses[text.length] ?? -30;

          final boxHeight = y1 - y0;
          if (boxHeight > 0 && imageHeight > 0) {
            score += math.min(25.0, (boxHeight / imageHeight) * 250.0);
          }

          if (x1 > x0 && y1 > y0 && imageWidth > 0 && imageHeight > 0) {
            final dx = ((x0 + x1) / 2 - imageWidth / 2) / (imageWidth / 2);
            final dy = ((y0 + y1) / 2 - imageHeight / 2) / (imageHeight / 2);
            final dist = math.min(1.0, math.sqrt(dx * dx + dy * dy));
            score += 12.0 * (1.0 - dist);
          }

          score -= 3.0 * (j - i);

          if (!hasDigit &&
              (_blocklist.contains(text) || _stateWords.contains(text))) {
            score -= 120;
          }
          if (text.length >= 6 &&
              _normalizedStates.any(
                (entry) =>
                    entry.$2.length >= 6 &&
                    _levenshteinAtMostOne(text, entry.$2) <= 1,
              )) {
            score -= 120;
          }

          final candidate = PlateCandidate(
            text: text,
            score: score.round(),
            confidence: conf.round(),
            boundingBox: Rect.fromLTRB(x0, y0, x1, y1),
          );
          final previous = bestByText[text];
          if (previous == null || candidate.score > previous.score) {
            bestByText[text] = candidate;
          }
        }
      }
    }

    final ranked = bestByText.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return ranked.take(5).toList(growable: false);
  }

  int _levenshteinAtMostOne(String a, String b) {
    final m = a.length;
    final n = b.length;
    if ((m - n).abs() > 1) {
      return 2;
    }
    var prev = List<int>.generate(n + 1, (j) => j);
    for (var i = 1; i <= m; i++) {
      final cur = List<int>.filled(n + 1, 0);
      cur[0] = i;
      for (var j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        cur[j] = math.min(
          math.min(prev[j] + 1, cur[j - 1] + 1),
          prev[j - 1] + cost,
        );
      }
      prev = cur;
    }
    return prev[n];
  }
}

class _OcrWord {
  _OcrWord({
    required this.text,
    required this.conf,
    required this.box,
  }) : centerY = (box.top + box.bottom) / 2,
       height = box.height;

  final String text;
  final double conf;
  final Rect box;
  final double centerY;
  final double height;
}

class _OcrLine {
  _OcrLine({
    required this.centerY,
    required this.height,
    required this.words,
  });

  double centerY;
  double height;
  final List<_OcrWord> words;
}

class _PlateFrameSample {
  const _PlateFrameSample({
    required this.reads,
    this.detectedState,
  });

  final List<(String text, double weight)> reads;
  final String? detectedState;
}

/// Accumulates multiple live OCR frames of a license plate and locks onto a
/// plate string once character-level consensus is reached across frames.
class PlateFrameAssembler {
  /// Creates a [PlateFrameAssembler].
  PlateFrameAssembler({
    this.requiredFrames = 3,
    this.minAgreement = 0.70,
    this.requiredExactMatches = 2,
    this.maxWindowFrames = 10,
  });

  /// Minimum frames matching the winning length before locking automatically.
  final int requiredFrames;

  /// Minimum per-position character agreement ratio (`0.0..1.0`) to lock.
  final double minAgreement;

  /// Minimum frames where the top read exactly matches the consensus string.
  final int requiredExactMatches;

  /// Sliding window of recent frames retained for consensus voting.
  final int maxWindowFrames;

  final List<_PlateFrameSample> _frames = <_PlateFrameSample>[];
  final Map<String, int> _stateVotes = <String, int>{};
  int _consecutiveMisses = 0;

  /// Clears all accumulated frame votes and state votes.
  void reset() {
    _frames.clear();
    _stateVotes.clear();
    _consecutiveMisses = 0;
  }

  /// Adds a single frame's [extraction] and returns the updated [PlateConsensus],
  /// or `null` if no viable plate candidate has been seen recently.
  PlateConsensus? addExtraction(
    PlateOcrExtraction extraction, {
    int minScore = PlateValidator.minLiveCandidateScore,
  }) {
    final viable = extraction.candidates
        .where((candidate) => candidate.score >= minScore)
        .take(2)
        .toList(growable: false);

    if (extraction.detectedState != null) {
      final state = extraction.detectedState!;
      _stateVotes[state] = (_stateVotes[state] ?? 0) + 1;
    }

    if (viable.isEmpty) {
      _consecutiveMisses++;
      if (_consecutiveMisses >= 4) {
        _frames.clear();
      }
      return _computeConsensus();
    }

    _consecutiveMisses = 0;
    final reads = <(String, double)>[
      (viable.first.text, 1.0),
      if (viable.length > 1) (viable[1].text, 0.5),
    ];
    _frames.add(
      _PlateFrameSample(
        reads: reads,
        detectedState: extraction.detectedState,
      ),
    );
    if (_frames.length > maxWindowFrames) {
      _frames.removeAt(0);
    }

    return _computeConsensus();
  }

  PlateConsensus? _computeConsensus() {
    if (_frames.isEmpty) {
      return null;
    }

    final lengthWeights = <int, double>{};
    for (final frame in _frames) {
      for (final (text, weight) in frame.reads) {
        lengthWeights[text.length] = (lengthWeights[text.length] ?? 0) + weight;
      }
    }
    if (lengthWeights.isEmpty) {
      return null;
    }

    final winningLength = (lengthWeights.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;

    final columns = List<Map<String, double>>.generate(
      winningLength,
      (_) => <String, double>{},
    );
    var usedFrames = 0;

    for (final frame in _frames) {
      var used = false;
      for (final (text, weight) in frame.reads) {
        if (text.length != winningLength) {
          continue;
        }
        used = true;
        for (var i = 0; i < winningLength; i++) {
          final ch = text[i];
          columns[i][ch] = (columns[i][ch] ?? 0) + weight;
        }
      }
      if (used) {
        usedFrames++;
      }
    }

    final buffer = StringBuffer();
    var minAgree = 1.0;
    for (final col in columns) {
      final totalWeight = col.values.fold<double>(0, (sum, v) => sum + v);
      final best = (col.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .first;
      buffer.write(best.key);
      if (totalWeight > 0) {
        minAgree = math.min(minAgree, best.value / totalWeight);
      }
    }

    final plate = buffer.toString();
    final exactMatches = _frames
        .where(
          (frame) =>
              frame.reads.any((read) => read.$1 == plate && read.$2 >= 1.0),
        )
        .length;

    final altTotals = <String, double>{};
    for (final frame in _frames) {
      for (final (text, weight) in frame.reads) {
        if (text != plate) {
          altTotals[text] = (altTotals[text] ?? 0) + weight;
        }
      }
    }
    final alternatives = (altTotals.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .take(3)
        .map((entry) => entry.key)
        .toList(growable: false);

    String? topState;
    var topStateVotes = 0;
    for (final entry in _stateVotes.entries) {
      if (entry.value > topStateVotes) {
        topState = entry.key;
        topStateVotes = entry.value;
      }
    }

    final isLocked = usedFrames >= requiredFrames &&
        minAgree >= minAgreement &&
        exactMatches >= requiredExactMatches;

    return PlateConsensus(
      plate: plate,
      frames: usedFrames,
      minCharAgreement: minAgree,
      exactMatches: exactMatches,
      isLocked: isLocked,
      detectedState: topState,
      alternatives: alternatives,
    );
  }
}
