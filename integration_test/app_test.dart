import 'package:drift/native.dart';
import 'package:flixora/app/app.dart';
import 'package:flixora/app/providers.dart';
import 'package:flixora/core/database/app_database.dart';
import 'package:flixora/features/discovery/domain/media_item.dart';
import 'package:flixora/features/library/domain/library_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bootstraps FlixoraApp and verifies offline library repository', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);

    final repo = container.read(libraryRepositoryProvider);
    final res = await repo.upsertWatchlistItem(
      WatchlistItem(
        id: 'tmdb:movie:1',
        externalId: '1',
        provider: MetadataProviderId.tmdb,
        mediaType: MediaType.movie,
        title: 'Integration Test Title',
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    expect(res.isSuccess, isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const FlixoraApp(),
      ),
    );

    expect(find.text('Discover'), findsWidgets);
  });
}
