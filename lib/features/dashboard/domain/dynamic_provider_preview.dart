import 'dart:convert';

import '../../playback/domain/dynamic_provider_spec.dart';
import '../../playback/domain/dynamic_provider_spec_validator.dart';
import '../../playback/domain/playable_source.dart';
import '../../playback/domain/safe_json_path.dart';

class PreviewExtractedSource {
  const PreviewExtractedSource({
    required this.url,
    required this.formatLabel,
    required this.isSafeUrl,
    this.title,
    this.quality,
    this.subtitleCount = 0,
  });

  final String url;
  final String formatLabel;
  final bool isSafeUrl;
  final String? title;
  final String? quality;
  final int subtitleCount;
}

class DynamicMappingPreviewResult {
  const DynamicMappingPreviewResult({
    this.items = const <PreviewExtractedSource>[],
    this.skippedUnsafeCount = 0,
    this.errorMessage,
  });

  final List<PreviewExtractedSource> items;
  final int skippedUnsafeCount;
  final String? errorMessage;

  bool get hasError => errorMessage != null;
}

/// Runs a local, zero-network dry-run of [DynamicResponseMapping] against an
/// admin-pasted sample JSON payload.
class DynamicProviderPreviewEvaluator {
  const DynamicProviderPreviewEvaluator._();

  static DynamicMappingPreviewResult evaluate({
    required String sampleJsonText,
    required DynamicResponseMapping mapping,
    int maxResults = 20,
  }) {
    final trimmed = sampleJsonText.trim();
    if (trimmed.isEmpty) {
      return const DynamicMappingPreviewResult(
        errorMessage: 'Paste a sample JSON response first.',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return const DynamicMappingPreviewResult(
        errorMessage: 'Sample response is not valid JSON.',
      );
    }

    if (mapping.successCheck != null) {
      final actual = SafeJsonPath.extract(decoded, mapping.successCheck!.path);
      if (actual != mapping.successCheck!.equals) {
        return DynamicMappingPreviewResult(
          errorMessage:
              'Success check failed at "${mapping.successCheck!.path}": '
              'expected "${mapping.successCheck!.equals}", got "$actual".',
        );
      }
    }

    final rawItems = SafeJsonPath.extract(decoded, mapping.itemsPath);
    if (rawItems is! List) {
      return DynamicMappingPreviewResult(
        errorMessage:
            'items_path "${mapping.itemsPath}" did not resolve to a JSON array.',
      );
    }

    final extracted = <PreviewExtractedSource>[];
    var skippedUnsafe = 0;
    for (final rawItem in rawItems) {
      if (extracted.length >= maxResults) break;
      final url = SafeJsonPath.extractString(rawItem, mapping.fields.url);
      if (url == null) continue;

      final isSafe = DynamicProviderSpecValidator.isSafeHttpsUrl(url);
      if (!isSafe) {
        skippedUnsafe++;
      }

      final title = SafeJsonPath.extractString(rawItem, mapping.fields.title);
      final quality =
          SafeJsonPath.extractString(rawItem, mapping.fields.quality);
      final formatLabel = _detectFormatLabel(rawItem, url, mapping);

      var subCount = 0;
      if (mapping.fields.subtitlesPath != null) {
        final subs = SafeJsonPath.extract(
          rawItem,
          mapping.fields.subtitlesPath!,
        );
        if (subs is List) subCount = subs.length;
      }

      extracted.add(
        PreviewExtractedSource(
          url: url,
          formatLabel: formatLabel,
          isSafeUrl: isSafe,
          title: title,
          quality: quality,
          subtitleCount: subCount,
        ),
      );
    }

    if (extracted.isEmpty) {
      return const DynamicMappingPreviewResult(
        errorMessage: 'No playback URLs were extracted using the current field paths.',
      );
    }

    return DynamicMappingPreviewResult(
      items: extracted,
      skippedUnsafeCount: skippedUnsafe,
    );
  }

  static String _detectFormatLabel(
    Object? rawItem,
    String rawUrl,
    DynamicResponseMapping mapping,
  ) {
    final fd = mapping.formatDetection;
    switch (fd.strategy) {
      case FormatDetectionStrategy.fixed:
        return fd.fixedFormat != null
            ? sourceTypeToSpecWire(fd.fixedFormat!)
            : 'unknown';
      case FormatDetectionStrategy.fieldMap:
        final hint =
            SafeJsonPath.extractString(rawItem, mapping.fields.formatHint)
                ?.toLowerCase();
        if (hint != null && fd.valueMap.containsKey(hint)) {
          return sourceTypeToSpecWire(fd.valueMap[hint]!);
        }
        return _inferFromUrl(rawUrl);
      case FormatDetectionStrategy.auto:
        return _inferFromUrl(rawUrl);
    }
  }

  static String _inferFromUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    final path = uri?.path.toLowerCase() ?? '';
    if (path.endsWith('.m3u8')) return sourceTypeToSpecWire(SourceType.hls);
    if (path.endsWith('.mp4') ||
        path.endsWith('.webm') ||
        path.endsWith('.mkv') ||
        path.endsWith('.mov')) {
      return sourceTypeToSpecWire(SourceType.directHttp);
    }
    return 'unknown';
  }
}
