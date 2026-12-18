import 'package:flutter/material.dart';

import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// Dedicated Background designs page (owner, 2026-12-18: "Also make
/// an dedicated menu and page for this in settings"). One home for
/// the ASCII background picker: a grid of every design with live
/// preview thumbnails (the real painter at small size), selected
/// ringed + ticked, tap applies immediately — and because the app
/// shell paints the chosen design behind every route, this page's
/// own background previews the choice live as he taps.
class BackgroundDesignsScreen extends StatelessWidget {
  const BackgroundDesignsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Background designs'),
      ),
      body: ValueListenableBuilder<AsciiBackgroundDesign>(
        valueListenable: AsciiBackgroundSettings.design,
        builder: (context, selected, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: GraphiteTheme.cardGradient,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.wallpaper_outlined,
                    color: AppTheme.textSecondary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Now showing: ${selected.label}. '
                      'Tap a design to apply it at once — '
                      'this page previews it live.',
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const _SectionHeading('Picture art'),
            const SizedBox(height: 12),
            _DesignGrid(
              designs: AsciiBackgroundDesign.values
                  .where((d) => d.isPictureArt)
                  .toList(),
              selected: selected,
            ),
            const SizedBox(height: 24),
            const _SectionHeading('Patterns'),
            const SizedBox(height: 12),
            _DesignGrid(
              designs: AsciiBackgroundDesign.values
                  .where((d) => !d.isPictureArt)
                  .toList(),
              selected: selected,
            ),
          ],
        ),
      ),
    );
  }
}

/// One tappable design preview: a live miniature of the real
/// background painter (same code, small size) over the Noir base,
/// labelled, ringed + ticked when selected.
class AsciiDesignPreview extends StatelessWidget {
  const AsciiDesignPreview({
    super.key,
    required this.design,
    required this.selected,
    required this.onTap,
  });

  final AsciiBackgroundDesign design;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.backgroundLight,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected
                      ? AppTheme.successGreen
                      : AppTheme.borderColor,
                  width: selected ? 2.5 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: AsciiBackground(
                        design: design,
                        fontSize: 4.5,
                        lineHeight: 5.5,
                      ),
                    ),
                    if (selected)
                      const Positioned(
                        top: 6,
                        right: 6,
                        child: Icon(
                          Icons.check_circle,
                          size: 20,
                          color: AppTheme.successGreen,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            design.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              color: selected
                  ? AppTheme.textPrimary
                  : AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title.toUpperCase(),
      style: const TextStyle(
        color: AppTheme.textSecondary,
        fontSize: 13,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.6,
      ),
    );
  }
}

class _DesignGrid extends StatelessWidget {
  const _DesignGrid({required this.designs, required this.selected});

  final List<AsciiBackgroundDesign> designs;
  final AsciiBackgroundDesign selected;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 0.58,
      ),
      itemCount: designs.length,
      itemBuilder: (context, index) {
        final design = designs[index];
        return AsciiDesignPreview(
          design: design,
          selected: design == selected,
          onTap: () => AsciiBackgroundSettings.setDesign(design),
        );
      },
    );
  }
}
