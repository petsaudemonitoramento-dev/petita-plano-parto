import 'birth_plan_question.dart';

/// Public, immutable instrument definition. No patient data.
class QuestionnaireSnapshot {
  QuestionnaireSnapshot._(this.version, this.questions);
  final int version;
  final List<BirthPlanQuestion> questions;

  factory QuestionnaireSnapshot.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    final raw = json['questions'];
    if (version is! int || version < 1 || raw is! List || raw.length < 5 || raw.length > 60) {
      throw const FormatException('Versão inválida.');
    }
    final questions = raw.map((v) => BirthPlanQuestion.fromJson(Map<String, dynamic>.from(v as Map))).toList();
    const core = ['nome_gestante', 'dpp', 'semanas_gestacao', 'ubs_referencia'];
    final ids = questions.map((q) => q.id).toSet();
    if (ids.length != questions.length ||
        List.generate(core.length, (i) => questions[i].id == core[i]).contains(false) ||
        questions.last.id != 'observacoes_finais' ||
        questions[1].options.isNotEmpty ||
        questions.any((q) => !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(q.id) ||
          q.section.trim().isEmpty || q.question.trim().isEmpty ||
          q.reportTitle == null || q.reportTitle!.trim().isEmpty || q.explanation == null ||
          q.options.length > 30 || q.options.toSet().length != q.options.length)) {
      throw const FormatException('Questionário inválido.');
    }
    return QuestionnaireSnapshot._(version, List.unmodifiable(questions));
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'questions': questions.map((q) => q.toJson()).toList(),
  };
}
