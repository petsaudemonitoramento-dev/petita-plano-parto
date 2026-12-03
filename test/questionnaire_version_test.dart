import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:plano_parto_pet_saude/models/birth_plan_answer.dart';
import 'package:plano_parto_pet_saude/models/questionnaire_snapshot.dart';
import 'package:plano_parto_pet_saude/services/birth_plan_flow_service.dart';
import 'package:plano_parto_pet_saude/services/storage_service.dart';
import 'package:plano_parto_pet_saude/services/pdf_service.dart';
import 'pdf_service_test.dart' show pdfText;
import 'support/offline_helpers.dart';

Future<QuestionnaireSnapshot> instrument(int version, {String title = 'Preferência adicionada'}) async {
  final bundled = await BirthPlanFlowService().bundledQuestions();
  final data = bundled.map((q) => q.toJson()).toList();
  data.insert(data.length - 1, {
    'id': 'q_nova', 'section': 'Preferências adicionais', 'question': 'Pergunta fictícia nova?',
    'options': ['Escolha fictícia'], 'multiple': false, 'allowOther': false,
    'reportTitle': title, 'explanation': 'Explicação publicada fictícia.',
  });
  return QuestionnaireSnapshot.fromJson({'version': version, 'questions': data});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(resetOfflineState);

  test('new plan pins its instrument; saving answers preserves its definition', () async {
    final storage = StorageService();
    final snapshot = await instrument(2);
    await storage.pinNewQuestionnaire(snapshot);
    await storage.savePlanAnswer('q_nova', ['Escolha fictícia']);
    await storage.savePlanAnswer('nome_gestante', ['Pessoa fictícia']);
    final loaded = await storage.loadQuestionnaireSnapshot();
    expect(loaded!.version, 2);
    expect((await BirthPlanFlowService().loadQuestions()).length, 32);
    expect(BirthPlanFlowService.explanationFor(loaded.questions.firstWhere((q) => q.id == 'q_nova')), 'Explicação publicada fictícia.');
    await expectLater(storage.pinNewQuestionnaire(await instrument(3)), throwsA(isA<LocalPersistenceException>()));
    expect((await storage.loadQuestionnaireSnapshot())!.version, 2);
    expect((await storage.loadAnswers()).length, 2);
  });

  test('old unversioned plans remain unversioned even with a new version available', () async {
    final storage = StorageService();
    await storage.saveAnswers([BirthPlanAnswer(questionId: 'nome_gestante', values: ['Pessoa fictícia'])]);
    expect((await BirthPlanFlowService().beginPlan()).length, 31);
    expect(await storage.loadQuestionnaireSnapshot(), isNull);
  });

  test('versioned visual PDF retains the established first-page template', () async {
    final snapshot = await instrument(2);
    final answers = [
      BirthPlanAnswer(questionId: 'nome_gestante', values: ['Pessoa fictícia']),
      BirthPlanAnswer(questionId: 'alivio_dor', values: ['Banho morno']),
      BirthPlanAnswer(questionId: 'q_nova', values: ['Escolha fictícia completa']),
    ];
    final bytes = await PdfService().buildBirthPlanPdf(questions: snapshot.questions, answers: answers,
      format: BirthPlanPdfFormat.resumoVisual, questionnaireVersion: 2);
    final first = firstPageText(bytes);
    for (final heading in ['Dados da gestante', 'Acompanhante e apoio', 'Trabalho de parto',
      'Alívio da dor', 'Nascimento', 'Cuidados com o bebê', 'Em caso de cesárea', 'Observações finais',
      'Profissional/Equipe']) {
      expect(first, contains(heading));
    }
    expect(pdfText(bytes), contains('Escolha fictícia completa'));
    expect(pdfText(bytes), contains('Registro completo das respostas'));
    final directory = await Directory('build/test_artifacts/petita').create(recursive: true);
    await File('${directory.path}/versionado_visual.pdf').writeAsBytes(bytes);
  });

  test('versioned declaration retains original header and signatures and paginates long answers', () async {
    final snapshot = await instrument(2);
    final short = await PdfService().buildBirthPlanPdf(questions: snapshot.questions,
      answers: [BirthPlanAnswer(questionId: 'q_nova', values: ['Escolha fictícia'])], questionnaireVersion: 2);
    final first = firstPageText(short);
    expect(first, contains('Declaração de preferências da gestante'));
    expect(first, contains('Assinatura da gestante'));
    expect(first, contains('Assinatura do(a) profissional de saúde'));
    final long = await PdfService().buildBirthPlanPdf(questions: snapshot.questions,
      answers: [BirthPlanAnswer(questionId: 'q_nova', values: ['${List.filled(900, 'texto de preferência').join(' ')} MARCADORFINAL'])],
      questionnaireVersion: 2);
    expect(pdfText(long), contains('MARCADORFINAL'));
    expect(pdfText(long), contains('Assinatura da gestante'));
    final directory = await Directory('build/test_artifacts/petita').create(recursive: true);
    await File('${directory.path}/versionado_declaracao.pdf').writeAsBytes(short);
  });

  for (final format in BirthPlanPdfFormat.values) {
    test('$format prints new and historical definitions without losing answers', () async {
      final old = await instrument(2);
      final newer = await instrument(3, title: 'Título atualizado');
      final answers = [BirthPlanAnswer(questionId: 'q_nova', values: ['Texto fictício preservado integralmente'])];
      final oldPdf = await PdfService().buildBirthPlanPdf(questions: old.questions, answers: answers, format: format, questionnaireVersion: old.version);
      final newPdf = await PdfService().buildBirthPlanPdf(questions: newer.questions, answers: answers, format: format, questionnaireVersion: newer.version);
      expect(pdfText(oldPdf), contains('Preferência adicionada'));
      expect(pdfText(oldPdf), contains('Texto fictício preservado integralmente'));
      expect(pdfText(oldPdf), contains('Questionário v2'));
      expect(pdfText(newPdf), contains('Título atualizado'));
      expect(pdfText(newPdf), contains('Questionário v3'));
    });
  }
}

String firstPageText(Uint8List bytes) {
  final directory = Directory.systemTemp.createTempSync('petita-layout-test-');
  try {
    final file = File('${directory.path}/report.pdf')..writeAsBytesSync(bytes);
    final result = Process.runSync('pdftotext', ['-f', '1', '-l', '1', '-layout', file.path, '-'], stdoutEncoding: utf8);
    expect(result.exitCode, 0);
    return (result.stdout as String).replaceAll(RegExp(r'\s+'), ' ');
  } finally {
    directory.deleteSync(recursive: true);
  }
}
