import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:goresave/features/editor/domain/editor_models.dart';
import 'package:goresave/features/editor/domain/editor_notifier.dart';
import 'package:goresave/features/editor/domain/pending_edits.dart';
import 'package:goresave/l10n/app_localizations.dart';
import 'package:goresave/providers/data_providers.dart';

/// Whether the MARVIN tag of the selected save can be removed right now.
///
/// It is a private write like any other. Unless the save lies outside the save
/// folder, it also changes the profile list, which stays locked while a deleted
/// save waits to be restored.
bool canClearCheatMode(SaveInspection inspection, EditorState state) =>
    inspection.canClearCheatMode &&
    inspection.privateEditable &&
    inspection.privateTypedVerified &&
    state.codecCompressReady &&
    (state.selectedSave?.isExternal == true ||
        state.deletedSaveRecovery == null);

/// Offers to remove the MARVIN tag the game gives a savegame cheat mode was used in,
/// with an info icon that explains it.
///
/// Removing it is a normal queued edit: it lands in the save only when the user
/// saves, with the usual backup. Pressing the button again takes it back.
class CheatModeButton extends ConsumerWidget {
  const CheatModeButton({
    super.key,
    required this.notifier,
    required this.available,
    required this.syncPersistentDataList,
  });

  final EditorNotifier notifier;

  /// Whether the removal can be queued, see [canClearCheatMode].
  final bool available;

  /// Whether the game's profile list repeats the tag for this save.
  final bool syncPersistentDataList;

  /// Pending-edit registry key. One per save.
  static const String pendingKey = 'cheatMode';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (:queued, :loading) = ref.watch(
      editorProvider.select(
        (state) => (
          queued: state.pendingEdits.containsKey(pendingKey),
          loading: state.isLoading,
        ),
      ),
    );

    final button = FilledButton.tonalIcon(
      key: const ValueKey('remove-cheat-mode-button'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(queued ? Icons.undo : Icons.label_off_outlined, size: 18),
      label: Text(
        queued ? l10n.cheatModeQueued : l10n.cheatModeAction,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onPressed: loading
          ? null
          : queued
          ? () => notifier.clearPendingEdit(pendingKey)
          : available
          ? () => notifier.setPendingEdit(
              pendingKey,
              PendingSaveEdit(
                edits: const [
                  {'path': 'private.cheatMode.clear', 'value': true},
                ],
                syncPersistentDataList: syncPersistentDataList,
              ),
            )
          : null,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          // Also repeats the label, which a narrow card cuts off.
          child: Tooltip(
            message: queued
                ? '${l10n.cheatModeQueued}\n${l10n.slotRepairDiscard}'
                : l10n.cheatModeAction,
            child: button,
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          key: const ValueKey('cheat-mode-info'),
          constraints: const BoxConstraints(maxWidth: 360),
          message: available || queued
              ? l10n.cheatModeBody
              : '${l10n.cheatModeBody}\n\n${l10n.cheatModeUnavailable}',
          child: Icon(
            Icons.info_outline,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Marks a savegame in the list the way the game's own load menu does.
class CheatModeBadge extends StatelessWidget {
  const CheatModeBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: AppLocalizations.of(context).cheatModeTitle,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.tertiary,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: Text(
            'MARVIN',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onTertiary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
