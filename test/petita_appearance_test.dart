import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:plano_parto_pet_saude/widgets/petita_appearance.dart';
import 'package:plano_parto_pet_saude/widgets/petita_animated_mascot.dart';

import 'package:plano_parto_pet_saude/screens/consent/consent_gate_screen.dart';

void main() {
  setUp(() { SharedPreferences.setMockInitialValues({}); rootBundle.clear(); });
  test('all 30 offline WebP files are packaged, transparent and within budget', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final manifest = jsonDecode(await rootBundle.loadString('assets/mascot/manifesto.json')) as Map;
    final expected = <String>{
      for (final p in PetitaPalette.values) petitaAsset(p, PetitaPose.base, opening: true),
      for (final p in PetitaPalette.values) for (final pose in PetitaPose.values) petitaAsset(p, pose),
    };
    final files = manifest['arquivos'] as List;
    expect(files.length, 30);
    var total = 0;
    for (final f in files) {
      final path = 'assets/mascot/${f['arquivo']}';
      expect(expected.remove(path), isTrue);
      final data = await rootBundle.load(path);
      expect(data.lengthInBytes, f['bytes']);
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      expect(String.fromCharCodes(bytes.take(4)), 'RIFF');
      expect(String.fromCharCodes(bytes.skip(8).take(4)), 'WEBP');
      expect(String.fromCharCodes(bytes.skip(12).take(4)), 'VP8X');
      expect(bytes[20] & 0x10, 0x10);
      final w = 1 + bytes[24] + (bytes[25] << 8) + (bytes[26] << 16);
      final h = 1 + bytes[27] + (bytes[28] << 8) + (bytes[29] << 16);
      expect([w,h], path.contains('/abertura/') ? [1254,1254] : [512,512]);
      total += data.lengthInBytes;
    }
    expect(expected, isEmpty);
    expect(total, 1538654);
  });
  test('appearance persists offline and unknown values use original', () async {
    final c = PetitaAppearanceController();
    expect(await c.select(PetitaPalette.oceano), isTrue);
    final restored = PetitaAppearanceController();
    await restored.restore();
    expect(restored.value, PetitaPalette.oceano);
    expect(PetitaPalette.fromSaved('esmeralda'), PetitaPalette.rosa);
    c.dispose(); restored.dispose();
  });
  testWidgets('consent mascot follows the chosen appearance', (tester) async {
    final c = PetitaAppearanceController();
    await tester.pumpWidget(PetitaAppearanceScope(controller: c,
      child: MaterialApp(home: ConsentGateScreen(onAccepted: () {}))));
    await tester.pumpAndSettle();
    final mascot = find.byKey(const Key('petita_consent_mascot'));
    expect((tester.widget<Image>(mascot).image as AssetImage).assetName,
      petitaAsset(PetitaPalette.rosa, PetitaPose.base, opening: true));
    await c.select(PetitaPalette.oceano);
    await tester.pumpAndSettle();
    expect((tester.widget<Image>(mascot).image as AssetImage).assetName,
      petitaAsset(PetitaPalette.oceano, PetitaPose.base, opening: true));
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('opening and contextual portrait use independent resolutions and palettes', (tester) async {
    final c = PetitaAppearanceController();
    await tester.pumpWidget(PetitaAppearanceScope(controller: c,
      child: MaterialApp(home: Builder(builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: const Scaffold(body: Column(children: [
          PetitaAnimatedMascot(size: 168), PetitaPalettePicker(),
          PetitaPortraitImage(size: 50, pose: PetitaPose.feliz),
        ])))))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('petita_opening_art')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('petita_palette_lavanda')));
    await tester.pumpAndSettle();
    expect(c.value, PetitaPalette.lavanda);
    final paths = tester.widgetList<Image>(find.byType(Image))
      .map((w) => (w.image as AssetImage).assetName).toList();
    expect(paths, contains(petitaAsset(PetitaPalette.lavanda, PetitaPose.base, opening: true)));
    expect(paths, contains(petitaAsset(PetitaPalette.lavanda, PetitaPose.feliz)));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
