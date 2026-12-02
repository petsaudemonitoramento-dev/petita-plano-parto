import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'petita_appearance.dart';

/// High-resolution opening artwork. Only a small vertical translation moves.
class PetitaAnimatedMascot extends StatefulWidget {
  const PetitaAnimatedMascot({super.key, this.size = 180});
  final double size;
  @override
  State<PetitaAnimatedMascot> createState() => _PetitaAnimatedMascotState();
}
class _PetitaAnimatedMascotState extends State<PetitaAnimatedMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 5600));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations || !TickerMode.valuesOf(context).enabled) {
      _motion.stop();
      _motion.value = 0;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }
  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final palette = PetitaAppearanceScope.paletteOf(context);
    return SizedBox(
      width: widget.size + 32,
      height: widget.size + 34,
      child: Stack(alignment: Alignment.center, children: [
        Container(width: widget.size + 14, height: widget.size + 14,
          decoration: BoxDecoration(shape: BoxShape.circle,
            gradient: RadialGradient(colors: [palette.soft, palette.soft.withAlpha(75)]))),
        AnimatedBuilder(animation: _motion,
          child: Image.asset(petitaAsset(palette, PetitaPose.base, opening: true),
            key: const Key('petita_opening_art'), width: widget.size, height: widget.size,
            fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.high,
            semanticLabel: 'Petita, personagem do aplicativo',
            errorBuilder: (_, __, ___) => Image.asset('assets/images/petita.png',
              width: widget.size, height: widget.size, fit: BoxFit.contain)),
          builder: (_, child) => Transform.translate(
            offset: Offset(0, -widget.size * 0.009 * (1 - math.cos(_motion.value * 2 * math.pi)) / 2),
            child: child)),
      ]),
    );
  }
}

/// Contextual 512 px poses. Blinking uses a short, local closed-eye frame;
/// gesture/voice expressions are discrete poses, not articulated limb motion.
class PetitaPortraitImage extends StatefulWidget {
  const PetitaPortraitImage({super.key, required this.size, this.pose = PetitaPose.base, this.active = false});
  final double size;
  final PetitaPose pose;
  final bool active;
  @override
  State<PetitaPortraitImage> createState() => _PetitaPortraitImageState();
}
class _PetitaPortraitImageState extends State<PetitaPortraitImage> {
  Timer? _cycle, _reopen;
  bool _closedEyes = false;
  bool _allowMotion = false;
  PetitaPalette? _palette;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _allowMotion = !MediaQuery.of(context).disableAnimations && TickerMode.valuesOf(context).enabled;
    final palette = PetitaAppearanceScope.paletteOf(context);
    if (_palette != palette) {
      _palette = palette;
      if (widget.active) {
        // Decode only the two small frames needed for blinking.
        precacheImage(AssetImage(petitaAsset(palette, PetitaPose.piscando)), context,
          onError: (_, __) {});
      }
    }
    _schedule();
  }
  @override
  void didUpdateWidget(covariant PetitaPortraitImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pose != widget.pose || oldWidget.active != widget.active) _schedule();
  }
  void _schedule() {
    _cycle?.cancel();
    _reopen?.cancel();
    _closedEyes = false;
    if (!_allowMotion || !widget.active || widget.pose != PetitaPose.base) return;
    _cycle = Timer.periodic(const Duration(milliseconds: 5200), (_) {
      if (!mounted) return;
      setState(() => _closedEyes = true);
      _reopen = Timer(const Duration(milliseconds: 150), () {
        if (mounted) setState(() => _closedEyes = false);
      });
    });
  }
  @override
  void dispose() {
    _cycle?.cancel();
    _reopen?.cancel();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final palette = PetitaAppearanceScope.paletteOf(context);
    final pose = _closedEyes ? PetitaPose.piscando : widget.pose;
    return Image.asset(petitaAsset(palette, pose), width: widget.size, height: widget.size,
      fit: BoxFit.contain, gaplessPlayback: true, excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) => Image.asset('assets/images/petita.png',
        fit: BoxFit.contain, excludeFromSemantics: true));
  }
}
