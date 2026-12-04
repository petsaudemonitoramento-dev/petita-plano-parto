import 'package:flutter_test/flutter_test.dart';
import 'package:plano_parto_pet_saude/services/gestational_age_service.dart';

void main() {
  test('DUM adds exactly 280 days using calendar dates', () {
    final now = DateTime(2026, 11, 30);
    expect(GestationalAgeService.dppFromDum('10092026', onDate: now), '17/06/2027');
    expect(GestationalAgeService.dppFromDum('29/02/2024', onDate: DateTime(2024, 3, 1)), '05/12/2024');
    expect(GestationalAgeService.dppFromDum('01/12/2026', onDate: now), isNull);
    expect(GestationalAgeService.dppFromDum('31/02/2026', onDate: now), isNull);
    expect(GestationalAgeService.dppFromDum('01/01/2026', onDate: now), isNull);
  });
  test('normaliza oito dígitos sem aceitar datas impossíveis', () {
    expect(GestationalAgeService.normalizeDpp('17112026'), '17/11/2026');
    expect(GestationalAgeService.normalizeDpp('17/11/2026'), '17/11/2026');
    expect(GestationalAgeService.normalizeDpp('31022026'), isNull);
    expect(GestationalAgeService.normalizeDpp('1711202'), isNull);
    expect(GestationalAgeService.normalizeDpp('17a112026'), isNull);
    expect(GestationalAgeService.normalizeDpp(''), isNull);
  });
  test('calcula estimativa de 37 semanas com DPP em 18/11/2026', () {
    expect(
      GestationalAgeService.estimate(
        '18/11/2026', onDate: DateTime(2026, 10, 28),
      ),
      '37 semanas e 0 dias (estimativa em 28/10/2026)',
    );
  });

  test('recusa datas inválidas e estimativas fora da faixa', () {
    expect(GestationalAgeService.parseDpp('31/02/2026'), isNull);
    expect(GestationalAgeService.parseDpp('18-11-2026'), isNull);
    expect(GestationalAgeService.estimate('18/11/2027', onDate: DateTime(2026, 10, 28)), isNull);
    expect(GestationalAgeService.estimate('01/01/2026', onDate: DateTime(2026, 10, 28)), isNull);
    expect(GestationalAgeService.estimate('01/01/2006', onDate: DateTime(2026, 12, 1)), isNull);
    expect(GestationalAgeService.estimate('01/06/2027', onDate: DateTime(2026, 12, 1)), isNotNull);
  });

  test('calcula atravessando virada de ano com dias corridos', () {
    expect(
      GestationalAgeService.estimate('21/01/2027', onDate: DateTime(2026, 12, 31)),
      '37 semanas e 0 dias (estimativa em 31/12/2026)',
    );
  });
}
