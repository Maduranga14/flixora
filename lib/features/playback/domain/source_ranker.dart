import 'playable_source.dart';

/// Ranks authorized [PlayableSource] candidates by content classification
/// (full movie > unknown > trailer/clip), compatibility, quality, language,
/// and reliability.
class SourceRanker {
  const SourceRanker({
    this.preferredLanguage = 'en',
  });

  final String preferredLanguage;

  List<PlayableSource> rank(List<PlayableSource> candidates) {
    final authorized = candidates
        .where((s) => s.isPlayableAndAuthorized)
        .toList(growable: true);

    authorized.sort((a, b) => _score(b).compareTo(_score(a)));
    return authorized;
  }

  double _score(PlayableSource source) {
    var score = 0.0;

    // 0. Content classification: fullMovie >> unknown >> trailer/teaser/clip/promo
    score += switch (source.contentKind) {
      SourceContentKind.fullMovie => 100.0,
      SourceContentKind.unknown => 40.0,
      SourceContentKind.trailer => -50.0,
      SourceContentKind.teaser => -55.0,
      SourceContentKind.clip => -60.0,
      SourceContentKind.promotional => -65.0,
    };

    // 1. Format compatibility (HLS adaptive streams slightly preferred over single file)
    score += switch (source.type) {
      SourceType.hls => 40.0,
      SourceType.directHttp => 35.0,
      SourceType.torrentDeferred => 0.0,
      SourceType.embeddedDeferred => 0.0,
    };

    // 2. Video resolution / quality
    final height = source.qualityHeight ?? 480;
    score += (height.clamp(0, 2160) / 2160.0) * 30.0;

    // 3. Language match
    final lang = source.language?.toLowerCase();
    if (lang != null && lang.startsWith(preferredLanguage.toLowerCase())) {
      score += 10.0;
    }

    // 4. Subtitle availability
    if (source.subtitles.isNotEmpty) {
      score += 5.0;
    }

    // 5. Provider reliability
    score += source.reliabilityScore.clamp(0.0, 1.0) * 15.0;

    return score;
  }
}
