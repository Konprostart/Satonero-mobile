import 'package:flutter/material.dart';
import 'package:satonero_mobile/core/app_theme.dart';

class ListingGallery extends StatefulWidget {
  final List<String> photoUrls; // up to kMarketplaceMaxPhotos (10)

  const ListingGallery({super.key, required this.photoUrls});

  @override
  State<ListingGallery> createState() => _ListingGalleryState();
}

class _ListingGalleryState extends State<ListingGallery> {
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openFullScreen(int initialIndex) async {
    final lastIndex = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _FullScreenGallery(
          photoUrls: widget.photoUrls,
          initialIndex: initialIndex,
        ),
      ),
    );
    if (lastIndex != null && mounted && lastIndex != _index) {
      setState(() => _index = lastIndex);
      if (_controller.hasClients) {
        _controller.jumpToPage(lastIndex);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final photos = widget.photoUrls;

    if (photos.isEmpty) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          decoration: BoxDecoration(
            color: colors.cardBackground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.divider),
          ),
          child: Icon(Icons.image_outlined, color: colors.textInactive),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: PageView.builder(
            controller: _controller,
            itemCount: photos.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) {
              final url = photos[i];
              return GestureDetector(
                onTap: () => _openFullScreen(i),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      color: colors.cardBackground,
                      child: Icon(Icons.broken_image_outlined,
                          color: colors.textInactive),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (photos.length > 1) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(photos.length, (i) {
              final active = i == _index;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: active ? 10 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: active ? colors.accent : colors.divider,
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          )
        ]
      ],
    );
  }
}

/// Full-screen photo viewer: pinch-to-zoom, pan, swipe between photos, counter
/// and a close button. While a photo is zoomed, horizontal drags pan the image
/// instead of switching page (the PageView only receives drags at scale 1).
class _FullScreenGallery extends StatefulWidget {
  final List<String> photoUrls;
  final int initialIndex;

  const _FullScreenGallery({
    required this.photoUrls,
    required this.initialIndex,
  });

  @override
  State<_FullScreenGallery> createState() => _FullScreenGalleryState();
}

class _FullScreenGalleryState extends State<_FullScreenGallery> {
  late final PageController _pageController;
  final TransformationController _transformation = TransformationController();
  late int _index;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    _transformation.addListener(_onTransform);
  }

  void _onTransform() {
    final scale = _transformation.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.01;
    if (zoomed != _zoomed) {
      setState(() => _zoomed = zoomed);
    }
  }

  @override
  void dispose() {
    _transformation.removeListener(_onTransform);
    _transformation.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _resetZoom() {
    _transformation.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final photos = widget.photoUrls;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: Text(
                '${_index + 1}/${photos.length}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(_index),
          ),
        ],
      ),
      body: PageView.builder(
        controller: _pageController,
        physics: _zoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: photos.length,
        onPageChanged: (i) {
          _resetZoom();
          setState(() => _index = i);
        },
        itemBuilder: (context, i) {
          return InteractiveViewer(
            transformationController: _transformation,
            minScale: 1.0,
            maxScale: 5.0,
            panEnabled: true,
            scaleEnabled: true,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            child: Center(
              child: Image.network(
                photos[i],
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Icon(
                  Icons.broken_image_outlined,
                  color: colors.textInactive,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
