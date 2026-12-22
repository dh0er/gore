import 'support/shared_planner_core.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:goresave/features/app/ui/goresave_app.dart';
import 'package:goresave/features/app/domain/ui_settings.dart';
import 'package:goresave/features/editor/domain/core_service.dart';
import 'package:goresave/features/editor/domain/editor_settings_store.dart';
import 'package:goresave/features/editor/ui/cheat_mode_button.dart';
import 'package:goresave/providers/data_providers.dart';

import 'support/ui_settings_test_store.dart';

/// A save cheat mode was used in must say so in the list and offer the way out in
/// the header card, and removing the
/// tag must reach the core as one edit that also updates the game's profile list.
void main() {
  Future<void> pumpApp(WidgetTester tester, GoresaveCoreService core) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coreServiceProvider.overrideWithValue(withSharedPlanner(core)),
          editorSettingsStoreProvider.overrideWithValue(
            const NoopEditorSettingsStore(),
          ),
          uiSettingsStoreProvider.overrideWithValue(
            TestUiSettingsStore(showObjectIds: true),
          ),
        ],
        child: const GoresaveApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  final button = find.byKey(const ValueKey('remove-cheat-mode-button'));
  bool enabled(WidgetTester tester) =>
      tester.widget<ButtonStyleButton>(button).onPressed != null;
  String info(WidgetTester tester) => tester
      .widget<Tooltip>(find.byKey(const ValueKey('cheat-mode-info')))
      .message!;

  testWidgets('the MARVIN tag is shown and removed on save', (tester) async {
    final core = _CheatModeCoreService();
    await pumpApp(tester, core);

    expect(find.byType(CheatModeBadge), findsOneWidget);
    expect(info(tester), contains('unlocks no more achievements'));
    // In the header card, right above the chapter and time.
    final top = tester.getTopLeft(button).dy;
    expect(
      top,
      greaterThan(
        tester
            .getBottomLeft(find.byKey(const ValueKey('selected-save-path')))
            .dy,
      ),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('chapter-badge'))).dy -
          tester.getBottomLeft(button).dy,
      inInclusiveRange(4, 12),
    );

    // By keyboard too: the focus stays, so a second press takes it back.
    Focus.of(tester.element(find.text('Remove MARVIN tag'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('MARVIN tag will be removed on save'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('Remove MARVIN tag'), findsOneWidget);

    // One press queues it — no confirmation step, another press takes it back.
    await tester.tap(find.text('Remove MARVIN tag'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('MARVIN tag will be removed on save'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Save (1)'), findsNothing);

    await tester.tap(find.text('Remove MARVIN tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save (1)'));
    await tester.pumpAndSettle();
    final write = core.requests.singleWhere((r) => r.command == 'write_save');
    expect(write.payload['edits'], [
      {'path': 'private.cheatMode.clear', 'value': true},
    ]);
    expect(write.payload['syncPersistentDataList'], true);
    // The save and the list are read again after writing, and the tag is gone.
    expect(button, findsNothing);
    expect(find.byType(CheatModeBadge), findsNothing);
  });

  testWidgets('without write capability the button is off and says why', (
    tester,
  ) async {
    await pumpApp(tester, _CheatModeCoreService(canCompress: false));

    expect(enabled(tester), isFalse);
    expect(info(tester), contains('cannot be written'));
  });

  testWidgets('a core that does not offer the removal gets no action', (
    tester,
  ) async {
    await pumpApp(tester, _CheatModeCoreService(offered: false));

    expect(enabled(tester), isFalse);
  });

  testWidgets('a save without the tag shows neither button nor badge', (
    tester,
  ) async {
    await pumpApp(tester, _CheatModeCoreService(cheatMode: false));

    expect(button, findsNothing);
    expect(find.byType(CheatModeBadge), findsNothing);
  });
}

class _RecordedRequest {
  const _RecordedRequest(this.command, this.payload);
  final String command;
  final Map<String, Object?> payload;
}

/// A save cheat mode was used in, until it is written.
class _CheatModeCoreService implements GoresaveCoreService {
  _CheatModeCoreService({
    this.cheatMode = true,
    this.offered = true,
    this.canCompress = true,
  });

  final bool cheatMode;

  /// Whether the core advertises the removal for this save.
  final bool offered;

  /// Whether the codec can compress; without it no private edit can be written.
  final bool canCompress;
  final requests = <_RecordedRequest>[];

  /// Whether a save went through; the tag is no longer reported.
  bool _written = false;

  static const _cheesePath = '/Script/Angelscript.ItFo_Cheese';

  @override
  String get description => 'cheat-mode-fake-core';

  @override
  bool get isAvailable => true;

  @override
  Future<Map<String, Object?>> execute(
    String command, {
    Map<String, Object?> payload = const {},
  }) async {
    requests.add(_RecordedRequest(command, Map<String, Object?>.from(payload)));
    switch (command) {
      case 'scan_save_dir':
        return {
          'ok': true,
          'data': {
            'saveRoot': r'C:\tmp\saves',
            'saves': [
              {
                'path': r'C:\tmp\saves\G1R-001.sav',
                'slot': 'G1R-001',
                'format': 'GSAV',
                'fileSize': 914367,
                'sha1': 'abc',
                'status': 'ok',
                'persistentProfileId': 0,
                'playerSaveName': 'Save',
                'chapterId': 1,
                'autoSave': true,
                'slotName': 'G1R-001',
                'cheatMode': cheatMode && !_written,
              },
            ],
            'profiles': [
              {
                'profileId': 0,
                'profileName': '0',
                'quickSaveSlots': <String>[],
                'autoSaveSlots': <String>[],
                'savedSlots': ['G1R-001'],
              },
            ],
            'activeProfileId': 0,
          },
        };
      case 'inspect_save':
        return {
          'ok': true,
          'data': {
            'format': 'GSAV',
            'path': payload['path'],
            'slot': 'G1R-001',
            'size': 914367,
            'sha1': 'abc',
            'cheatMode': cheatMode && !_written,
            'public': {'slotName': 'G1R-001', 'playerSaveName': 'Save'},
            'persistent': {'chapterId': 1, 'timePlayedSeconds': 60},
            'private': {
              'status': 'decoded',
              'preview': false,
              'writable': [if (offered) 'private.cheatMode.clear'],
              'decompressedSize': 9,
              'typedParse': {'status': 'ok', 'propertyCount': 1, 'maxDepth': 1},
              'player': {
                'saveVersionNumber': 17,
                'playerName': 'Hero',
                'attributes': <Object?>[],
                'writable': <String>[],
              },
              'npc': {'hasNpcs': true},
              'inventory': {
                'itemStackCount': 1,
                'itemScope': 'player_inventory_region',
                'items': [
                  {
                    'id': 'ItFo_Cheese',
                    'path': _cheesePath,
                    'count': 3,
                    'removable': true,
                    'slotId': 0,
                    'containerType': 'MainContainer',
                  },
                ],
                'mainContainerPaths': [_cheesePath],
                'writable': ['private.inventory.setItemCount'],
              },
            },
          },
        };
      case 'list_backups':
        return {
          'ok': true,
          'data': {
            'path': payload['path'],
            'backups': <Object?>[],
            'companionBackups': <Object?>[],
          },
        };
      case 'check_codec':
        return {
          'ok': true,
          'data': {
            'available': true,
            'canDecompress': true,
            'canCompress': canCompress,
            'status': 'ready',
            'adapter': 'pure_rust_kraken',
            'message': 'Codec host is ready.',
          },
        };
      case 'private.characters.list':
        return {
          'ok': true,
          'data': {
            'total': 1,
            'characters': [
              {
                'globalId': 'Lizard-A',
                'uniqueName': 'Lizard',
                'isDead': false,
                'hasInventory': true,
                'hasKnowledge': false,
                'hasEvents': false,
              },
            ],
          },
        };
      case 'private.npc.list':
        return {
          'ok': true,
          'data': {
            'total': 1,
            'offset': 0,
            'limit': payload['limit'] ?? 100,
            'count': 1,
            'npcs': [
              {'id': 'Lizard-A', 'name': 'Lizard A'},
            ],
          },
        };
      case 'private.npc.inventory':
        return {
          'ok': true,
          'data': {
            'id': payload['id'],
            'itemStackCount': 1,
            'items': [
              {
                'id': 'ItFo_Cheese',
                'path': _cheesePath,
                'count': 1,
                'removable': true,
                'slotId': 0,
                'containerType': 'MainContainer',
              },
            ],
            'mainContainerPaths': [_cheesePath],
            'writable': ['private.inventory.setItemCount'],
          },
        };
      case 'private.npc.attributes':
        return {
          'ok': true,
          'data': {'attributes': <Object?>[]},
        };
      case 'write_save':
        _written = true;
        return {
          'ok': true,
          'data': {'backupPath': r'C:\tmp\saves\G1R-001.sav.bak.1'},
        };
      default:
        return {
          'ok': false,
          'error': {'message': 'Unhandled fake command $command'},
        };
    }
  }
}
