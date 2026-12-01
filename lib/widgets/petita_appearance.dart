import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PetitaPalette {
  rosa('Rosa original', Color(0xFF9B4DE0), Color(0xFFC23880), Color(0xFFF2E8FF),
    [Color(0xFF6332AB), Color(0xFF9B4DE0), Color(0xFFF268AA)]),
  lavanda('Lavanda', Color(0xFF7652B5), Color(0xFF684298), Color(0xFFF2ECFA),
    [Color(0xFF49317F), Color(0xFF7652B5), Color(0xFF9B7ACD)]),
  oceano('Oceano', Color(0xFF246F89), Color(0xFF205D76), Color(0xFFE6F3F7),
    [Color(0xFF194F68), Color(0xFF246F89), Color(0xFF3E92AC)]);

  const PetitaPalette(this.label, this.accent, this.confirm, this.soft, this.heroColors);
  final String label;
  final Color accent, confirm, soft;
  final List<Color> heroColors;
  static PetitaPalette fromSaved(String? value) =>
      values.firstWhere((p) => p.name == value, orElse: () => rosa);
}

enum PetitaPose { base, flutuando, acenando, piscando, feliz, falando, escutando, pensando, confirmando }

String petitaAsset(PetitaPalette palette, PetitaPose pose, {bool opening = false}) =>
    'assets/mascot/${opening ? 'abertura' : 'chat'}/${opening ? 'base' : pose.name}_${palette.name}.webp';

/// A visual preference, unrelated to gender, account or clinical data.
class PetitaAppearanceController extends ValueNotifier<PetitaPalette> {
  PetitaAppearanceController() : super(PetitaPalette.rosa);
  static const storageKey = 'petita.appearance.palette.v1';
  bool _closed = false;
  int _generation = 0;
  Future<void> restore() async {
    final generation = _generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_closed && generation == _generation) {
        value = PetitaPalette.fromSaved(prefs.getString(storageKey));
      }
    } catch (_) { /* Keep the safe default if local preferences are unavailable. */ }
  }
  Future<bool> select(PetitaPalette palette) async {
    final generation = ++_generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(storageKey, palette.name);
      if (!saved || _closed || generation != _generation) return false;
      value = palette;
      return true;
    } catch (_) { return false; }
  }
  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

class PetitaAppearanceScope extends InheritedNotifier<PetitaAppearanceController> {
  const PetitaAppearanceScope({super.key, required PetitaAppearanceController controller, required super.child})
      : super(notifier: controller);
  static PetitaAppearanceController? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PetitaAppearanceScope>()?.notifier;
  static PetitaPalette paletteOf(BuildContext context) => of(context)?.value ?? PetitaPalette.rosa;
}

class PetitaAppearanceRoot extends StatefulWidget {
  const PetitaAppearanceRoot({super.key, required this.child});
  final Widget child;
  @override
  State<PetitaAppearanceRoot> createState() => _PetitaAppearanceRootState();
}

class _PetitaAppearanceRootState extends State<PetitaAppearanceRoot> {
  final _controller = PetitaAppearanceController();
  @override
  void initState() {
    super.initState();
    _controller.restore();
  }
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) =>
      PetitaAppearanceScope(controller: _controller, child: widget.child);
}

class PetitaPalettePicker extends StatefulWidget {
  const PetitaPalettePicker({super.key});
  @override
  State<PetitaPalettePicker> createState() => _PetitaPalettePickerState();
}

class _PetitaPalettePickerState extends State<PetitaPalettePicker> {
  bool _saving = false;
  @override
  Widget build(BuildContext context) {
    final controller = PetitaAppearanceScope.of(context);
    if (controller == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Personalize a aparência da Petita', style: TextStyle(fontWeight: FontWeight.w700)),
      const Text('Opcional. Você pode mudar a cor quando quiser.'),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final palette in PetitaPalette.values)
          ChoiceChip(
            key: ValueKey('petita_palette_${palette.name}'),
            avatar: CircleAvatar(backgroundColor: palette.accent, radius: 10),
            label: Text(palette.label),
            selected: controller.value == palette,
            selectedColor: palette.soft,
            onSelected: _saving ? null : (_) async {
              setState(() => _saving = true);
              final saved = await controller.select(palette);
              if (!mounted) return;
              setState(() => _saving = false);
              if (!saved) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Não foi possível salvar a aparência. Tente novamente.')));
              }
            },
          ),
      ]),
    ]);
  }
}
