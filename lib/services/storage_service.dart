import 'institutional/protected_patient_store.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/birth_plan_answer.dart';
import '../models/questionnaire_snapshot.dart';
import 'gestational_age_service.dart';
import '../models/consent_record.dart';
import '../models/knowledge_document.dart';
import '../models/ubs_question.dart';
import '../models/ubs_unit.dart';
import '../models/user_profile.dart';
import '../models/treatment_preferences.dart';

class LocalPersistenceException extends StateError {
  LocalPersistenceException() : super(
    'Não foi possível confirmar a alteração neste aparelho. Tente novamente.',
  );
}

class StorageService {
  static ProtectedPatientStore? protectedStore;
  static bool protectionRequired = false;
  static Future<void> Function(bool revokeConsent)? beforeLocalClear;
  Object? _read(SharedPreferences prefs,String key) {
    if (!ProtectedPatientStore.patientKeys.contains(key)) return prefs.get(key);
    if (protectionRequired && protectedStore == null) throw LocalPersistenceException();
    return protectedStore?.read(key) ?? (protectedStore == null ? prefs.get(key) : null);
  }
  Future<void> _protectedWrite(String key,Object? value) async {
    if(protectedStore==null)throw LocalPersistenceException();
    try {await protectedStore!.write(key,value);} catch(_){throw LocalPersistenceException();}
  }

  static Future<void>? _pendingMutation;

  // One queue across service instances, including reset/revocation operations.
  Future<void> _serialize(Future<void> Function() action) {
    late final Future<void> tail;
    void release() {
      if (identical(_pendingMutation, tail)) _pendingMutation = null;
    }
    final result = (_pendingMutation ?? Future<void>.value()).then((_) => action()).then<void>(
      (_) => release(), onError: (Object error, StackTrace stack) {
        release();
        Error.throwWithStackTrace(error, stack);
      },
    );
    tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _pendingMutation = tail;
    return result;
  }

  static const _answersKey = 'birth_plan_answers';
  static const _deferredConsultationKey = 'birth_plan_consultation_deferred_v1';
  static const _consultationNotesKey = 'birth_plan_consultation_notes_v1';
  static const _treatmentKey = 'birth_plan_treatment_preferences_v1';
  static const _consentRecordKey = 'consent_record_v2';
  static const _legacyConsentKey = 'consent_accepted';
  static const _ubsQuestionsKey = 'ubs_questions';
  static const _profileKey = 'local_user_profile';
  static const _customUbsKey = 'custom_ubs_units';
  static const _documentsKey = 'knowledge_documents_local';

  // SharedPreferences updates its cache even when the platform rejects a write.
  // Reload on success and failure so callers never mistake that cache for storage.
  Future<void> _confirm(SharedPreferences prefs, Future<bool> Function() write,
      bool Function() matches) async {
    try {
      if (!await write()) throw LocalPersistenceException();
      await prefs.reload();
      if (!matches()) throw LocalPersistenceException();
    } catch (_) {
      try { await prefs.reload(); } catch (_) { /* Never claim a successful write. */ }
      throw LocalPersistenceException();
    }
  }

  Future<void> _putString(SharedPreferences prefs, String key, String value) =>
      (ProtectedPatientStore.patientKeys.contains(key) && (protectionRequired || protectedStore != null))
          ? _protectedWrite(key,value) : _confirm(prefs, () => prefs.setString(key, value), () => prefs.getString(key) == value);

  Future<void> _putList(SharedPreferences prefs, String key, List<String> value) =>
      (ProtectedPatientStore.patientKeys.contains(key) && (protectionRequired || protectedStore != null))
          ? _protectedWrite(key,value) : _confirm(prefs, () => prefs.setStringList(key, value),
          () => jsonEncode(prefs.getStringList(key)) == jsonEncode(value));

  Future<void> _remove(SharedPreferences prefs, String key) =>
      (ProtectedPatientStore.patientKeys.contains(key) && (protectionRequired || protectedStore != null))
          ? _protectedWrite(key,null) : _confirm(prefs, () => prefs.remove(key), () => !prefs.containsKey(key));

  // Store the instrument and answers in the same protected record. A version
  // change cannot leave existing answers attached to a different questionnaire.
  Future<QuestionnaireSnapshot?> loadQuestionnaireSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _read(prefs, _answersKey);
    if (raw is! String) return null;
    dynamic decoded;
    try { decoded = jsonDecode(raw); } on FormatException { return null; }
    if (decoded is! Map || !decoded.containsKey('questionnaire')) return null;
    try {
      return QuestionnaireSnapshot.fromJson(Map<String, dynamic>.from(decoded['questionnaire'] as Map));
    } catch (_) {
      throw LocalPersistenceException();
    }
  }

  Future<void> _writeAnswers(List<BirthPlanAnswer> answers, QuestionnaireSnapshot? snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    final values = answers.map((a) => a.toJson()).toList();
    if (snapshot != null && answers.any((a) => !snapshot.questions.any((q) => q.id == a.questionId))) {
      throw LocalPersistenceException();
    }
    await _putString(prefs, _answersKey, jsonEncode(snapshot == null ? values : {
      'questionnaire': snapshot.toJson(), 'answers': values,
    }));
  }

  Future<void> saveAnswers(List<BirthPlanAnswer> answers) => _serialize(() async {
    await _writeAnswers(answers, await loadQuestionnaireSnapshot());
  });

  Future<void> pinNewQuestionnaire(QuestionnaireSnapshot snapshot) => _serialize(() async {
    if ((await loadAnswers()).isNotEmpty || (await loadConsultationPending()).isNotEmpty ||
        await loadQuestionnaireSnapshot() != null) throw LocalPersistenceException();
    await _writeAnswers([], snapshot);
  });

  Future<void> saveRestoredPlan(List<BirthPlanAnswer> answers, QuestionnaireSnapshot? snapshot) => _serialize(() async {
    await _writeAnswers(answers, snapshot);
  });

  /// Date input has an explicit meaning. A DUM is never persisted as a DPP.
  Future<List<BirthPlanAnswer>> savePlanDueDate(String input, {required bool fromDum}) async {
    final due = fromDum
        ? GestationalAgeService.dppFromDum(input)
        : GestationalAgeService.normalizeDpp(input);
    if (due == null) throw ArgumentError('Data inválida');
    return savePlanAnswer('dpp', [due]);
  }

  /// Update a single canonical answer against the latest local snapshot.
  /// DPP and its derived gestational age are saved together in one record.
  Future<List<BirthPlanAnswer>> savePlanAnswer(String questionId, List<String> values) async {
    final cleaned = values.map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
    if (cleaned.isEmpty) throw ArgumentError('Resposta vazia');
    if (questionId == 'dpp') {
      final normalized = cleaned.length == 1 ? GestationalAgeService.normalizeDpp(cleaned.first) : null;
      if (normalized == null) throw ArgumentError('DPP inválida');
      cleaned[0] = normalized;
    }
    late List<BirthPlanAnswer> updated;
    await _serialize(() async {
      updated = await loadAnswers();
      updated.removeWhere((a) => a.questionId == questionId);
      updated.add(BirthPlanAnswer(questionId: questionId, values: cleaned));
      final resolved = {questionId};
      if (questionId == 'dpp') {
        updated.removeWhere((a) => a.questionId == 'semanas_gestacao');
        final estimate = GestationalAgeService.estimate(cleaned.first);
        if (estimate != null) {
          updated.add(BirthPlanAnswer(questionId: 'semanas_gestacao', values: [estimate]));
          resolved.add('semanas_gestacao');
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await _writeAnswers(updated, await loadQuestionnaireSnapshot());
      final pending = await loadConsultationPending();
      if (pending.any(resolved.contains)) {
        pending.removeAll(resolved);
        await _putList(prefs, _deferredConsultationKey, pending.toList());
      }
    });
    return updated;
  }

  Future<List<BirthPlanAnswer>> loadAnswers() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = _read(prefs, _answersKey);
      if (raw == null) return [];
      final decoded = jsonDecode(raw as String);
      if (decoded is Map && decoded.containsKey('questionnaire')) {
        try {
          final snapshot = QuestionnaireSnapshot.fromJson(Map<String, dynamic>.from(decoded['questionnaire'] as Map));
          final data = (decoded['answers'] as List).map((item) => BirthPlanAnswer.fromJson(Map<String, dynamic>.from(item as Map))).toList();
          if (data.any((a) => !snapshot.questions.any((q) => q.id == a.questionId))) throw LocalPersistenceException();
          return data;
        } catch (_) { throw LocalPersistenceException(); }
      }
      final data = decoded as List<dynamic>;
      return data.map((item) => BirthPlanAnswer.fromJson(item as Map<String, dynamic>)).toList();
    } on FormatException {
      return [];
    } on TypeError {
      return [];
    }
  }

  Future<Set<String>> loadConsultationPending() async {
    final prefs = await SharedPreferences.getInstance();
    return List<String>.from(_read(prefs, _deferredConsultationKey) as List? ?? []).toSet();
  }

  Future<void> deferQuestionForConsultation(String questionId) => _serialize(() async {
    final ids = await loadConsultationPending();
    ids.add(questionId);
    final prefs = await SharedPreferences.getInstance();
    await _putList(prefs, _deferredConsultationKey, ids.toList());
  });

  Future<void> resolveQuestionForConsultation(String questionId) => _serialize(() async {
    final ids = await loadConsultationPending();
    ids.remove(questionId);
    final prefs = await SharedPreferences.getInstance();
    await _putList(prefs, _deferredConsultationKey, ids.toList());
  });

  Future<String> loadConsultationNotes() async {
    final prefs = await SharedPreferences.getInstance();
    return _read(prefs, _consultationNotesKey) as String? ?? '';
  }

  Future<void> saveConsultationNotes(String notes) => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    await _putString(prefs, _consultationNotesKey, notes.trim());
  });

  Future<void> clearAnswers() => _serialize(() async {
    await beforeLocalClear?.call(false);
    final prefs = await SharedPreferences.getInstance();
    await _remove(prefs, _answersKey);
    await _remove(prefs, _treatmentKey);
    await _remove(prefs, _deferredConsultationKey);
    await _remove(prefs, _consultationNotesKey);
  });

  Future<TreatmentPreferences?> loadTreatmentPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _read(prefs, _treatmentKey);
    if (raw == null) return null;
    try {
      return TreatmentPreferences.fromJson(jsonDecode(raw as String) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveTreatmentPreferences(TreatmentPreferences value) => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    await _putString(prefs, _treatmentKey, jsonEncode(value.toJson()));
  });

  Future<void> clearTreatmentPreferences() => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    await _remove(prefs, _treatmentKey);
  });

  Future<bool> hasConsent() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _read(prefs, _consentRecordKey);
    if (raw == null) return false;
    try {
      final record = ConsentRecord.fromJson(jsonDecode(raw as String) as Map<String, dynamic>);
      return record.isCurrentAndComplete;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveConsentAcknowledgements() => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    final record = ConsentRecord(
      acceptedTerms: true,
      acceptedPrivacy: true,
      acceptedResponsibility: true,
      acceptedPlanScience: true,
      acceptedHealthData: true,
      termsVersion: ConsentRecord.currentVersion,
      acceptedAt: DateTime.now(),
    );
    await _putString(prefs, _consentRecordKey, jsonEncode(record.toJson()));
    await _remove(prefs, _legacyConsentKey);
  });

  Future<void> revokeConsentAndClearPatientData() => _serialize(() async {
    await beforeLocalClear?.call(true);
    final prefs = await SharedPreferences.getInstance();
    await _remove(prefs, _consentRecordKey);
    await _remove(prefs, _legacyConsentKey);
    await _remove(prefs, _answersKey);
    await _remove(prefs, _treatmentKey);
    await _remove(prefs, _deferredConsultationKey);
    await _remove(prefs, _consultationNotesKey);
    await _remove(prefs, _profileKey);
    await _remove(prefs, _ubsQuestionsKey);
    // Ação local; não remove informações anteriormente sincronizadas na nuvem.
  });

  Future<void> saveProfile(UserProfile profile) => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    await _putString(prefs, _profileKey, jsonEncode(profile.toJson()));
  });

  Future<UserProfile?> loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = _read(prefs, _profileKey);
      if (raw == null) return null;
      return UserProfile.fromJson(jsonDecode(raw as String) as Map<String, dynamic>);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> clearProfile() => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    await _remove(prefs, _profileKey);
  });

  Future<void> saveUbsQuestion(UbsQuestion question) => _serialize(() async {
    final items = await loadUbsQuestions();
    items.add(question);
    await _saveUbsQuestions(items);
  });

  Future<List<UbsQuestion>> loadUbsQuestions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _read(prefs, _ubsQuestionsKey);
    if (raw == null) return [];
    final data = jsonDecode(raw as String) as List<dynamic>;
    return data.map((item) => UbsQuestion.fromJson(item as Map<String, dynamic>)).toList();
  }

  Future<void> answerUbsQuestion(String id, String answer) => _serialize(() async {
    final items = await loadUbsQuestions();
    final updated = items.map((q) {
      if (q.id == id) return q.copyWith(answer: answer, answeredAt: DateTime.now());
      return q;
    }).toList();
    await _saveUbsQuestions(updated);
  });

  Future<void> _saveUbsQuestions(List<UbsQuestion> items) async {
    final prefs = await SharedPreferences.getInstance();
    await _putString(prefs, _ubsQuestionsKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  Future<List<UbsUnit>> loadCustomUbsUnits() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _read(prefs, _customUbsKey);
    if (raw == null) return [];
    final data = jsonDecode(raw as String) as List<dynamic>;
    return data.map((item) => UbsUnit.fromJson(item as Map<String, dynamic>)).toList();
  }

  Future<void> addCustomUbsUnit(UbsUnit unit) => _serialize(() async {
    final items = await loadCustomUbsUnits();
    items.add(unit);
    final prefs = await SharedPreferences.getInstance();
    await _putString(prefs, _customUbsKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  });

  Future<List<KnowledgeDocument>> loadKnowledgeDocuments() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _read(prefs, _documentsKey);
    if (raw == null) return [];
    final data = jsonDecode(raw as String) as List<dynamic>;
    return data.map((item) => KnowledgeDocument.fromJson(item as Map<String, dynamic>)).toList();
  }

  Future<void> addKnowledgeDocument(KnowledgeDocument document) => _serialize(() async {
    final items = await loadKnowledgeDocuments();
    items.add(document);
    final prefs = await SharedPreferences.getInstance();
    await _putString(prefs, _documentsKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  });
}
