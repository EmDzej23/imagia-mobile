import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/primary_button.dart';
import '../../wordart/parse_texts.dart';
import '../../wordart/starter_words.dart';

/// Amber for word-art warnings (too-long phrase, duplicates).
const Color _warn = Color(0xFFF2D28B);

/// `base` plus the phrases of `add` it doesn't have yet (case-insensitive), in order.
List<String> _merge(List<String> base, Iterable<String> add) {
  final out = [...base];
  for (final p in add) {
    if (!out.any((x) => x.toLowerCase() == p.toLowerCase())) out.add(p);
  }
  return out;
}

/// What the sheet holds while open. Read after it closes, however it closed (Done
/// button, swipe down, tap above it, back), so nothing typed is ever lost.
class _Session {
  _Session(this.list);
  List<String> list;
  String draft = '';

  /// The list with a half-typed word committed too.
  List<String> get finalList =>
      _merge(list, splitPhrases(draft).where((p) => !isPhraseTooLong(p)));
}

/// The word art "Your words" sheet (port of the web's words window, adapted to a
/// phone): add, edit and remove the words and phrases the picture is written in.
/// Everything is a draft until the sheet closes; closing applies it — the words are
/// re-packed once, not on every keystroke. Splitting and the per-phrase word limit
/// follow parse_texts.dart, like the rest of word art.
Future<void> showWordArtWordsSheet(
  BuildContext context, {
  required String value,
  required ValueChanged<String> onApply,
}) async {
  final before = parseTextPhrases(value);
  final session = _Session([...before]);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _WordsSheet(session: session),
  );
  final after = session.finalList;
  if (after.join('\n') != before.join('\n')) onApply(after.join('\n'));
}

class _WordsSheet extends StatefulWidget {
  const _WordsSheet({required this.session});

  final _Session session;

  @override
  State<_WordsSheet> createState() => _WordsSheetState();
}

class _WordsSheetState extends State<_WordsSheet> {
  late final List<String> _initial = [...widget.session.list];
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  String? _notice;

  /// Row being edited inline (null = none).
  int? _editing;
  final TextEditingController _editText = TextEditingController();
  final FocusNode _editFocus = FocusNode();

  /// The list just before "Clear all", so one tap can bring it back.
  List<String>? _cleared;

  List<String> get _list => widget.session.list;
  set _list(List<String> v) => widget.session.list = v;

  @override
  void initState() {
    super.initState();
    _editFocus.addListener(() {
      // Tapping elsewhere finishes the edit, like pressing Done.
      if (!_editFocus.hasFocus && _editing != null) _saveEdit(_editing!);
    });
    // An empty list: straight to typing. With words already there, the keyboard
    // would cover them — let the user look first.
    if (_list.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inputFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    _editText.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  void _setDraft(String v) => widget.session.draft = v;

  void _add(String raw) {
    final parts = splitPhrases(raw);
    if (parts.isEmpty) return;
    final tooLong = parts.where(isPhraseTooLong).toList();
    final ok = parts.where((p) => !isPhraseTooLong(p)).toList();
    final next = _merge(_list, ok);
    final added = next.length - _list.length;
    setState(() {
      _list = next;
      _cleared = null;
      // A too-long phrase stays in the box so it can be shortened.
      _input.text = tooLong.join(' • ');
      _setDraft(_input.text);
      _notice = tooLong.isNotEmpty
          ? 'A phrase can have at most $maxPhraseWords words — shorten it and add again.'
          : (ok.isNotEmpty && added == 0 ? 'Already in your list.' : null);
    });
    if (added > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  void _addTheme(StarterTheme theme) {
    setState(() {
      _list = _merge(_list, theme.words);
      _cleared = null;
      _notice = null;
    });
  }

  void _startEdit(int i) {
    setState(() {
      _editing = i;
      _editText.text = _list[i];
      _editText.selection = TextSelection.collapsed(
        offset: _editText.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editFocus.requestFocus();
    });
  }

  void _saveEdit(int i) {
    if (_editing != i || i >= _list.length) return;
    final parts = splitPhrases(_editText.text);
    if (parts.any(isPhraseTooLong)) {
      setState(
        () => _notice =
            'A phrase can have at most $maxPhraseWords words — shorten it.',
      );
      // Keep editing (unless focus left for good — then drop the change).
      if (_editFocus.hasFocus) return;
      setState(() => _editing = null);
      return;
    }
    setState(() {
      final rest = [..._list]..removeAt(i);
      if (parts.isNotEmpty) {
        final before = rest.sublist(0, i);
        final after = rest.sublist(i);
        _list = _merge(_merge(before, parts), after);
      } else {
        _list = rest;
      }
      _editing = null;
      _notice = null;
    });
  }

  void _remove(int i) {
    setState(() {
      _list = [..._list]..removeAt(i);
      _editing = null;
      _cleared = null;
    });
  }

  void _clearAll() {
    setState(() {
      _cleared = [..._list];
      _list = [];
      _editing = null;
    });
  }

  void _undoClear() {
    final back = _cleared;
    if (back == null) return;
    setState(() {
      _list = _merge(back, _list);
      _cleared = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final usable = _list.where((p) => !isPhraseTooLong(p)).length;
    final tooLongCount = _list.length - usable;
    final changed =
        _list.join('\n') != _initial.join('\n') ||
        _input.text.trim().isNotEmpty;
    final status = usable == 0
        ? 'No words yet — add a name to start.'
        : usable >= wordsTarget
        ? '✓ $usable words — looking rich'
        : '$usable of $wordsTarget words — add ${wordsTarget - usable} more '
              'for the best look';
    final statusColor = usable >= wordsTarget
        ? AppColors.success
        : (usable > 0 ? _warn : AppColors.textSecondary);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      // Lift the whole sheet above the keyboard.
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle + header
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screen,
                AppSpacing.x3,
                AppSpacing.x2,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text('Your words', style: AppTypography.title),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.close,
                          color: AppColors.textSecondary,
                        ),
                        tooltip: 'Close',
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.x2),
                    child: Text(
                      'Names, nicknames, places, dates, song lines, inside jokes — '
                      'each one becomes part of the picture.',
                      style: AppTypography.caption,
                    ),
                  ),
                ],
              ),
            ),
            // Add
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screen,
                AppSpacing.x3,
                AppSpacing.screen,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          focusNode: _inputFocus,
                          maxLength: 80,
                          onChanged: (v) {
                            _setDraft(v);
                            setState(() => _notice = null);
                          },
                          // Enter adds and keeps the keyboard up for the next one.
                          onSubmitted: (v) {
                            _add(v);
                            _inputFocus.requestFocus();
                          },
                          textInputAction: TextInputAction.done,
                          textCapitalization: TextCapitalization.sentences,
                          style: AppTypography.body,
                          decoration: InputDecoration(
                            hintText: _list.isEmpty
                                ? 'Type a name, word or phrase…'
                                : 'Add another…',
                            counterText: '',
                            isDense: true,
                            filled: true,
                            fillColor: AppColors.background,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.control,
                              ),
                              borderSide: const BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.x2),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _input,
                        builder: (_, v, _) => FilledButton(
                          onPressed: v.text.trim().isEmpty
                              ? null
                              : () {
                                  _add(_input.text);
                                  _inputFocus.requestFocus();
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryBright,
                            foregroundColor: AppColors.textPrimary,
                            minimumSize: const Size(64, 46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.control,
                              ),
                            ),
                          ),
                          child: const Text('Add'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.x1),
                  Text(
                    _notice ??
                        'Up to $maxPhraseWords words per phrase · paste a list '
                            '(one per line or a • b • c)',
                    style: AppTypography.caption.copyWith(
                      color: _notice != null ? _warn : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            // Status + list + ideas (scrolls)
            Flexible(
              child: ListView(
                controller: _scroll,
                shrinkWrap: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screen,
                  AppSpacing.x3,
                  AppSpacing.screen,
                  AppSpacing.x3,
                ),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          status,
                          style: AppTypography.caption.copyWith(
                            color: statusColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (_cleared != null)
                        TextButton(
                          onPressed: _undoClear,
                          child: const Text('Undo clear'),
                        )
                      else if (_list.isNotEmpty)
                        TextButton(
                          onPressed: _clearAll,
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.textMuted,
                          ),
                          child: const Text('Clear all'),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.x1),
                  if (_list.isEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.x4,
                        horizontal: AppSpacing.x3,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text(
                        'Your words will be listed here. Start with a name — it '
                        'makes the picture personal.',
                        textAlign: TextAlign.center,
                        style: AppTypography.caption,
                      ),
                    )
                  else
                    for (var i = 0; i < _list.length; i++) _row(i),
                  if (tooLongCount > 0) ...[
                    const SizedBox(height: AppSpacing.x2),
                    Text(
                      tooLongCount == 1
                          ? '1 phrase has more than $maxPhraseWords words and is '
                                'left out of the picture (⚠). Tap it to shorten it.'
                          : '$tooLongCount phrases have more than $maxPhraseWords '
                                'words and are left out of the picture (⚠). Tap one '
                                'to shorten it.',
                      style: AppTypography.caption.copyWith(color: _warn),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.x4),
                  Text('Need ideas?', style: AppTypography.label),
                  const SizedBox(height: AppSpacing.x1),
                  Text(
                    'Tap a theme to add its words, then add your own — above all '
                    'a name.',
                    style: AppTypography.caption,
                  ),
                  const SizedBox(height: AppSpacing.x2),
                  Wrap(
                    spacing: AppSpacing.x2,
                    runSpacing: AppSpacing.x2,
                    children: [
                      for (final theme in starterThemes)
                        ActionChip(
                          onPressed: () => _addTheme(theme),
                          label: Text(
                            '${theme.emoji} ${theme.label}',
                            style: AppTypography.caption.copyWith(
                              color: AppColors.textPrimary,
                            ),
                          ),
                          backgroundColor: AppColors.background,
                          side: const BorderSide(color: AppColors.border),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            // Footer
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              padding: EdgeInsets.fromLTRB(
                AppSpacing.screen,
                AppSpacing.x3,
                AppSpacing.screen,
                // Safe area only when the keyboard is down.
                AppSpacing.x3 +
                    (keyboard > 0 ? 0 : MediaQuery.paddingOf(context).bottom),
              ),
              child: PrimaryButton(
                label: changed ? '✨ Show in picture' : 'Done',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(int i) {
    final p = _list[i];
    final tooLong = isPhraseTooLong(p);
    final editing = _editing == i;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.x1 + 2),
      child: Container(
        decoration: BoxDecoration(
          color: tooLong ? _warn.withValues(alpha: 0.08) : AppColors.background,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: editing
                ? AppColors.primaryBright
                : (tooLong ? _warn.withValues(alpha: 0.45) : AppColors.border),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: editing
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.x3,
                      ),
                      child: TextField(
                        controller: _editText,
                        focusNode: _editFocus,
                        maxLength: 80,
                        style: AppTypography.body,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _saveEdit(i),
                        decoration: const InputDecoration(
                          counterText: '',
                          isDense: true,
                          border: InputBorder.none,
                        ),
                      ),
                    )
                  : InkWell(
                      onTap: () => _startEdit(i),
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.x3,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            if (tooLong) ...[
                              const Icon(
                                Icons.warning_amber_rounded,
                                size: 16,
                                color: _warn,
                              ),
                              const SizedBox(width: AppSpacing.x1),
                            ],
                            Expanded(
                              child: Text(
                                p,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.body.copyWith(
                                  color: tooLong
                                      ? _warn
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            IconButton(
              onPressed: () => _remove(i),
              icon: const Icon(Icons.close, size: 18),
              color: AppColors.textMuted,
              tooltip: 'Remove "$p"',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
