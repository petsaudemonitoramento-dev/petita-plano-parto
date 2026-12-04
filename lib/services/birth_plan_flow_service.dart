import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/birth_plan_question.dart';
import '../models/questionnaire_snapshot.dart';
import 'birth_plan_explanations.dart';
import 'initial_questionnaire.dart';
import 'neon_api_client.dart';
import 'storage_service.dart';

class BirthPlanFlowService {
  // Assigned only by the configured institutional runtime. Widget tests and
  // offline builds do not make network calls.
  static NeonApiClient? onlineApi;
  static const _cacheKey = 'petita.public_questionnaire.v1';
  final StorageService storage = StorageService();

  Future<List<BirthPlanQuestion>> bundledQuestions() async {
    final raw = await rootBundle.loadString('assets/data/birth_plan_flow.json');
    final data = jsonDecode(raw) as List<dynamic>;
    return data.map((item) => BirthPlanQuestion.fromJson(item as Map<String, dynamic>)).toList();
  }

  Future<List<BirthPlanQuestion>> loadQuestions() async {
    final snapshot = await storage.loadQuestionnaireSnapshot();
    return snapshot?.questions ?? await bundledQuestions();
  }

  static String? explanationFor(BirthPlanQuestion question) {
    // Empty published text intentionally disables educational content.
    final value = question.explanation ?? BirthPlanExplanations.forQuestion(question.id);
    return value == null || value.trim().isEmpty ? null : value;
  }

  Future<List<BirthPlanQuestion>> beginPlan() async {
    final pinned = await storage.loadQuestionnaireSnapshot();
    if (pinned != null) return pinned.questions;
    if ((await storage.loadAnswers()).isNotEmpty || (await storage.loadConsultationPending()).isNotEmpty) {
      return bundledQuestions(); // historical unversioned plans never migrate implicitly
    }
    final api = onlineApi;
    QuestionnaireSnapshot? snapshot;
    final prefs = await SharedPreferences.getInstance();
    if (api != null) {
      try {
        final rows = await api.getQuestionnaire().timeout(const Duration(seconds: 4));
        snapshot = QuestionnaireSnapshot.fromJson(rows.single);
        // The cache contains only publicly published content, never answers.
        await prefs.setString(_cacheKey, jsonEncode(snapshot.toJson()));
      } catch (_) { /* offline fallback */ }
    }
    if (snapshot == null) {
      try {
        final cached = prefs.getString(_cacheKey);
        if (cached != null) snapshot = QuestionnaireSnapshot.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
      } catch (_) { /* invalid cache is not applied */ }
    }
    if (snapshot == null && api == null) return bundledQuestions();
    snapshot ??= QuestionnaireSnapshot.fromJson(Map<String, dynamic>.from(jsonDecode(initialQuestionnaireJson) as Map));
    await storage.pinNewQuestionnaire(snapshot);
    return snapshot.questions;
  }
}
