import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';

/// Pick a khata page photo (v2.7.161): the camera/gallery source
/// sheet, then the image itself. Shared by the customer detail sheet
/// and the khata list screen — one picker, never two that can drift
/// apart. Returns the photo bytes, or null when the shopkeeper backs
/// out or the pick fails (a failure shows a plain SnackBar and
/// returns null — the caller never retries a pick on its own).
Future<List<int>?> pickKhataPhotoImage(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    backgroundColor: Colors.transparent,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => ThemedSheetSurface(
      child: SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: GraphiteTheme.slateDim.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Photograph khata page',
            style: TextStyle(
              color: GraphiteTheme.ink,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(
              CupertinoIcons.camera_fill,
              color: AppTheme.successGreen,
            ),
            title: const Text(
              'Take Photo with Camera',
              style: TextStyle(color: GraphiteTheme.ink),
            ),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(
              CupertinoIcons.photo_fill,
              color: GraphiteTheme.platinumLight,
            ),
            title: const Text(
              'Choose from Photo Gallery',
              style: TextStyle(color: GraphiteTheme.ink),
            ),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ],
      ),
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  try {
    final file = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 75,
    );
    if (file == null || !context.mounted) return null;
    return await file.readAsBytes();
  } catch (e) {
    if (!context.mounted) return null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Could not pick the photo — $e'),
        backgroundColor: GraphiteTheme.errorRed,
      ),
    );
    return null;
  }
}
