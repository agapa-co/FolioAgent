import 'dart:async';

import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/services/sync/lan_qr_codec.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Renders a high-contrast ISO/IEC 18004 QR code inside an Ink quiet-zone frame.
///
/// Always uses black modules on a white quiet zone (even in Dark Mode) so mobile
/// cameras and QR scanners read the code reliably.
class LanQrCodeView extends StatelessWidget {
  const LanQrCodeView({super.key, required this.data, this.size = 184});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final matrix = LanQrCodec.encode(data);

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsetsDirectional.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF), // ink:allow QR quiet zone requires pure white background for camera scanners
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: colors.border),
      ),
      child: Semantics(
        label: 'Encrypted LAN pairing QR code',
        image: true,
        child: CustomPaint(painter: _QrMatrixPainter(matrix)),
      ),
    );
  }
}

class _QrMatrixPainter extends CustomPainter {
  const _QrMatrixPainter(this.matrix);

  final LanQrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final moduleSize = side / matrix.size;
    final offsetX = (size.width - side) / 2;
    final offsetY = (size.height - side) / 2;
    final paint = Paint()
      ..color =
          const Color(0xFF000000) // ink:allow QR modules require pure black contrast for camera scanners
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (var y = 0; y < matrix.size; y++) {
      for (var x = 0; x < matrix.size; x++) {
        if (!matrix.isDark(x, y)) continue;
        canvas.drawRect(Rect.fromLTWH(offsetX + x * moduleSize, offsetY + y * moduleSize, moduleSize + 0.25, moduleSize + 0.25), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrMatrixPainter oldDelegate) => oldDelegate.matrix.modules != matrix.modules;
}

/// Shows an enlarged QR code dialog so another device can easily scan or save it.
Future<void> showLanQrFullScreenDialog(
  BuildContext context, {
  required String pairingUri,
  required String endpointLabel,
  required bool includesSecret,
  required VoidCallback onCopyUri,
  required Future<void> Function() onSavePng,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = ShadTheme.of(dialogContext).colorScheme;
      final textTheme = Theme.of(dialogContext).textTheme;
      return AppDialog(
        key: const Key('lan_qr_fullscreen_dialog'),
        title: 'Scan to pair over encrypted LAN',
        maxWidth: 420,
        actions: [
          ShadButton.secondary(
            key: const Key('lan_qr_save_png_button'),
            size: ShadButtonSize.sm,
            leading: const Icon(Icons.download_rounded, size: AppIconSize.control),
            onPressed: () => unawaited(onSavePng()),
            child: const Text('Save PNG'),
          ),
          ShadButton.secondary(
            size: ShadButtonSize.sm,
            leading: const Icon(Icons.copy_rounded, size: AppIconSize.control),
            onPressed: onCopyUri,
            child: const Text('Copy URI'),
          ),
          ShadButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Done')),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            LanQrCodeView(key: const Key('lan_qr_fullscreen_view'), data: pairingUri, size: 280),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                StatusPill(label: endpointLabel, icon: Icons.wifi_tethering_rounded, tone: StatusPillTone.success),
                StatusPill(
                  label: includesSecret ? 'Includes group secret' : 'No secret embedded',
                  icon: Icons.lock_rounded,
                  tone: includesSecret ? StatusPillTone.primary : StatusPillTone.neutral,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Save or photograph this QR code, then open "Scan QR image" on your other FolioAgent device on the same LAN.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
          ],
        ),
      );
    },
  );
}
