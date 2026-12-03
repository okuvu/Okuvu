import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/app_colors.dart';
import '../chat/widgets/grounding_card.dart';
import 'library_api.dart';
import 'worksheet_screen.dart';

/// 5-4-3-2-1 grounding, opened from the Library.
///
/// The exercise itself is the approved one that already existed — the same
/// [GroundingCard] the chat uses, with its own wording and its existing
/// optional note per sense. What this screen adds is the closing line and the
/// buttons at the end.
///
/// The "How are you feeling now?" slider that used to sit above the closing
/// line is gone (owner's instruction, 3 Dec 2026): a rating asked at the end of
/// every exercise was "taxing every time", so the before/after rating feature
/// is out of the flow until it is asked for again. The approved closing copy and
/// the buttons are untouched.
class GroundingScreen extends ConsumerWidget {
  const GroundingScreen({super.key});

  static const _toolId = 'grounding_5431';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entryAsync = ref.watch(libraryEntryProvider(_toolId));

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft),
          onPressed: () => context.go('/library'),
        ),
        title: const Text('5-4-3-2-1 grounding'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          const GroundingCard(),
          const SizedBox(height: 24),
          entryAsync.when(
            loading: () => const SizedBox.shrink(),
            error: (_, __) => const SizedBox.shrink(),
            data: (result) {
              // Grounding is an open exercise, so a refusal here means the
              // catalogue row moved; the card above still works, so the ending
              // simply does not claim anything.
              if (result is! LibraryEntryReady) return const SizedBox.shrink();
              final entry = result.entry;
              final closing = entry.content['closing'] as Map?;
              return _Ending(
                closingText: closing?['text'] as String?,
                buttons: (closing?['buttons'] as List?)
                        ?.whereType<Map>()
                        .map((b) => (
                              label: b['label'] as String? ?? '',
                              action: b['action'] as String? ?? 'done',
                            ))
                        .toList() ??
                    const [],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Ending extends StatelessWidget {
  const _Ending({
    required this.closingText,
    required this.buttons,
  });

  final String? closingText;
  final List<({String label, String action})> buttons;

  @override
  Widget build(BuildContext context) {
    if (closingText == null && buttons.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (closingText != null)
          Text(
            closingText!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              height: 1.5,
              color: AppColors.charcoalInk,
            ),
          ),
        const SizedBox(height: 20),
        for (final button in buttons)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: button.action == 'treasure_box'
                // The approved closing button. It opens the box itself now:
                // reaching it is one of the two ways the owner asked for after
                // grounding, and it is deliberately not on the crisis screen.
                ? OutlinedButton(
                    key: const Key('grounding_open_treasure'),
                    onPressed: () => context.push('/treasure'),
                    child: Text(button.label),
                  )
                : FilledButton(
                    onPressed: () => context.go('/library'),
                    child: Text(button.label),
                  ),
          ),
      ],
    );
  }
}
