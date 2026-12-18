import 'package:flutter/material.dart';

import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// Dedicated Background designs page (owner, 2026-12-18: "Also make
/// an dedicated menu and page for this in settings", then "Add at
/// least 100 designs" + "Also with multi colour schemes"). The
/// generated catalogue (pattern x scheme, picture art x scheme,
/// monogram x scheme) in three sections, with search and
/// colour-scheme filter chips. Lazy sliver grids: previews are the
/// real painter at small size, built on demand and cached, never
/// 100 painters at once. Tap applies immediately — the app shell
/// paints the chosen design behind every route, so this page's own
/// background previews the choice live.
class BackgroundDesignsScreen extends StatefulWidget {
  const BackgroundDesignsScreen({super.key});

  @override
  State<BackgroundDesignsScreen> createState() =>
      _BackgroundDesignsScreenState();
}

class _BackgroundDesignsScreenState extends State<BackgroundDesignsScreen> {
  String _query = '';
  AsciiScheme? _schemeFilter;

  bool _matches(AsciiDesignEntry entry) {
    if (_schemeFilter != null && entry.scheme != _schemeFilter) {
      return false;
    }
    if (_query.isEmpty) return true;
    return entry.label.toLowerCase().contains(_query.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    // Pattern-in-cards toggle rebuilds this page live (header
    // card + switch), previewing the choice as it flips.
    PatternInCardsScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Background designs'),
      ),
      body: ValueListenableBuilder<AsciiDesignEntry>(
        valueListenable: AsciiBackgroundSettings.design,
        builder: (context, selected, _) {
          final visible = asciiDesignCatalogue.where(_matches).toList();
          List<AsciiDesignEntry> inCategory(AsciiCategory c) =>
              visible.where((e) => e.category == c).toList();
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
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
                                '${asciiDesignCatalogue.length} designs — '
                                'tap one to apply it at once, this page '
                                'previews it live.',
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      // Pattern inside cards (owner, 2026-12-18,
                      // mockup B + "on off option in the settings").
                      Container(
                        decoration: BoxDecoration(
                          gradient: GraphiteTheme.cardGradient,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.borderColor),
                        ),
                        child: ValueListenableBuilder<bool>(
                          valueListenable:
                              AsciiBackgroundSettings.patternInCards,
                          builder: (context, inCards, _) =>
                              SwitchListTile(
                            secondary: const Icon(
                              Icons.dashboard_customize_outlined,
                              color: AppTheme.textSecondary,
                            ),
                            title: const Text(
                              'Pattern inside cards',
                              style:
                                  TextStyle(color: AppTheme.textPrimary),
                            ),
                            subtitle: Text(
                              inCards
                                  ? 'On — the artwork flows through '
                                      'the cards as one picture.'
                                  : 'Off — pattern behind the cards '
                                      'only.',
                              style: const TextStyle(
                                  color: AppTheme.textSecondary),
                            ),
                            value: inCards,
                            onChanged:
                                AsciiBackgroundSettings.setPatternInCards,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        onChanged: (v) => setState(() => _query = v.trim()),
                        style: const TextStyle(color: AppTheme.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search designs…',
                          hintStyle:
                              const TextStyle(color: AppTheme.textSecondary),
                          prefixIcon: const Icon(Icons.search,
                              color: AppTheme.textSecondary),
                          filled: true,
                          fillColor: GraphiteTheme.inputFill,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide:
                                BorderSide(color: AppTheme.borderColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide:
                                BorderSide(color: AppTheme.borderColor),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _FilterChip(
                              label: 'All colours',
                              selected: _schemeFilter == null,
                              onTap: () =>
                                  setState(() => _schemeFilter = null),
                            ),
                            for (final scheme in AsciiScheme.values)
                              _FilterChip(
                                label: scheme.label,
                                selected: _schemeFilter == scheme,
                                onTap: () =>
                                    setState(() => _schemeFilter = scheme),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              for (final (category, heading) in const [
                (AsciiCategory.pictureArt, 'Picture art'),
                (AsciiCategory.patterns, 'Patterns'),
                (AsciiCategory.monogram, 'Monogram'),
              ])
                if (inCategory(category).isNotEmpty) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
                    sliver: SliverToBoxAdapter(
                      child: _SectionHeading(
                          '$heading · ${inCategory(category).length}'),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.58,
                      ),
                      itemCount: inCategory(category).length,
                      itemBuilder: (context, index) {
                        final entry = inCategory(category)[index];
                        return AsciiDesignPreview(
                          design: entry,
                          selected: entry == selected,
                          onTap: () =>
                              AsciiBackgroundSettings.setDesign(entry),
                        );
                      },
                    ),
                  ),
                ],
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          );
        },
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.successGreen.withValues(alpha: 0.18)
                : GraphiteTheme.chipFill,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? AppTheme.successGreen
                  : AppTheme.borderColor,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              color:
                  selected ? AppTheme.textPrimary : AppTheme.textSecondary,
            ),
          ),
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

  final AsciiDesignEntry design;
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
