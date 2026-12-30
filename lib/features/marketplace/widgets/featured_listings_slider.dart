import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import '../marketplace_localization.dart';
import '../models/listing.dart';

/// Horizontal strip of paid/featured listings shown above the free listings.
///
/// Compact carousel behaviour:
///  * autoplay: advances to the next promotion every [autoplayInterval]
///    (5 s) with an [transitionDuration] of 800 ms;
///  * infinite loop: a [PageView.builder] with an unbounded itemCount, the
///    real index is `page % listings.length` — no jump, no duplicate, no
///    "stuck at the end";
///  * manual swipe with a finger; the autoplay timer is paused while the user
///    is dragging and restarted when the scroll settles;
///  * a single promotion is shown statically (no timer, no loop needed);
///  * when there are no promotions the widget renders nothing;
///  * the timer and the [PageController] are disposed when the widget leaves
///    the tree.
class FeaturedListingsSlider extends StatefulWidget {
  final List<Listing> listings;

  /// Autoplay period (time a card stays on screen before advancing).
  final Duration autoplayInterval;

  /// Slide transition duration.
  final Duration transitionDuration;

  const FeaturedListingsSlider({
    super.key,
    required this.listings,
    this.autoplayInterval = const Duration(seconds: 5),
    this.transitionDuration = const Duration(milliseconds: 800),
  });

  @override
  State<FeaturedListingsSlider> createState() => _FeaturedListingsSliderState();
}

class _FeaturedListingsSliderState extends State<FeaturedListingsSlider> {
  static const double _viewportFraction = 0.82;

  /// A large fixed starting page so the carousel has room to loop in BOTH
  /// directions from the first card (`page % listings.length` picks the
  /// listing, so any page index is valid for any listing count).
  static const int _loopStart = 42000;

  late final PageController _controller;
  Timer? _timer;
  int _page = _loopStart;

  @override
  void initState() {
    super.initState();
    _controller = PageController(
      initialPage: _loopStart,
      viewportFraction: _viewportFraction,
    );
    _startAutoplay();
  }

  @override
  void didUpdateWidget(covariant FeaturedListingsSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    final n = widget.listings.length;
    if (n != oldWidget.listings.length) {
      // Promotions changed: re-seat the current page in the new range and
      // restart the timer (a single promotion has no autoplay).
      if (n <= 1) {
        _page = 0;
      } else if (oldWidget.listings.length <= 1) {
        // A PageView is (re)created with the controller's initial page.
        _page = _loopStart;
      }
      // Otherwise an attached PageView keeps its page: `page % n` maps it
      // onto the new list, so the visible card does not jump unexpectedly.
      _restartAutoplay();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _controller.dispose();
    super.dispose();
  }

  void _startAutoplay() {
    _timer?.cancel();
    if (widget.listings.length <= 1) {
      _timer = null;
      return;
    }
    _timer = Timer.periodic(widget.autoplayInterval, (_) => _next());
  }

  void _restartAutoplay() {
    _startAutoplay();
  }

  void _pauseAutoplay() {
    _timer?.cancel();
    _timer = null;
  }

  void _next() {
    if (!mounted || !_controller.hasClients) return;
    final n = widget.listings.length;
    if (n <= 1) return;
    final nextPage = _page + 1;
    _controller.animateToPage(
      nextPage,
      duration: widget.transitionDuration,
      curve: Curves.easeInOut,
    );
  }

  /// Handles user-driven scroll activity: pauses autoplay while dragging and
  /// resumes when the scroll comes to rest.
  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _pauseAutoplay();
    } else if (notification is ScrollEndNotification) {
      if (_timer == null) _restartAutoplay();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final listings = widget.listings;
    if (listings.isEmpty) return const SizedBox.shrink();
    final colors = AppTheme.colors(context);

    if (listings.length == 1) {
      return _SliderFrame(
        colors: colors,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _FeaturedListingCard(
            listing: listings.first,
            onTap: () => context.push(
              '/listing/${listings.first.id}',
              extra: listings.first,
            ),
          ),
        ),
      );
    }

    return _SliderFrame(
      colors: colors,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: PageView.builder(
          controller: _controller,
          padEnds: false,
          // Unbounded: infinite loop in both directions.
          itemCount: null,
          onPageChanged: (page) => _page = page,
          itemBuilder: (context, page) {
            final listing = listings[page % listings.length];
            return Padding(
              padding: const EdgeInsets.only(left: 16, right: 6),
              child: _FeaturedListingCard(
                listing: listing,
                onTap: () => context.push(
                  '/listing/${listing.id}',
                  extra: listing,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Shared frame: title row + fixed-height carousel slot (compact 198 px).
class _SliderFrame extends StatelessWidget {
  final AppColors colors;
  final Widget child;

  const _SliderFrame({required this.colors, required this.child});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              Icon(Icons.star_rounded, color: colors.accent, size: 18),
              const SizedBox(width: 6),
              Text(
                S.of(context)!.marketFeaturedListings,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 198, child: child),
      ],
    );
  }
}

class _FeaturedListingCard extends StatelessWidget {
  final Listing listing;
  final VoidCallback onTap;

  const _FeaturedListingCard({required this.listing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final price = '${listing.priceSats} sats';

    return Material(
      color: colors.cardBackground,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 118,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(13),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      listing.photos.isNotEmpty
                          ? Image.network(
                              listing.photos.first,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: colors.cardBackground,
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: colors.textInactive,
                                ),
                              ),
                            )
                          : Container(
                              color: colors.cardBackground,
                              child: Icon(
                                Icons.image_outlined,
                                color: colors.textInactive,
                              ),
                            ),
                      Positioned(
                        left: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.star_rounded,
                                  size: 12, color: colors.onAccent),
                              const SizedBox(width: 3),
                              Text(
                                S.of(context)!.marketFeaturedBadge,
                                style: TextStyle(
                                  color: colors.onAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                      Text(
                        listing.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        listing.subcategory == null
                            ? marketplaceCategoryLabel(context, listing.category)
                            : marketplaceSubcategoryLabel(
                                context, listing.subcategory!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textSubtle,
                          fontSize: 11,
                        ),
                      ),
                      Text(
                        price,
                        style: TextStyle(
                          color: colors.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
