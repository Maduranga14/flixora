import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../updates/presentation/widgets/software_updates_card.dart';

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key, this.showInlineHeader = true});

  final bool showInlineHeader;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final platform = ref.watch(platformInfoProvider);
    final theme = Theme.of(context);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (showInlineHeader) ...[
              AppBar(
                title: const Text('About Flixora'),
                automaticallyImplyLeading: false,
              ),
              const SizedBox(height: 8),
            ],
            Card(
              child: ListTile(
                title: const Text('Environment & Platform'),
                subtitle: Text(
                  'Env: ${config.environment.name} | Platform: ${platform.platform.name} (${platform.formFactor.name})',
                ),
              ),
            ),
            const SizedBox(height: 12),
            const SoftwareUpdatesCard(),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Metadata Attribution',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'This product uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB.',
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Anime metadata is powered by the AniList GraphQL API.',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
