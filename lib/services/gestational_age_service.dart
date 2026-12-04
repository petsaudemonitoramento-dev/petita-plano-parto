/// Calcula uma estimativa da idade gestacional a partir de DPP informada
/// para 40 semanas e da data local de preenchimento do plano.
///
/// Não substitui ultrassonografia, acompanhamento pré-natal ou avaliação clínica.
class GestationalAgeService {
  /// Normalize a manually typed date without relaxing strict calendar validation.
  static String? normalizeDpp(String value) {
    var text = value.trim();
    if (RegExp(r'^\d{8}$').hasMatch(text)) {
      text = '${text.substring(0, 2)}/${text.substring(2, 4)}/${text.substring(4)}';
    }
    return parseDpp(text) == null ? null : text;
  }

  /// Estimate using the first day of the last menstrual period (280 days).
  /// UTC date-only arithmetic avoids DST changes. Uncertain or implausible
  /// dates should be confirmed with prenatal care rather than guessed.
  static String? dppFromDum(String value, {DateTime? onDate}) {
    final normalized = normalizeDpp(value);
    final dum = normalized == null ? null : parseDpp(normalized);
    if (dum == null) return null;
    final now = onDate ?? DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final start = DateTime.utc(dum.year, dum.month, dum.day);
    final days = today.difference(start).inDays;
    if (days < 0 || days > 294) return null;
    final due = start.add(const Duration(days: 280));
    return '${due.day.toString().padLeft(2, '0')}/${due.month.toString().padLeft(2, '0')}/${due.year}';
  }

  static DateTime? parseDpp(String value) {
    final match = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(value.trim());
    if (match == null) return null;
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    if (year < 1900 || year > 2200) return null;
    final date = DateTime(year, month, day);
    if (date.day != day || date.month != month || date.year != year) return null;
    return date;
  }

  static String? estimate(String dppBr, {DateTime? onDate}) {
    final dpp = parseDpp(dppBr);
    if (dpp == null) return null;
    final now = onDate ?? DateTime.now();
    final reference = DateTime(now.year, now.month, now.day);
    // Date-only arithmetic in UTC avoids daylight-saving/time-zone edge cases.
    final daysToDue = DateTime.utc(dpp.year, dpp.month, dpp.day)
        .difference(DateTime.utc(reference.year, reference.month, reference.day))
        .inDays;
    final gestationalDays = 280 - daysToDue;
    // Reject implausible results rather than displaying false clinical certainty.
    if (gestationalDays < 0 || gestationalDays > 294) return null;
    final weeks = gestationalDays ~/ 7;
    final days = gestationalDays % 7;
    final dd = reference.day.toString().padLeft(2, '0');
    final mm = reference.month.toString().padLeft(2, '0');
    return '$weeks semanas e $days dias (estimativa em $dd/$mm/${reference.year})';
  }
}
