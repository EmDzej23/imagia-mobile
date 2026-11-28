import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/collab_api.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// A big QR code of the space's link — to hold up at a party, or for people to scan
/// off your screen. Guests land on the web page (no account, no app).
class CollabQrScreen extends StatelessWidget {
  const CollabQrScreen({super.key, required this.shareId, required this.name});
  final String shareId, name;

  @override
  Widget build(BuildContext context) {
    final url = collabShareUrl(shareId);
    final side = (MediaQuery.sizeOf(context).shortestSide - 2 * AppSpacing.x8)
        .clamp(180.0, 420.0);
    return Scaffold(
      appBar: AppBar(title: const Text('Scan to add photos')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.screen),
            child: Column(
              children: [
                Text(
                  name,
                  style: AppTypography.display,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.x2),
                Text(
                  'Point your camera here to add your photos',
                  style: AppTypography.body.copyWith(
                    color: AppColors.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.x6),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.x4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: QrImageView(
                    data: url,
                    size: side,
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                  ),
                ),
                const SizedBox(height: AppSpacing.x4),
                SelectableText(
                  url.replaceFirst(RegExp(r'^https?://'), ''),
                  style: AppTypography.caption,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.x4),
                TextButton.icon(
                  onPressed: () => SharePlus.instance.share(
                    ShareParams(text: collabInviteMessage(name, shareId)),
                  ),
                  icon: const Icon(Icons.ios_share, size: 18),
                  label: const Text('Send the link instead'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
