import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/dio_client.dart';
import '../domain/embed_provider.dart';
import 'embed_feed_parser.dart';

enum EmbedFeedKind { movieNew, movieAdd, tvNew, tvAdd, episodeLatest }

/// Fetches and parses configured API feeds for [EmbedProvider]s using Flixora's
/// existing [Dio] networking stack.
class EmbedFeedClient {
  EmbedFeedClient({
    required this.dio,
    required this.logger,
    this.parser = const EmbedFeedParser(),
  });

  final Dio dio;
  final AppLogger logger;
  final EmbedFeedParser parser;

  /// Builds and validates the HTTPS feed request URI for [provider] and [kind].
  Result<Uri> buildFeedUri({
    required EmbedProvider provider,
    required EmbedFeedKind kind,
    int page = 1,
  }) {
    if (!provider.enabled) {
      return FailureResult<Uri>(
        ValidationFailure(
          message: 'Provider "${provider.name}" is disabled.',
          code: 'provider_disabled',
        ),
      );
    }

    final baseUri = Uri.tryParse(provider.apiBaseUrl.trim());
    if (baseUri == null ||
        baseUri.scheme.toLowerCase() != 'https' ||
        baseUri.host.isEmpty ||
        baseUri.userInfo.isNotEmpty) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message:
              'API base URL must be a valid HTTPS URL with no credentials.',
          code: 'invalid_api_base_url',
        ),
      );
    }

    final endpoint = endpointFor(provider, kind);
    var path = endpoint.path.trim();
    if (path.isEmpty) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'Feed endpoint path cannot be empty.',
          code: 'empty_endpoint_path',
        ),
      );
    }

    final safePage = page < 1 ? 1 : page;
    final hasPagePlaceholder = path.contains('{page}');
    if (hasPagePlaceholder) {
      path = path.replaceAll('{page}', '$safePage');
    }
    path = path.replaceAll(RegExp(r'/+'), '/');
    if (!path.startsWith('/')) {
      path = '/$path';
    }

    final combined = baseUri.resolve(path);
    final Uri finalUri;
    if (!hasPagePlaceholder && endpoint.supportsPagination && safePage > 1) {
      finalUri = combined.replace(
        queryParameters: <String, String>{
          ...combined.queryParameters,
          'page': '$safePage',
        },
      );
    } else {
      finalUri = combined;
    }

    if (finalUri.scheme.toLowerCase() != 'https' ||
        finalUri.host.toLowerCase() != baseUri.host.toLowerCase()) {
      return const FailureResult<Uri>(
        ValidationFailure(
          message: 'Constructed feed URL failed domain validation.',
          code: 'invalid_feed_url',
        ),
      );
    }

    return Success<Uri>(finalUri);
  }

  EmbedFeedEndpointConfig endpointFor(
    EmbedProvider provider,
    EmbedFeedKind kind,
  ) {
    return switch (kind) {
      EmbedFeedKind.movieNew => provider.movieNewEndpoint,
      EmbedFeedKind.movieAdd => provider.movieAddEndpoint,
      EmbedFeedKind.tvNew => provider.tvNewEndpoint,
      EmbedFeedKind.tvAdd => provider.tvAddEndpoint,
      EmbedFeedKind.episodeLatest => provider.episodeLatestEndpoint,
    };
  }

  EmbedContentType contentTypeFor(EmbedFeedKind kind) {
    return switch (kind) {
      EmbedFeedKind.movieNew ||
      EmbedFeedKind.movieAdd => EmbedContentType.movie,
      EmbedFeedKind.tvNew ||
      EmbedFeedKind.tvAdd ||
      EmbedFeedKind.episodeLatest => EmbedContentType.tv,
    };
  }

  Future<Result<EmbedFeedResponse>> fetchFeed({
    required EmbedProvider provider,
    required EmbedFeedKind kind,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final uriRes = buildFeedUri(provider: provider, kind: kind, page: page);
    if (uriRes.isFailure) {
      return FailureResult<EmbedFeedResponse>(uriRes.failureOrNull!);
    }

    final uri = uriRes.valueOrNull!;
    final endpoint = endpointFor(provider, kind);
    final fallbackType = contentTypeFor(kind);

    try {
      final options = Options(
        method: endpoint.method.toUpperCase(),
        followRedirects: false,
      );
      final resp = await dio.requestUri<dynamic>(
        uri,
        options: options,
        cancelToken: cancelToken,
      );

      Object? data = resp.data;
      if (data is String) {
        try {
          data = jsonDecode(data);
        } catch (_) {
          return const FailureResult<EmbedFeedResponse>(
            ValidationFailure(
              message: 'Invalid API response: malformed JSON.',
              code: 'invalid_api_response',
            ),
          );
        }
      }

      return parser.parse(data, fallbackType: fallbackType);
    } on DioException catch (e) {
      logger.warning(
        'EmbedFeedClient',
        'API connection failure for ${provider.id} (${kind.name})',
        e,
      );
      return FailureResult<EmbedFeedResponse>(mapDioExceptionToFailure(e));
    }
  }
}
