import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/collab_api.dart';
import '../../state/collab_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_card.dart';
import '../../widgets/primary_button.dart';

// Invites to a group mosaic by account address (server: lib/collab-invites.ts) — in-app
// only, no email: people on Imagia see them here and on the web; everyone else gets the
// space's link from the organiser.

final _addressRe = RegExp(r'^[^\s@<>,;]+@[^\s@<>,;]+\.[A-Za-z]{2,24}$');

/// Splits what was typed / pasted into addresses (commas, spaces, new lines, ;).
List<String> splitAddresses(String raw) => [
  for (final p in raw.split(RegExp(r'[\s,;]+')))
    if (p.trim().isNotEmpty) p.trim().toLowerCase(),
];

bool looksLikeAddress(String s) => _addressRe.hasMatch(s);

/// The organiser's "Invite people on Imagia" sheet (in-app invites, no email).
Future<void> showInviteByEmailSheet(BuildContext context, String shareId) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _InviteSheet(shareId: shareId),
  );
}

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet({required this.shareId});
  final String shareId;

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final List<String> _list = [];
  bool _busy = false;
  String? _note;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Moves what's typed into the list; anything that isn't an address stays typed.
  void _take() {
    final parts = splitAddresses(_input.text);
    if (parts.isEmpty) return;
    final bad = <String>[];
    setState(() {
      for (final p in parts) {
        if (!looksLikeAddress(p)) {
          bad.add(p);
        } else if (!_list.contains(p)) {
          _list.add(p);
        }
      }
      _input.text = bad.join(' ');
      _note = bad.isEmpty ? null : 'That doesn’t look like an email address.';
    });
  }

  Future<void> _send() async {
    _take();
    if (_list.isEmpty) {
      setState(() => _note = 'Add at least one email address.');
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    final res = await ref
        .read(collabApiProvider)
        .sendInvites(widget.shareId, List.of(_list));
    if (!mounted) return;
    if (!res.isOk || res.data == null) {
      setState(() {
        _busy = false;
        _note = res.status == 401
            ? 'Sign in again to invite people.'
            : (res.error ?? 'Could not send the invites. Try again.');
      });
      return;
    }
    ref.invalidate(spaceInvitesProvider(widget.shareId));
    final r = res.data!;
    final reasons = <String, int>{};
    for (final why in r.skipped.values) {
      reasons[why] = (reasons[why] ?? 0) + 1;
    }
    String plural(int n, String one, String many) => n == 1 ? one : many;
    final extra = [
      if (reasons['already'] != null)
        '${reasons['already']} already ${plural(reasons['already']!, 'was', 'were')} invited',
      if (reasons['limit'] != null)
        '${reasons['limit']} not sent — daily limit reached, try again tomorrow',
      if (reasons['invalid'] != null)
        '${reasons['invalid']} not a valid address',
      if (reasons['self'] != null) 'you don’t need to invite yourself',
    ];
    final msg = r.sent.isEmpty
        ? (extra.isEmpty
              ? 'No invites sent.'
              : 'No invites sent: ${extra.join(', ')}.')
        : 'Invited ${r.sent.length} ${plural(r.sent.length, 'person', 'people')}'
              '${extra.isEmpty ? '' : ' (${extra.join(', ')})'}.';
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screen,
        AppSpacing.x3,
        AppSpacing.screen,
        AppSpacing.x4 + keyboard,
      ),
      child: SingleChildScrollView(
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
            const SizedBox(height: AppSpacing.x4),
            Text('Invite people on Imagia', style: AppTypography.title),
            const SizedBox(height: AppSpacing.x1),
            Text(
              'Enter the email address they use for Imagia. They’ll see the invite in '
              'the app and on the web (or as soon as they join with that address). '
              'No email is sent.',
              style: AppTypography.caption,
            ),
            const SizedBox(height: AppSpacing.x1),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () {
                  final name =
                      ref
                          .read(collabStateProvider(widget.shareId))
                          .value
                          ?.name ??
                      'our mosaic';
                  SharePlus.instance.share(
                    ShareParams(
                      text: collabInviteMessage(name, widget.shareId),
                    ),
                  );
                },
                icon: const Icon(Icons.ios_share, size: 16),
                label: const Text('Not on Imagia? Send them the link'),
              ),
            ),
            const SizedBox(height: AppSpacing.x4),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    focusNode: _focus,
                    autofocus: true,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    textInputAction: TextInputAction.done,
                    style: AppTypography.body,
                    onChanged: (v) {
                      // A separator typed or pasted: take what's before it.
                      if (RegExp(r'[\s,;]').hasMatch(v)) _take();
                    },
                    onSubmitted: (_) {
                      _take();
                      _focus.requestFocus();
                    },
                    decoration: InputDecoration(
                      hintText: 'name@example.com',
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.x2),
                FilledButton(
                  onPressed: _busy ? null : _take,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryBright,
                    foregroundColor: AppColors.textPrimary,
                    minimumSize: const Size(64, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                    ),
                  ),
                  child: const Text('Add'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.x1),
            Text(
              _note ??
                  'Paste several at once — separated by commas, spaces or new lines.',
              style: AppTypography.caption.copyWith(
                color: _note != null
                    ? const Color(0xFFF2D28B)
                    : AppColors.textMuted,
              ),
            ),
            if (_list.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.x3),
              Wrap(
                spacing: AppSpacing.x2,
                runSpacing: AppSpacing.x2,
                children: [
                  for (final a in _list)
                    InputChip(
                      label: Text(
                        a,
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                      onDeleted: _busy
                          ? null
                          : () => setState(() => _list.remove(a)),
                      backgroundColor: AppColors.background,
                      side: const BorderSide(color: AppColors.border),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.x4),
            PrimaryButton(
              label: _list.length > 1
                  ? 'Send ${_list.length} invites'
                  : 'Send invite',
              icon: Icons.send_outlined,
              loading: _busy,
              onPressed: _busy ? null : _send,
            ),
          ],
        ),
      ),
    );
  }
}

/// The organiser's list of invited addresses and how far each got.
class SpaceInvitesList extends ConsumerWidget {
  const SpaceInvitesList({super.key, required this.shareId});
  final String shareId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(spaceInvitesProvider(shareId)).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    final joined = list.where((i) => i.status == 'joined').length;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Invited (${list.length})${joined > 0 ? ' · $joined added photos' : ''}',
            style: AppTypography.label,
          ),
          const SizedBox(height: AppSpacing.x2),
          for (final i in list.take(30))
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.x1),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      i.address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.x2),
                  _StatusPill(status: i.status),
                ],
              ),
            ),
          if (list.length > 30)
            Text('…and ${list.length - 30} more', style: AppTypography.caption),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'joined' => ('added photos', AppColors.success),
      'opened' => ('opened', AppColors.accent),
      _ => ('invited', AppColors.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(
        label,
        style: AppTypography.caption.copyWith(color: color, fontSize: 11),
      ),
    );
  }
}

/// "You're invited": email invites waiting for this user, each with Open and dismiss.
/// Nothing at all when there are none.
class MyInvitesSection extends ConsumerWidget {
  const MyInvitesSection({super.key, this.padding = EdgeInsets.zero});
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(myCollabInvitesProvider).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final inv in list) ...[
            _InviteCard(invite: inv),
            const SizedBox(height: AppSpacing.x2),
          ],
        ],
      ),
    );
  }
}

class _InviteCard extends ConsumerWidget {
  const _InviteCard({required this.invite});
  final CollabInvite invite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final who = invite.inviterName?.trim().isNotEmpty == true
        ? invite.inviterName!.trim()
        : 'Someone';
    return AppCard(
      highlighted: !invite.opened,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.x4,
        AppSpacing.x3,
        AppSpacing.x1,
        AppSpacing.x3,
      ),
      onTap: () => context.push('/collab/${invite.shareId}'),
      child: Row(
        children: [
          const Text('📸', style: TextStyle(fontSize: 26)),
          const SizedBox(width: AppSpacing.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$who invited you', style: AppTypography.label),
                const SizedBox(height: 2),
                Text(
                  'Add your photos to “${invite.name}”${invite.kind == 'live' ? ' (live)' : ''}',
                  style: AppTypography.caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => context.push('/collab/${invite.shareId}'),
            child: const Text('Open'),
          ),
          IconButton(
            tooltip: 'Dismiss',
            icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
            onPressed: () async {
              await ref.read(collabApiProvider).dismissInvite(invite.id);
              ref.invalidate(myCollabInvitesProvider);
            },
          ),
        ],
      ),
    );
  }
}
