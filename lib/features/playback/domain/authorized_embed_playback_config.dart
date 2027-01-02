import 'dynamic_provider_spec.dart';
import 'playable_source.dart';

/// Immutable configuration passed to the sandboxed embed playback layer when
/// the user explicitly selects an authorized `embeddedDeferred` source.
class AuthorizedEmbedPlaybackConfig {
  const AuthorizedEmbedPlaybackConfig({
    required this.source,
    required this.allowedOrigins,
    this.allowJavaScript = false,
    this.allowSubframeHttps = false,
    this.allowedSubframeOrigins = const <String>{},
    this.blockPopups = false,
    this.blockAdOverlays = false,
    this.adOverlaySelectors = const <String>[],
    this.embedMode = EmbedMode.directNavigation,
    this.mediaTitle,
    this.seasonNumber,
    this.episodeNumber,
  });

  final PlayableSource source;
  final Set<String> allowedOrigins;
  final bool allowJavaScript;
  final bool allowSubframeHttps;
  final Set<String> allowedSubframeOrigins;
  final bool blockPopups;
  final bool blockAdOverlays;
  final List<String> adOverlaySelectors;
  final EmbedMode embedMode;
  final String? mediaTitle;
  final int? seasonNumber;
  final int? episodeNumber;
}
