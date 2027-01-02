import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'book_tint.dart';
import 'theme.dart';
import 'ui.dart';
import 'word_picker.dart';
import 'word_range.dart';

/// What to keep, and a note if one was written.
typedef QuoteChoice = ({WordRange words, String? note});

/// Save [words] as a quote: take in the sentences before or after them
/// (within their chapter), or only a few of the words; add a note, then Save.
/// Null if closed instead.
Future<QuoteChoice?> showQuoteSheet(BuildContext context, {required ReadingLayout layout, required WordRange words}) {
  final (chapterFirst, chapterCount) = layout.chapterRange(layout.chapterOfUnit(words.first));
  final chapterEnd = chapterFirst + chapterCount;
  var first = words.first;
  var end = words.last + 1;
  var chosen = words;
  // Not disposed when the sheet closes: it is still drawn while it slides away.
  final note = TextEditingController();
  return showModalBottomSheet<QuoteChoice>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => carryTint(
      context,
      Padding(
        // Above the keyboard while the note is typed.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: StatefulBuilder(
          builder: (ctx, setState) {
            final count = end - first;
            final whole = chosen.first == first && chosen.last == end - 1 && isWhole(layout, chosen);
            // A sentence more is taken whole; one fewer takes its words along.
            void before(int next) => setState(() {
                  if (next < first || chosen.first < next) {
                    chosen = chosen.last < next
                        ? wholeSentences(layout, next, end - 1)
                        : (first: next, start: 0, last: chosen.last, end: chosen.end);
                  }
                  first = next;
                });
            void after(int next) => setState(() {
                  if (next > end || chosen.last >= next) {
                    chosen = chosen.first >= next
                        ? wholeSentences(layout, first, next - 1)
                        : (
                            first: chosen.first,
                            start: chosen.start,
                            last: next - 1,
                            end: layout.units[next - 1].text.length,
                          );
                  }
                  end = next;
                });
            Widget step(String label, {required VoidCallback? less, required VoidCallback? more}) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.outlined(
                      tooltip: 'One sentence fewer $label',
                      onPressed: less,
                      icon: const Icon(Icons.remove_rounded, size: 18),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                      child: Text(label, style: Skin.ui(size: 13.5, weight: FontWeight.w600, color: Skin.inkSoftOn(ctx))),
                    ),
                    IconButton.outlined(
                      tooltip: 'One sentence more $label',
                      onPressed: more,
                      icon: const Icon(Icons.add_rounded, size: 18),
                    ),
                  ],
                );
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Save a quote', style: Skin.title(ctx, size: 20)),
                    const SizedBox(height: Gap.m),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.3),
                      child: SingleChildScrollView(
                        // Room for the marks at the words' two ends.
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        child: WordPicker(
                          layout: layout,
                          first: first,
                          last: end - 1,
                          chosen: chosen,
                          onChosen: (next) => setState(() => chosen = next),
                          style: TextStyle(
                            fontFamily: 'Newsreader',
                            fontStyle: FontStyle.italic,
                            fontSize: 17,
                            height: 1.45,
                            color: Skin.inkOn(ctx),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: Gap.xs),
                    Text('Draw across words to keep only those.',
                        style: Skin.ui(size: 13, weight: FontWeight.w500, color: Skin.inkSoftOn(ctx))),
                    const SizedBox(height: Gap.m),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: Gap.m,
                      runSpacing: Gap.s,
                      children: [
                        step(
                          'before',
                          less: first < words.first ? () => before(first + 1) : null,
                          more: first > chapterFirst && count < mostSentences ? () => before(first - 1) : null,
                        ),
                        step(
                          'after',
                          less: end > words.last + 1 ? () => after(end - 1) : null,
                          more: end < chapterEnd && count < mostSentences ? () => after(end + 1) : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    TextField(
                      autofillHints: null, // nothing to autofill (it offered a phone number)
                      controller: note,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 280,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Add a note (optional)'),
                    ),
                    const SizedBox(height: Gap.s),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, (words: chosen, note: note.text)),
                      child: Text(count == 1 || !whole ? 'Save' : 'Save $count sentences'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// Write or change the note on a saved quote. Null if cancelled; empty to
/// remove the note.
Future<String?> askNote(BuildContext context, {String initial = ''}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    animationStyle: sheetMotion(context),
    builder: (ctx) => AlertDialog(
      title: Text(initial.isEmpty ? 'Add a note' : 'Your note'),
      content: TextField(
        autofillHints: null, // nothing to autofill (it offered a phone number)
        controller: controller,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        maxLength: 280,
        textCapitalization: TextCapitalization.sentences,
        style: Skin.ui(size: 15.5, weight: FontWeight.w500, color: Skin.inkOn(ctx)),
        decoration: const InputDecoration(hintText: 'Why this line?'),
      ),
      actions: [
        if (initial.isNotEmpty) TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Remove')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
      ],
    ),
  );
  // Not disposed: the dialog still draws the field while it closes.
  return result;
}
