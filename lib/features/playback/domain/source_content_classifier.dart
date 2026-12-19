import '../../discovery/domain/media_item.dart';
import 'playable_source.dart';

/// Result of classifying a candidate media source.
class SourceClassificationResult {
  const SourceClassificationResult({
    required this.kind,
    required this.reason,
  });

  final SourceContentKind kind;
  final String reason;
}

/// Classifies playable sources into [SourceContentKind] using provider
/// metadata, filenames, tags, collections, and duration comparisons.
///
/// Uncertain classifications always fall back to [SourceContentKind.unknown];
/// duration alone never promotes a source to [SourceContentKind.fullMovie].
class SourceContentClassifier {
  const SourceContentClassifier();

  static final RegExp _teaserPattern = RegExp(
    r'\b(teaser|sneak\s*peek)\b',
    caseSensitive: false,
  );
  static final RegExp _trailerPattern = RegExp(
    r'\b(trailer|theatrical\s+trailer)\b',
    caseSensitive: false,
  );
  static final RegExp _promoPattern = RegExp(
    r'\b(promo|promotional|commercial|tv\s*spot)\b',
    caseSensitive: false,
  );
  static final RegExp _clipPattern = RegExp(
    r'\b(clip|preview|sample|excerpt|featurette|behind\s+the\s+scenes)\b',
    caseSensitive: false,
  );

  SourceClassificationResult classify({
    required MediaItem item,
    String? sourceTitle,
    String? description,
    String? fileName,
    List<String> tags = const <String>[],
    List<String> collections = const <String>[],
    Duration? actualDuration,
  }) {
    final textFields = <String>[
      ?sourceTitle,
      ?fileName,
      ...tags,
      ...collections,
      ?description,
    ].join(' ').replaceAll(RegExp(r'[_\-.]+'), ' ');

    // 1. Keyword classification (protects against misleading filenames/durations)
    if (_teaserPattern.hasMatch(textFields)) {
      return const SourceClassificationResult(
        kind: SourceContentKind.teaser,
        reason: 'Matched teaser keyword in metadata or filename.',
      );
    }
    if (_trailerPattern.hasMatch(textFields)) {
      return const SourceClassificationResult(
        kind: SourceContentKind.trailer,
        reason: 'Matched trailer keyword in metadata or filename.',
      );
    }
    if (_promoPattern.hasMatch(textFields)) {
      return const SourceClassificationResult(
        kind: SourceContentKind.promotional,
        reason: 'Matched promotional keyword in metadata or filename.',
      );
    }
    if (_clipPattern.hasMatch(textFields)) {
      return const SourceClassificationResult(
        kind: SourceContentKind.clip,
        reason: 'Matched clip/preview/sample keyword in metadata or filename.',
      );
    }

    // 2. Duration & title corroboration (never classify as fullMovie by duration alone)
    if (actualDuration == null || actualDuration <= Duration.zero) {
      return const SourceClassificationResult(
        kind: SourceContentKind.unknown,
        reason: 'Actual media duration is unavailable.',
      );
    }

    final expectedMinutes = item.runtimeMinutes;
    if (expectedMinutes == null || expectedMinutes <= 0) {
      return const SourceClassificationResult(
        kind: SourceContentKind.unknown,
        reason: 'Expected runtime unavailable; cannot verify full movie by duration alone.',
      );
    }

    final titleMatches = _titlesOverlap(item.title, sourceTitle ?? fileName ?? '');
    if (!titleMatches) {
      return const SourceClassificationResult(
        kind: SourceContentKind.unknown,
        reason: 'Source title could not be corroborated with target title.',
      );
    }

    final actualSeconds = actualDuration.inSeconds;
    final expectedSeconds = expectedMinutes * 60;
    final ratio = actualSeconds / expectedSeconds;

    if (ratio >= 0.75 && ratio <= 1.35) {
      return SourceClassificationResult(
        kind: SourceContentKind.fullMovie,
        reason:
            'Duration (${actualDuration.inMinutes}m) matches expected runtime (${expectedMinutes}m).',
      );
    }

    if (ratio < 0.5) {
      return SourceClassificationResult(
        kind: SourceContentKind.unknown,
        reason:
            'Duration (${actualDuration.inMinutes}m) is much shorter than expected (${expectedMinutes}m).',
      );
    }

    return const SourceClassificationResult(
      kind: SourceContentKind.unknown,
      reason: 'Duration outside verified full-movie range.',
    );
  }

  bool _titlesOverlap(String target, String candidate) {
    final targetWords = _normalizeWords(target);
    final candidateWords = _normalizeWords(candidate);
    if (targetWords.isEmpty || candidateWords.isEmpty) return false;
    final overlap = targetWords.intersection(candidateWords);
    return overlap.isNotEmpty && overlap.length >= (targetWords.length / 2).ceil();
  }

  Set<String> _normalizeWords(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .toSet();
  }
}
