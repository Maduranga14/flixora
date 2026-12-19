import 'package:drift/native.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/core/errors/app_failure.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/playback/presentation/pages/provider_management_page.dart';
import 'package:flixora/features/playback/presentation/providers/playback_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ProviderManagementPage displays providers, toggles persistence, and reflects live health updates', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: ProviderManagementPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Streaming Providers'), findsOneWidget);
    expect(find.text('Internet Archive'), findsOneWidget);
    expect(find.text('PeerTube'), findsOneWidget);
    expect(find.text('Direct HTTP'), findsWidgets);
    expect(find.text('HLS'), findsOneWidget);
    expect(find.text('Unknown'), findsNWidgets(2));

    // Toggle first provider (Internet Archive) off
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    final registry = container.read(streamingProviderRegistryProvider);
    expect(registry.getConfig('internet_archive')?.enabled, isFalse);

    const movie = MediaItem(
      externalId: '1',
      provider: MetadataProviderId.tmdb,
      mediaType: MediaType.movie,
      title: 'Test',
    );
    expect(
      registry.activeAdaptersFor(movie).map((a) => a.providerConfig.providerId),
      ['peertube'],
    );

    // Verify health updates refresh UI
    registry.recordSuccess('peertube', sourceCount: 3);
    await tester.pumpAndSettle();
    expect(find.text('Healthy'), findsOneWidget);

    registry.recordFailure(
      'peertube',
      const NetworkFailure(message: 'Instance timed out'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Degraded'), findsOneWidget);
    expect(find.text('Last error: Instance timed out'), findsOneWidget);

    registry.recordFailure(
      'peertube',
      const NetworkFailure(message: 'Instance timed out'),
    );
    registry.recordFailure(
      'peertube',
      const NetworkFailure(message: 'Instance unreachable'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Last error: Instance unreachable'), findsOneWidget);
  });
}
