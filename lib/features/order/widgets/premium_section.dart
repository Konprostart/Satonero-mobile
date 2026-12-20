import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/order/widgets/form_section.dart';
import 'package:satonero_mobile/generated/l10n.dart';

class PremiumSection extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;

  const PremiumSection({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  State<PremiumSection> createState() => _PremiumSectionState();
}

class _PremiumSectionState extends State<PremiumSection> {
  late TextEditingController _controller;
  late FocusNode _focusNode;
  Timer? _debounceTimer;
  bool _isEditing = false;

  /// True while the user holds the slider thumb. The percentage bubble stays
  /// visible after release too, so this only drives its emphasis.
  bool _isDragging = false;

  static const double _defaultMin = -100;
  static const double _defaultMax = 100;
  static const double _absoluteMin = -100;
  static const double _absoluteMax = 100;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value.round().toString());
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(PremiumSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_isEditing) {
      _controller.text = widget.value.round().toString();
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      setState(() => _isEditing = true);
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    } else {
      _debounceTimer?.cancel();
      _commitTextValue();
      setState(() => _isEditing = false);
    }
  }

  void _onTextChanged(String text) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 2), () {
      _commitTextValue();
    });
  }

  void _commitTextValue() {
    final text = _controller.text.trim();
    if (text.isEmpty || text == '-') {
      _controller.text = widget.value.round().toString();
      return;
    }
    final parsed = int.tryParse(text);
    if (parsed == null) {
      _controller.text = widget.value.round().toString();
      return;
    }
    final clamped = parsed.clamp(_absoluteMin.toInt(), _absoluteMax.toInt());
    widget.onChanged(clamped.toDouble());
    _controller.text = clamped.toString();
  }

  double get _sliderMin => _defaultMin < widget.value ? _defaultMin : widget.value;
  double get _sliderMax => _defaultMax > widget.value ? _defaultMax : widget.value;

  /// The value as it is shown everywhere: an explicit `+` for positive, the
  /// typographic minus (`−`, U+2212) for negative, and `0%` for zero.
  static String formatPremium(double value) {
    final rounded = value.round();
    if (rounded == 0) return '0%';
    if (rounded > 0) return '+$rounded%';
    return '\u2212${rounded.abs()}%';
  }

  int get _sliderDivisions {
    final range = _sliderMax - _sliderMin;
    return range.round().clamp(1, 200);
  }

  @override
  Widget build(BuildContext context) {
    final premiumInput = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: () {
            _focusNode.requestFocus();
          },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              SizedBox(
                width: 52,
                height: 32,
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4, vertical: 6),
                    filled: true,
                    fillColor: _isEditing
                        ? AppTheme.colors(context).purple.withValues(alpha: 0.8)
                        : AppTheme.colors(context).purple,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: _isEditing
                          ? BorderSide(
                              color: AppTheme.colors(context).textPrimary, width: 1.5)
                          : BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(
                          color: AppTheme.colors(context).textPrimary, width: 1.5),
                    ),
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(signed: true),
                  inputFormatters: [
                    TextInputFormatter.withFunction((oldValue, newValue) {
                      if (newValue.text.isEmpty) return newValue;
                      return RegExp(r'^-?\d{0,3}$').hasMatch(newValue.text)
                          ? newValue
                          : oldValue;
                    }),
                  ],
                  onChanged: _onTextChanged,
                  onSubmitted: (_) {
                    _debounceTimer?.cancel();
                    _commitTextValue();
                    _focusNode.unfocus();
                  },
                ),
              ),
              if (!_isEditing)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: AppTheme.colors(context).textPrimary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.edit,
                      size: 9,
                      color: AppTheme.colors(context).purple,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          S.of(context)!.premiumEditHint,
          style: TextStyle(
            color: AppTheme.colors(context).textSubtle,
            fontSize: 10,
          ),
        ),
      ],
    );

    final minLabel = formatPremium(_sliderMin);
    final maxLabel = formatPremium(_sliderMax);

    return FormSection(
      title: S.of(context)!.premiumTitle,
      icon: premiumInput,
      iconBackgroundColor: Colors.transparent,
      infoTooltip: S.of(context)!.premiumTooltip,
      infoTitle: S.of(context)!.premiumTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSlider(context),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  minLabel,
                  style: TextStyle(
                      color: AppTheme.colors(context).danger, fontSize: 12),
                ),
                Text(
                  maxLabel,
                  style: TextStyle(
                      color: AppTheme.colors(context).accentText, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The premium slider with its live percentage bubble.
  ///
  /// The bubble sits above the thumb and follows it while dragging, so the
  /// finger never covers the value, and it stays visible once the slider is
  /// released. Colours come from the active palette, so Dark, Light and
  /// Bitcoin each read correctly.
  Widget _buildSlider(BuildContext context) {
    final colors = AppTheme.colors(context);
    final value = widget.value.clamp(_sliderMin, _sliderMax);
    final range = _sliderMax - _sliderMin;
    final fraction = range == 0 ? 0.5 : (value - _sliderMin) / range;
    final label = formatPremium(value);

    return LayoutBuilder(
      builder: (context, constraints) {
        // The thumb travels inside the track, which is inset by the slider's
        // own horizontal padding plus half the thumb width.
        const trackInset = 24.0;
        final trackWidth = (constraints.maxWidth - trackInset * 2)
            .clamp(0.0, double.infinity);
        final centerX = trackInset + trackWidth * fraction;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 34,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: (centerX - 44).clamp(0.0, constraints.maxWidth - 88),
                    top: 0,
                    child: Container(
                      width: 88,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: colors.accent,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: _isDragging
                              ? colors.onAccent.withValues(alpha: 0.35)
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        label,
                        key: const Key('premiumValueLabel'),
                        maxLines: 1,
                        style: TextStyle(
                          color: colors.onAccent,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: colors.purple,
                inactiveTrackColor: colors.divider,
                thumbColor: colors.textPrimary,
                overlayColor: colors.purple.withValues(alpha: 0.2),
                trackHeight: 4,
              ),
              child: Slider(
                key: const Key('premiumSlider'),
                value: value,
                min: _sliderMin,
                max: _sliderMax,
                divisions: _sliderDivisions,
                onChangeStart: (_) => setState(() => _isDragging = true),
                onChangeEnd: (_) => setState(() => _isDragging = false),
                onChanged: (value) {
                  widget.onChanged(value.roundToDouble());
                  _controller.text = value.round().toString();
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
