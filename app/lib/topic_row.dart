import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'organise.dart';
import 'theme.dart';

/// The topics of what a page lists (its articles' tags), under the page's
/// name: one picked narrows the page to it, and picked again lets go.
class TopicRow extends StatelessWidget {
  const TopicRow({
    super.key,
    required this.topics,
    required this.chosen,
    required this.onPick,
    this.books,
    this.onlyBooks = false,
    this.anthology = 0,
    this.onlyAnthology = false,
    this.onBooks,
    this.onAnthology,
  });

  final List<({String name, int count})> topics;

  /// The key of the tag picked.
  final String? chosen;

  /// How many here are books, not articles; null for no such topic.
  final int? books;
  final bool onlyBooks;

  /// How many here are in the anthology: they come first, when there are any.
  final int anthology;
  final bool onlyAnthology;
  final ValueChanged<String> onPick;
  final VoidCallback? onBooks;
  final VoidCallback? onAnthology;

  @override
  Widget build(BuildContext context) {
    // The [starred] one is the anthology: filled, with the star its tiles
    // have, for it is the reader's own choice and not one more tag.
    Widget topic(String name, int count, bool on, VoidCallback? onTap, {bool starred = false}) => Semantics(
          selected: on,
          button: true,
          // Taller to touch than it looks.
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
            borderRadius: BorderRadius.circular(Radii.pill),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap?.call();
            },
            child: Center(
              child: AnimatedContainer(
                duration: Motion.of(context, Motion.quick),
                curve: Motion.out,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: starred && on
                      ? Skin.accentFillOf(context)
                      : on || starred
                          ? Skin.accentOf(context).withValues(alpha: 0.18)
                          : Colors.transparent,
                  borderRadius: BorderRadius.circular(Radii.pill),
                  border: Border.all(
                    color: starred
                        ? Colors.transparent
                        : on
                            ? Skin.accentOf(context)
                            : Skin.outlineOn(context),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (starred) ...[
                      Icon(
                        Icons.star_rounded,
                        // With its name, where the text is large.
                        size: MediaQuery.textScalerOf(context).scale(15),
                        color: on ? Skin.onAccentOf(context) : Skin.accentInkOf(context),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      '$name $count',
                      style: Skin.ui(
                        size: 13,
                        weight: on ? FontWeight.w700 : FontWeight.w500,
                        color: starred && on
                            ? Skin.onAccentOf(context)
                            : on || starred
                                ? Skin.inkOn(context)
                                : Skin.inkSoftOn(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ),
        );
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Gap.page),
        children: [
          if (anthology > 0) ...[
            topic('Anthology', anthology, onlyAnthology, onAnthology, starred: true),
            const SizedBox(width: 14),
          ],
          for (final t in topics) ...[
            topic(t.name, t.count, chosen == tagKey(t.name), () => onPick(tagKey(t.name))),
            const SizedBox(width: 6),
          ],
          if (books case final n?) topic('Books', n, onlyBooks, onBooks),
        ],
      ),
    );
  }
}
