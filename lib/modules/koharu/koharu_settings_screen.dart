import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/koharu_sync_service.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/reveal_in_file_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Settings screen for Better Koharu GCP cross-functionality:
/// paths, translated output destination, CBZ vs folder export, watched exports,
/// library badges, live disk watching, and manual manga <-> project links.
class KoharuSettingsScreen extends ConsumerWidget {
  const KoharuSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(koharuSettingsProvider);
    final notifier = ref.read(koharuSettingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Better Koharu GCP'),
        actions: [
          TextButton.icon(
            icon: const Icon(Symbols.translate_rounded, size: 18),
            label: const Text('Open Hub'),
            onPressed: () => context.push('/koharu'),
          ),
        ],
      ),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error loading settings: $err')),
        data: (settings) {
          return ListView(
            padding: tvPageInsets,
            children: [
              ShioriSettingsGroup(
                title: 'General',
                children: [
                  ShioriSwitchRow(
                    title: 'Enable Better Koharu GCP integration',
                    subtitle:
                        'Show Koharu actions, direct reading, and project syncing across Mangayomi.',
                    value: settings.enabled,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(enabled: v),
                    ),
                  ),
                  ShioriSwitchRow(
                    title: 'Show Koharu badges in Library',
                    subtitle:
                        'Display translation/export chips on library covers with matching Koharu projects.',
                    value: settings.showLibraryBadges,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(showLibraryBadges: v),
                    ),
                  ),
                  ShioriSwitchRow(
                    title: 'Watch Koharu folders for live updates',
                    subtitle:
                        'Automatically refresh open status and translation progress when Koharu changes.',
                    value: settings.autoWatchDisk,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(autoWatchDisk: v),
                    ),
                  ),
                  ShioriSwitchRow(
                    title: 'Open Better Koharu GCP after sending',
                    subtitle:
                        'Focus or launch Better Koharu GCP.app automatically after creating/appending a project.',
                    value: settings.autoOpenKoharuOnSend,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(autoOpenKoharuOnSend: v),
                    ),
                  ),
                  ShioriSwitchRow(
                    title: 'Skip duplicate pages when appending',
                    subtitle:
                        'Avoid importing identical page images that already exist in the target .khr project.',
                    value: settings.skipDuplicatePagesOnSend,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(skipDuplicatePagesOnSend: v),
                    ),
                  ),
                ],
              ),
              ShioriSettingsGroup(
                title: 'Translated Output in Mangayomi',
                children: [
                  ShioriSettingRow(
                    icon: Symbols.drive_file_move_rounded,
                    title: 'Output destination',
                    subtitle: describeKoharuOutputDestination(settings),
                    onTap: () => _pickOutputDestination(
                      context,
                      ref,
                      settings,
                    ),
                  ),
                  if (settings.outputDestination ==
                      KoharuOutputDestination.dedicatedLocalFolder)
                    ShioriSettingRow(
                      icon: Symbols.label_rounded,
                      title: 'Dedicated local folder name',
                      subtitle: settings.dedicatedFolderName,
                      onTap: () => _editTextSetting(
                        context,
                        title: 'Dedicated Local Folder Name',
                        initialValue: settings.dedicatedFolderName,
                        onSave: (val) => notifier.updateSettings(
                          (s) => s.copyWith(
                            dedicatedFolderName: val.trim().isEmpty
                                ? 'Koharu Translated'
                                : val.trim(),
                          ),
                        ),
                      ),
                    ),
                  if (settings.outputDestination ==
                      KoharuOutputDestination.customFolder)
                    ShioriSettingRow(
                      icon: Symbols.folder_rounded,
                      title: 'Custom output folder',
                      subtitle: settings.customOutputDirectory.isEmpty
                          ? 'Not set (tap to choose)'
                          : settings.customOutputDirectory,
                      trailing: settings.customOutputDirectory.isNotEmpty
                          ? IconButton(
                              tooltip: 'Reveal in Finder',
                              icon: const Icon(Symbols.folder_open_rounded),
                              onPressed: () => revealInFileManager(
                                settings.customOutputDirectory,
                              ),
                            )
                          : null,
                      onTap: () async {
                        final picked = await FilePicker.getDirectoryPath(
                          dialogTitle: 'Choose translated manga output folder',
                        );
                        if (picked != null) {
                          await notifier.updateSettings(
                            (s) => s.copyWith(customOutputDirectory: picked),
                          );
                        }
                      },
                    ),
                  ShioriSwitchRow(
                    title: 'Pack synced translations as CBZ archives',
                    subtitle:
                        'When off, saves loose PNG pages inside a chapter subfolder instead.',
                    value: settings.exportAsCbz,
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(exportAsCbz: v),
                    ),
                  ),
                  ShioriSettingRow(
                    icon: Symbols.folder_zip_rounded,
                    title: 'Watched Koharu export folder (optional)',
                    subtitle: settings.watchedExportDirectory.isEmpty
                        ? 'None — set this if you manually export CBZ/PNGs from Koharu into a folder'
                        : settings.watchedExportDirectory,
                    trailing: settings.watchedExportDirectory.isNotEmpty
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Import exports now',
                                icon: const Icon(Symbols.sync_rounded),
                                onPressed: () => _importWatchedNow(
                                  ref,
                                  settings,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Clear watched folder',
                                icon: const Icon(Symbols.close_rounded),
                                onPressed: () => notifier.updateSettings(
                                  (s) => s.copyWith(watchedExportDirectory: ''),
                                ),
                              ),
                            ],
                          )
                        : null,
                    onTap: () async {
                      final picked = await FilePicker.getDirectoryPath(
                        dialogTitle: 'Choose Koharu manual exports folder',
                      );
                      if (picked != null) {
                        await notifier.updateSettings(
                          (s) => s.copyWith(watchedExportDirectory: picked),
                        );
                      }
                    },
                  ),
                ],
              ),
              ShioriSettingsGroup(
                title: 'Better Koharu GCP Paths',
                children: [
                  ShioriSettingRow(
                    icon: Symbols.apps_rounded,
                    title: 'Better Koharu GCP app path',
                    subtitle: settings.resolvedKoharuAppPath,
                    onTap: () => _editTextSetting(
                      context,
                      title: 'Better Koharu GCP App Path',
                      initialValue: settings.resolvedKoharuAppPath,
                      onSave: (val) => notifier.updateSettings(
                        (s) => s.copyWith(koharuAppPath: val.trim()),
                      ),
                    ),
                  ),
                  ShioriSettingRow(
                    icon: Symbols.folder_copy_rounded,
                    title: 'Koharu projects directory',
                    subtitle: settings.resolvedProjectsDirectory,
                    trailing: IconButton(
                      tooltip: 'Reveal in Finder',
                      icon: const Icon(Symbols.folder_open_rounded),
                      onPressed: () => revealInFileManager(
                        settings.resolvedProjectsDirectory,
                      ),
                    ),
                    onTap: () async {
                      final picked = await FilePicker.getDirectoryPath(
                        dialogTitle: 'Choose Koharu projects folder',
                      );
                      if (picked != null) {
                        await notifier.updateSettings(
                          (s) => s.copyWith(projectsDirectory: picked),
                        );
                      }
                    },
                  ),
                  ShioriSettingRow(
                    icon: Symbols.data_object_rounded,
                    title: 'Koharu App Support directory',
                    subtitle: settings.resolvedAppSupportDirectory,
                    trailing: IconButton(
                      tooltip: 'Reveal in Finder',
                      icon: const Icon(Symbols.folder_open_rounded),
                      onPressed: () => revealInFileManager(
                        settings.resolvedAppSupportDirectory,
                      ),
                    ),
                    onTap: () async {
                      final picked = await FilePicker.getDirectoryPath(
                        dialogTitle: 'Choose Koharu App Support folder',
                      );
                      if (picked != null) {
                        await notifier.updateSettings(
                          (s) => s.copyWith(appSupportDirectory: picked),
                        );
                      }
                    },
                  ),
                  ShioriSettingRow(
                    icon: Symbols.tune_rounded,
                    title: 'Koharu config.toml path',
                    subtitle: settings.resolvedConfigTomlPath,
                    onTap: () => _editTextSetting(
                      context,
                      title: 'Koharu config.toml Path',
                      initialValue: settings.resolvedConfigTomlPath,
                      onSave: (val) => notifier.updateSettings(
                        (s) => s.copyWith(configTomlPath: val.trim()),
                      ),
                    ),
                  ),
                ],
              ),
              if (settings.mangaProjectLinks.isNotEmpty)
                ShioriSettingsGroup(
                  title:
                      'Manual Manga ↔ Koharu Links (${settings.mangaProjectLinks.length})',
                  children: [
                    for (final entry in settings.mangaProjectLinks.entries)
                      ShioriSettingRow(
                        icon: Symbols.link_rounded,
                        title: entry.value,
                        subtitle: entry.key,
                        trailing: IconButton(
                          tooltip: 'Remove link',
                          icon: const Icon(Symbols.link_off_rounded),
                          onPressed: () => notifier.updateSettings((s) {
                            final next = Map<String, String>.from(
                              s.mangaProjectLinks,
                            )..remove(entry.key);
                            return s.copyWith(
                              mangaProjectLinks: Map.unmodifiable(next),
                            );
                          }),
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _pickOutputDestination(
    BuildContext context,
    WidgetRef ref,
    KoharuSettings settings,
  ) async {
    final chosen = await showDialog<KoharuOutputDestination>(
      context: context,
      builder: (dialogCtx) => ShioriDialog(
        title: 'Translated Output Destination',
        content: RadioGroup<KoharuOutputDestination>(
          groupValue: settings.outputDestination,
          onChanged: (v) => Navigator.pop(dialogCtx, v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<KoharuOutputDestination>(
                title: Text(
                  'Dedicated local folder ("${settings.dedicatedFolderName}")',
                ),
                subtitle: const Text(
                  'Keeps Koharu translations cleanly separated and auto-registered in Mangayomi.',
                ),
                value: KoharuOutputDestination.dedicatedLocalFolder,
              ),
              const RadioListTile<KoharuOutputDestination>(
                title: Text('Default Mangayomi local/ library'),
                subtitle: Text(
                  'Places translated CBZ/folders directly in Mangayomi/local.',
                ),
                value: KoharuOutputDestination.defaultLocalLibrary,
              ),
              const RadioListTile<KoharuOutputDestination>(
                title: Text('Custom folder'),
                subtitle: Text(
                  'Choose any directory on disk (registered as a Mangayomi local folder).',
                ),
                value: KoharuOutputDestination.customFolder,
              ),
            ],
          ),
        ),
        actions: [
          ShioriButton.quiet(
            label: 'Cancel',
            onPressed: () => Navigator.pop(dialogCtx),
          ),
        ],
      ),
    );
    if (chosen == null) return;
    await ref
        .read(koharuSettingsProvider.notifier)
        .updateSettings((s) => s.copyWith(outputDestination: chosen));
  }

  Future<void> _editTextSetting(
    BuildContext context, {
    required String title,
    required String initialValue,
    required Future<void> Function(String value) onSave,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => ShioriDialog(
        title: title,
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          ShioriButton.quiet(
            label: 'Cancel',
            onPressed: () => Navigator.pop(dialogCtx, false),
          ),
          ShioriButton(
            label: 'Save',
            onPressed: () => Navigator.pop(dialogCtx, true),
          ),
        ],
      ),
    );
    final text = controller.text;
    controller.dispose();
    if (saved == true) {
      await onSave(text);
    }
  }

  Future<void> _importWatchedNow(
    WidgetRef ref,
    KoharuSettings settings,
  ) async {
    try {
      final res = await ref
          .read(koharuSyncServiceProvider)
          .importExportsFromPath(
            ref: ref,
            sourcePath: settings.watchedExportDirectory,
            settings: settings,
          );
      botToast(
        res.importedCount > 0
            ? 'Imported ${res.importedCount} exported titles'
            : 'No new or updated exports found',
        tone: ShioriToastTone.success,
        second: 4,
      );
    } catch (e) {
      botToast('Import failed: $e', tone: ShioriToastTone.error, second: 5);
    }
  }
}
