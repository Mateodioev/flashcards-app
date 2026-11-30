import 'package:flashcards2/domain/entities/scheduling.dart';
import 'package:flashcards2/domain/enums.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:flashcards2/presentation/screens/ai_settings_screen.dart';
import 'package:flashcards2/presentation/screens/backup_section.dart';
import 'package:flashcards2/presentation/screens/onboarding_screen.dart';
import 'package:flashcards2/presentation/screens/reminder_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// App preferences.
///
/// Writes through the repository and invalidates the settings provider, so the
/// app re-reads from the database rather than keeping a second copy in memory
/// that could drift from the stored value.
class SettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: settings.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('Could not load settings.'),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () => ref.invalidate(appSettingsProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
        data: (value) => ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          children: <Widget>[
            const _SectionHeader('Appearance'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: RadioGroup<AppThemeMode>(
                groupValue: value.themeMode,
                onChanged: (selected) async {
                  if (selected == null) return;
                  await _setTheme(ref, selected);
                },
                child: Column(
                  children: <Widget>[
                    for (final mode in AppThemeMode.values)
                      RadioListTile<AppThemeMode>(
                        dense: true,
                        value: mode,
                        title: Text(_themeLabel(mode)),
                        subtitle: mode == AppThemeMode.system
                            ? const Text('Follows your device setting')
                            : null,
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            const _SectionHeader('Scheduling'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: ListTile(
                leading: const Icon(Icons.schedule_outlined),
                title: const Text('Day starts at'),
                subtitle: Text(
                  '${value.dayCutoffHour.toString().padLeft(2, '0')}:00 — a '
                  'review before this still counts as the previous day',
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () =>
                    _changeDayCutoff(context, ref, value.dayCutoffHour),
              ),
            ),
            const SizedBox(height: 6),
            const _SectionHeader('Onboarding'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                children: <Widget>[
                  ListTile(
                    enabled: false,
                    leading: const Icon(Icons.psychology_outlined),
                    title: const Text('Working memory span'),
                    subtitle: Text(
                      value.memorySpan == null
                          ? 'Not measured — run onboarding'
                          : '${value.memorySpan} items — measured during '
                              'onboarding',
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.replay_outlined),
                    title: const Text('Run onboarding again'),
                    subtitle: const Text(
                      'Re-measure your memory span and calibration',
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const OnboardingScreen(isRerun: true),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    value: value.forcedGenerationBarrier,
                    onChanged: (enabled) => _setBarrier(ref, enabled),
                    title: const Text('Require recall before revealing'),
                    subtitle: const Text(
                      'The answer stays hidden until you attempt it. '
                      'Useful if you tend to recognise answers without '
                      'recalling them.',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            const _SectionHeader('Reminders'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: ListTile(
                leading: const Icon(Icons.alarm_outlined),
                title: const Text('Study reminders'),
                subtitle: const Text(
                  'Daily reminders for everything, a course, or a theme',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReminderSettingsScreen(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const _SectionHeader('Backup'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: BackupSection(),
              ),
            ),
            const SizedBox(height: 6),
            const _SectionHeader('AI import'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('Image to flashcards'),
                subtitle: Text(_aiSubtitle(value)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AiSettingsScreen(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const _SectionHeader('About'),
            Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.4),
                ),
              ),
              child: const _AboutTile(),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  static String _themeLabel(AppThemeMode mode) {
    return switch (mode) {
      AppThemeMode.system => 'Match device',
      AppThemeMode.light => 'Light',
      AppThemeMode.dark => 'Dark',
    };
  }

  /// Summarises the AI configuration without revealing the key.
  ///
  /// This reads the database row only, and the key deliberately is not in it,
  /// so the text must **not** claim the feature is enabled. Whether a key is
  /// stored is decided on the AI screen, which can query the keystore.
  static String _aiSubtitle(AppSettings value) {
    final model = value.apiModelId;
    if (model != null && model.isNotEmpty) return 'Model chosen — $model';
    if (value.apiBaseUrl != null) return 'Endpoint set, no model chosen';
    return 'Off — set up an endpoint to enable it';
  }
}

Future<void> _setTheme(WidgetRef ref, AppThemeMode mode) async {
  final repository = ref.read(settingsRepositoryProvider);
  final current = await repository.read();
  await repository.update(current.copyWith(themeMode: mode));
  ref.invalidate(appSettingsProvider);
}

Future<void> _setBarrier(WidgetRef ref, bool enabled) async {
  final repository = ref.read(settingsRepositoryProvider);
  final current = await repository.read();
  await repository.update(current.copyWith(forcedGenerationBarrier: enabled));
  ref.invalidate(appSettingsProvider);
}

/// The day cutoff was a display row before; it is now a real setting, written
/// through the same read-update-invalidate path as every other change here.
Future<void> _changeDayCutoff(
  BuildContext context,
  WidgetRef ref,
  int currentHour,
) async {
  final selected = await showDialog<int>(
    context: context,
    builder: (_) => _DayCutoffDialog(currentHour: currentHour),
  );
  if (selected == null || selected == currentHour) return;

  final repository = ref.read(settingsRepositoryProvider);
  final current = await repository.read();
  await repository.update(current.copyWith(dayCutoffHour: selected));
  ref.invalidate(appSettingsProvider);
}

/// Picks the hour (0-23) at which "today" rolls over for scheduling.
class _DayCutoffDialog extends StatefulWidget {
  const new({required this.currentHour});

  final int currentHour;

  @override
  State<_DayCutoffDialog> createState() => _DayCutoffDialogState();
}

class _DayCutoffDialogState extends State<_DayCutoffDialog> {
  late int _hour = widget.currentHour;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Day starts at'),
      content: SizedBox(
        width: double.maxFinite,
        child: DropdownButton<int>(
          value: _hour,
          isExpanded: true,
          items: <DropdownMenuItem<int>>[
            for (var hour = 0; hour < 24; hour++)
              DropdownMenuItem<int>(
                value: hour,
                child: Text('${hour.toString().padLeft(2, '0')}:00'),
              ),
          ],
          onChanged: (value) => setState(() => _hour = value ?? _hour),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_hour),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Shows the app name with the version and build, read from the package at
/// runtime so the string can never drift from pubspec.
class _AboutTile extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snapshot) {
        final info = snapshot.data;
        return ListTile(
          leading: const Icon(Icons.style_outlined),
          title: Text(
            info == null
                ? '…'
                : '${info.appName} ${info.version} (${info.buildNumber})',
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const new(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Exposed for the settings-navigation entry point.
const String settingsTitle = 'Settings';

/// Re-exported so callers do not need a second import for the entity type.
typedef AppSettingsEntity = AppSettings;
