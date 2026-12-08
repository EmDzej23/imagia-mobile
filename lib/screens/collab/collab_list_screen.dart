import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/collab_api.dart';
import '../../state/collab_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_card.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/segmented_selector.dart' show SectionLabel;
import 'collab_invite_widgets.dart';

/// "Group mosaics": the user's spaces and the way to start one. A space is a link the
/// user sends to friends; they add photos on the web page (no account, no app), and
/// the user builds the mosaic from everyone's photos.
class CollabListScreen extends ConsumerWidget {
  const CollabListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spaces = ref.watch(collabSpacesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Group mosaics')),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: () async {
          ref.invalidate(collabSpacesProvider);
          ref.invalidate(myCollabInvitesProvider);
        },
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.screen,
            AppSpacing.x4,
            AppSpacing.screen,
            AppSpacing.x8 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const MyInvitesSection(
              padding: EdgeInsets.only(bottom: AppSpacing.x4),
            ),
            const _Intro(),
            const SizedBox(height: AppSpacing.x4),
            PrimaryButton(
              label: 'Start a group mosaic',
              icon: Icons.group_add_outlined,
              onPressed: () => startGroupMosaic(context, ref),
            ),
            const SizedBox(height: AppSpacing.x6),
            ...spaces.when(
              loading: () => [
                Padding(
                  padding: EdgeInsets.all(AppSpacing.x8),
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.accent),
                  ),
                ),
              ],
              error: (_, _) => [
                Text(
                  'Could not load your group mosaics. Pull down to try again.',
                  style: AppTypography.caption,
                ),
              ],
              data: (list) => list.isEmpty
                  ? [
                      Text(
                        'Your group mosaics will be listed here.',
                        style: AppTypography.caption,
                        textAlign: TextAlign.center,
                      ),
                    ]
                  : [
                      const SectionLabel('Your group mosaics'),
                      const SizedBox(height: 10),
                      for (final s in list) ...[
                        _SpaceTile(space: s),
                        const SizedBox(height: AppSpacing.x2),
                      ],
                    ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    Widget step(String n, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              shape: BoxShape.circle,
            ),
            child: Text(
              n,
              style: AppTypography.caption.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.x3),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(text, style: AppTypography.body.copyWith(fontSize: 15, height: 1.4)),
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Make a mosaic together', style: AppTypography.largeTitle),
        const SizedBox(height: AppSpacing.x2),
        Text(
          'For a birthday, a wedding, a team or a class.',
          style: AppTypography.body.copyWith(color: AppColors.textSecondary, fontSize: 15),
        ),
        const SizedBox(height: AppSpacing.x4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x4, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              step('1', 'Send one link to the group (WhatsApp, Messages, a QR code).'),
              Divider(color: AppColors.border, height: 1),
              step('2', 'Everyone adds photos from their phone — no account, no app.'),
              Divider(color: AppColors.border, height: 1),
              step('3', 'You build the mosaic from all of them.'),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpaceTile extends StatelessWidget {
  const _SpaceTile({required this.space});
  final CollabSpaceSummary space;

  @override
  Widget build(BuildContext context) {
    final sub = [
      '${space.tileCount} photo${space.tileCount == 1 ? '' : 's'}',
      if (space.contributors > 0)
        '${space.contributors} ${space.contributors == 1 ? 'person' : 'people'}',
    ].join(' · ');
    return AppCard(
      onTap: () => context.push('/collab/${space.shareId}'),
      padding: const EdgeInsets.all(AppSpacing.x3),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              space.isLive ? Icons.bolt_rounded : Icons.groups_rounded,
              color: space.isLive ? AppColors.accent : AppColors.textPrimary,
              size: 22,
            ),
          ),
          const SizedBox(width: AppSpacing.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        space.name,
                        style: AppTypography.label.copyWith(fontWeight: FontWeight.w600, fontSize: 15),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (space.isLive) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'LIVE',
                          style: AppTypography.overline.copyWith(color: AppColors.accent, fontSize: 10),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(sub, style: AppTypography.caption),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

/// The create sheet: a name and the kind. Opens the new space.
Future<void> startGroupMosaic(BuildContext context, WidgetRef ref) async {
  final shareId = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _CreateSheet(),
  );
  if (shareId == null || !context.mounted) return;
  ref.invalidate(collabSpacesProvider);
  context.push('/collab/$shareId');
}

class _CreateSheet extends ConsumerStatefulWidget {
  const _CreateSheet();

  @override
  ConsumerState<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends ConsumerState<_CreateSheet> {
  final _name = TextEditingController();
  String _kind = 'collection';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(
        () =>
            _error = 'Give it a name — people see it when they open the link.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await ref
        .read(collabApiProvider)
        .create(name: name, kind: _kind);
    if (!mounted) return;
    if (!res.isOk || res.data == null) {
      setState(() {
        _busy = false;
        _error = res.error ?? 'Could not create it. Try again.';
      });
      return;
    }
    Navigator.of(context).pop(res.data!.shareId);
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    Widget kind(String id, IconData icon, String title, String text) {
      final on = _kind == id;
      return AppCard(
        highlighted: on,
        onTap: () => setState(() => _kind = id),
        padding: const EdgeInsets.all(AppSpacing.x3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: on ? AppColors.accent : AppColors.textSecondary),
            const SizedBox(width: AppSpacing.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTypography.label),
                  const SizedBox(height: 2),
                  Text(text, style: AppTypography.caption),
                ],
              ),
            ),
            Icon(
              on ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 20,
              color: on ? AppColors.accent : AppColors.textMuted,
            ),
          ],
        ),
      );
    }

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
            Text('Start a group mosaic', style: AppTypography.title.copyWith(fontSize: 22)),
            const SizedBox(height: AppSpacing.x4),
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _create(),
              style: AppTypography.body,
              decoration: InputDecoration(
                labelText: "What's it for?",
                hintText: "e.g. Anna's 40th",
                counterText: '',
                filled: true,
                fillColor: AppColors.background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.field),
                  borderSide: BorderSide(color: AppColors.border),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.x4),
            kind(
              'collection',
              Icons.groups_outlined,
              'Collect photos',
              'Everyone adds photos; you build the mosaic when you have enough. Free.',
            ),
            const SizedBox(height: AppSpacing.x2),
            kind(
              'live',
              Icons.bolt_outlined,
              'Live mosaic (events)',
              'The mosaic fills in live on a screen as guests add photos. 1 token when you start it.',
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.x3),
              Text(
                _error!,
                style: AppTypography.caption.copyWith(color: AppColors.error),
              ),
            ],
            const SizedBox(height: AppSpacing.x4),
            PrimaryButton(
              label: 'Create',
              loading: _busy,
              onPressed: _busy ? null : _create,
            ),
          ],
        ),
      ),
    );
  }
}
