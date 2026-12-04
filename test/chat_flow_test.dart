import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:plano_parto_pet_saude/services/initial_questionnaire.dart';
import 'package:plano_parto_pet_saude/models/questionnaire_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plano_parto_pet_saude/screens/chat/chat_screen.dart';
import 'package:plano_parto_pet_saude/screens/birth_plan/birth_plan_summary_screen.dart';
import 'package:plano_parto_pet_saude/services/birth_plan_flow_service.dart';
import 'package:plano_parto_pet_saude/services/birth_plan_explanations.dart';
import 'package:plano_parto_pet_saude/services/storage_service.dart';
import 'package:plano_parto_pet_saude/models/treatment_preferences.dart';
import 'package:plano_parto_pet_saude/models/birth_plan_answer.dart';

import 'support/offline_helpers.dart';

void main() {
  setUp(resetOfflineState);

  test('pain relief specifies peridural without adding a question', () async {
    final questions = await BirthPlanFlowService().loadQuestions();
    expect(questions, hasLength(31));
    final pain = questions.singleWhere((q) => q.id == 'alivio_dor');
    expect(pain.multiple, isTrue);
    expect(pain.options, contains('Analgesia medicamentosa (peridural), se indicada e disponível'));
    expect(pain.options, isNot(contains('Analgesia medicamentosa, se indicada e disponível')));
    final explanation = BirthPlanExplanations.forQuestion(pain.id);
    expect(explanation, contains('peridural'));
    expect(explanation, contains('epidural'));
    expect(explanation, contains('contraindicações'));
  });

  Future<void> openChat(WidgetTester tester) async {
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(const MaterialApp(home: ChatScreen()));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    if ((await StorageService().loadAnswers()).isNotEmpty) {
      // Novas versões só retomam dados locais mediante escolha explícita.
      expect(find.text('Encontramos um plano salvo'), findsOneWidget);
      await tester.tap(find.text('Continuar meu plano'));
      await advanceChat(tester);
    }
  }

  String testDpp() {
    final date = DateTime.now().add(const Duration(days: 21));
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  Future<void> chooseKnownDpp(WidgetTester tester) async {
    final button = find.text('Já sei minha DPP pelo pré-natal');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> reachPriorities(WidgetTester tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await openChat(tester);
    await sendText(tester, 'Gestante Sintetica');
    await tapChoice(tester, 'Prefiro não informar');
    await chooseKnownDpp(tester);
    await sendText(tester, testDpp());
    for (final q in questions.skip(3).take(2)) {
      await tapChoice(tester, q.options.first);
    }
  }

  testWidgets('DPP formats digits, shows invalid date visibly and sends by button', (tester) async {
    await openChat(tester);
    await sendText(tester, 'Gestante Sintetica');
    await tapChoice(tester, 'Prefiro não informar');
    await chooseKnownDpp(tester);
    final field = find.byType(TextField).first;
    expect(tester.widget<TextField>(field).keyboardType, TextInputType.number);
    await tester.enterText(field, '31022026');
    expect(tester.widget<TextField>(field).controller!.text, '31/02/2026');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Informe uma data válida no formato DD/MM/AAAA.'), findsOneWidget);
    expect((await StorageService().loadAnswers()), hasLength(1));
    final date = testDpp();
    await tester.enterText(field, date.replaceAll('/', ''));
    expect(tester.widget<TextField>(field).controller!.text, date);
    await tester.tap(find.byIcon(Icons.send));
    await advanceChat(tester);
    final saved = await StorageService().loadAnswers();
    expect(saved.singleWhere((a) => a.questionId == 'dpp').values, [date]);
    expect(find.textContaining('Escolha sua UBS de referência'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DPP sends using keyboard action', (tester) async {
    await openChat(tester);
    await sendText(tester, 'Gestante Sintetica');
    await tapChoice(tester, 'Prefiro não informar');
    await chooseKnownDpp(tester);
    final date = testDpp();
    await tester.enterText(find.byType(TextField).first, date.replaceAll('/', ''));
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await advanceChat(tester);
    expect((await StorageService().loadAnswers()).singleWhere((a) => a.questionId == 'dpp').values, [date]);
  });

  testWidgets('DUM calculates DPP and only saves after confirmation', (tester) async {
    await openChat(tester);
    await sendText(tester, 'Gestante Sintetica');
    await tapChoice(tester, 'Prefiro não informar');
    expect(find.textContaining('primeiro dia da sua última menstruação'), findsOneWidget);
    final now = DateTime.now();
    final dum = DateTime.utc(now.year, now.month, now.day).subtract(const Duration(days: 100));
    final due = dum.add(const Duration(days: 280));
    String br(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    await sendText(tester, br(dum).replaceAll('/', ''));
    expect(find.byKey(const Key('petita_calculated_dpp')), findsOneWidget);
    expect(find.text(br(due)), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(1));
    final confirm = find.text('Confirmar e continuar');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await advanceChat(tester);
    final saved = await StorageService().loadAnswers();
    expect(saved.singleWhere((a) => a.questionId == 'dpp').values, [br(due)]);
    expect(saved.any((a) => a.questionId == 'dum'), isFalse);
    expect(find.textContaining('Escolha sua UBS de referência'), findsOneWidget);
  });

  testWidgets('unknown DUM and DPP do not invent a date', (tester) async {
    await openChat(tester);
    await sendText(tester, 'Gestante Sintetica');
    await tapChoice(tester, 'Prefiro não informar');
    final unknown = find.text('Não sei informar');
    await tester.ensureVisible(unknown);
    await tester.tap(unknown);
    await advanceChat(tester);
    expect(await StorageService().loadAnswers(), hasLength(1));
    expect(await StorageService().loadConsultationPending(), contains('dpp'));
    expect(find.textContaining('Quantas semanas de gestação'), findsOneWidget);
  });

  testWidgets('31 canonical answers persist with DPP and optional pronouns',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    expect(questions, hasLength(31));
    await openChat(tester);
    for (var i = 0; i < questions.length; i++) {
      final q = questions[i];
      // The third canonical answer is calculated rather than asked.
      if (q.id == 'semanas_gestacao') continue;
      final shown = i < 2 ? i + 1 : i;
      final total = i < 2 ? 31 : 30;
      expect(find.text('Etapa $shown de $total'), findsOneWidget);
      if (q.multiple) {
        await tapChoice(tester, q.options[0]);
        await tapChoice(tester, q.options[1]);
        await tapChoice(tester, q.options[0]);
        await tapChoice(tester, 'Concluir seleção');
      } else if (q.id == 'nome_gestante') {
        await sendText(tester, 'Gestante Sintetica');
        // Optional onboarding between first and second canonical questions.
        await tapChoice(tester, 'Ela/dela');
      } else if (q.id == 'dpp') {
        await chooseKnownDpp(tester);
    await sendText(tester, testDpp());
      } else if (q.id == 'preferencias_culturais') {
        await tapChoice(tester, 'Sim, vou descrever');
        await sendText(tester, 'Preferencia cultural sintetica');
      } else if (q.id == 'observacoes_finais') {
        await sendText(tester, 'Observacao final sintetica');
      } else {
        await tapChoice(tester, q.options.first);
      }
      final saved = await StorageService().loadAnswers();
      expect(saved, hasLength(i == 0 ? 1 : i == 1 ? 3 : i + 1), reason: q.id);
      if (q.id == 'dpp') {
        expect(
          saved.singleWhere((a) => a.questionId == 'semanas_gestacao').values.first,
          contains('estimativa em'),
        );
      } else {
        expect(saved.last.questionId, q.id);
      }
    }
    expect(
      (await StorageService().loadTreatmentPreferences())!.pronouns,
      'Ela/dela',
    );
    expect(find.textContaining('Seu Plano de Parto está pronto'), findsOneWidget);
    expect(find.widgetWithText(InkWell, 'Ver meu plano'), findsOneWidget);
  });

  testWidgets('opção Outro aguarda texto e salva a frase, não o marcador',
      (tester) async {
    await reachPriorities(tester);
    await tapChoice(tester, 'Outro');
    expect(tester.widget<TextField>(find.byType(TextField).first).enabled, isTrue);
    expect(await StorageService().loadAnswers(), hasLength(5));
    await sendText(tester, 'Preferência personalizada sintética');
    final saved = await StorageService().loadAnswers();
    expect(saved.last.questionId, 'prioridade_parto');
    expect(saved.last.values, ['Preferência personalizada sintética']);
  });

  testWidgets('empty multiple selection keeps choices available to recover',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await reachPriorities(tester);
    await tapChoice(tester, 'Concluir seleção');
    expect(
        find.textContaining('Selecione pelo menos uma opção'), findsOneWidget);
    expect(find.widgetWithText(InkWell, 'Sentir segurança'), findsOneWidget);
    await tapChoice(tester, 'Sentir segurança');
    await tapChoice(tester, 'Concluir seleção');
    expect((await StorageService().loadAnswers()).last.values,
        [questions[5].options.first]);
  });

  testWidgets('finish selection is pink before confirmation, purple while saving, then advances', (tester) async {
    await reachPriorities(tester);
    final finish = find.widgetWithText(InkWell, 'Concluir seleção');
    Color? fill() => (tester.widget<AnimatedContainer>(
      find.descendant(of: finish, matching: find.byType(AnimatedContainer)).first
    ).decoration as BoxDecoration).color;
    await tester.ensureVisible(finish);
    await tester.pumpAndSettle();
    expect(fill(), const Color(0xFFC23880));
    await tapChoice(tester, 'Sentir segurança');
    expect(fill(), const Color(0xFFC23880));
    await tester.ensureVisible(finish);
    await tester.tap(finish);
    await tester.pump();
    expect(fill(), const Color(0xFF9B4DE0));
    await advanceChat(tester);
    expect((await StorageService().loadAnswers()).last.questionId, 'prioridade_parto');
    expect((await StorageService().loadAnswers()).last.values, ['Sentir-me segura']);
    expect(finish, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('writing mode can be toggled without losing selected alternatives', (tester) async {
    await reachPriorities(tester);
    await tapChoice(tester, 'Sentir segurança');
    await tapChoice(tester, 'Escrever minha resposta');
    await tester.enterText(find.byType(TextField).first, 'Rascunho');
    await tapChoice(tester, 'Escrever minha resposta');
    expect(find.byType(TextField), findsNothing);
    await tapChoice(tester, 'Escrever minha resposta');
    expect(tester.widget<TextField>(find.byType(TextField).first).controller?.text, 'Rascunho');
    await tapChoice(tester, 'Escrever minha resposta');
    await tapChoice(tester, 'Concluir seleção');
    expect((await StorageService().loadAnswers()).last.values, ['Sentir-me segura']);
  });

  testWidgets('multiple choices and typed complement are both preserved',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await reachPriorities(tester);
    await tapChoice(tester, 'Sentir segurança');
    await tapChoice(tester, 'Escrever minha resposta');
    await sendText(tester, 'Preferencia sintetica adicional');
    expect((await StorageService().loadAnswers()).last.values,
        [questions[5].options.first, 'Preferencia sintetica adicional']);
  });

  testWidgets(
      'reopening a partial plan resumes without deleting persisted answers',
      (tester) async {
    await openChat(tester);
    await sendText(tester, 'Gestante Sintetica');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    // Recreate the widget tree and the storage service, keeping the mock backing store.
    await tester.pumpWidget(const MaterialApp(home: ChatScreen()));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    expect(find.text('Encontramos um plano salvo'), findsOneWidget);
    await tester.tap(find.text('Continuar meu plano'));
    await advanceChat(tester);
    expect(find.text('Etapa 2 de 31'), findsOneWidget);
    expect((await StorageService().loadAnswers()).single.values,
        ['Gestante Sintetica']);
    await chooseKnownDpp(tester);
    await sendText(tester, testDpp());
    expect(await StorageService().loadAnswers(), hasLength(3));
  });

  testWidgets('reopening nine saved answers asks before resuming at step 10',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await StorageService().saveAnswers(syntheticAnswers(questions).take(9).toList());
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(const MaterialApp(home: ChatScreen()));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    expect(find.text('Encontramos um plano salvo'), findsOneWidget);
    expect(find.text('Continuar meu plano'), findsOneWidget);
    expect(find.text('Começar novo plano'), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(9));

    await tester.tap(find.text('Continuar meu plano'));
    await advanceChat(tester);
    expect(find.text('Etapa 10 de 31'), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(9));
  });

  testWidgets('starting again clears only old answers after an explicit choice',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await StorageService().saveAnswers(syntheticAnswers(questions).take(9).toList());
    await StorageService().saveTreatmentPreferences(
      const TreatmentPreferences(pronouns: 'Ela/dela', includeInPdf: true),
    );
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(const MaterialApp(home: ChatScreen()));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    expect(find.text('Encontramos um plano salvo'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await advanceChat(tester);
    expect(await StorageService().loadAnswers(), hasLength(9));
    expect(await StorageService().loadTreatmentPreferences(), isNotNull);

    await tapChoice(tester, 'Montar meu plano');
    await tester.tap(find.text('Começar novo plano'));
    await advanceChat(tester);
    expect(find.text('Etapa 1 de 31'), findsOneWidget);
    expect(await StorageService().loadAnswers(), isEmpty);
    expect(await StorageService().loadTreatmentPreferences(), isNull);
  });

  testWidgets('observations and completion scenes have a single appearance and save before completion', (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await StorageService().saveAnswers(syntheticAnswers(questions.take(30).toList()));
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(MaterialApp(home: const ChatScreen(),
      routes: {'/summary': (_) => const Scaffold(body: Text('Resumo de teste'))}));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    await tester.tap(find.text('Continuar meu plano'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('petita_observations_scene')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(await StorageService().loadAnswers(), hasLength(30));
    await tester.tap(find.text('Escrever minhas observações'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('petita_observations_scene')), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'Observação sintética');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('petita_completion_scene')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect((await StorageService().loadAnswers()).last.values, ['Observação sintética']);
    await tester.tap(find.text('Ver meu plano'));
    await tester.pumpAndSettle();
    expect(find.text('Resumo de teste'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('versioned plan saves personal observations and opens the real editable summary', (tester) async {
    final snapshot = QuestionnaireSnapshot.fromJson(jsonDecode(initialQuestionnaireJson) as Map<String, dynamic>);
    final storage = StorageService();
    await storage.pinNewQuestionnaire(snapshot);
    await storage.saveAnswers(syntheticAnswers(snapshot.questions.take(31).toList()));
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(MaterialApp(home: const ChatScreen(),
      routes: {'/summary': (_) => const BirthPlanSummaryScreen()}));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    await tester.tap(find.text('Continuar meu plano'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Escrever minhas observações'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Minha observação escrita de teste.');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('petita_completion_scene')), findsOneWidget);
    expect((await storage.loadAnswers()).length, 32);
    await tester.tap(find.text('Ver meu plano'));
    await tester.pumpAndSettle();
    final edit = find.byKey(const ValueKey('edit_answer_observacoes_finais'));
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).controller!.text, 'Minha observação escrita de teste.');
    await tester.enterText(field, 'Minha observação atualizada.');
    await tester.pump();
    await tester.ensureVisible(find.text('Salvar minha escolha'));
    await tester.tap(find.text('Salvar minha escolha'));
    for (var i = 0; i < 120 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect((await storage.loadAnswers()).singleWhere((a) => a.questionId == 'observacoes_finais').values, ['Minha observação atualizada.']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('previous restores saved choices and next preserves subsequent answers', (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    final stored = syntheticAnswers(questions.take(9).toList());
    stored[8] = BirthPlanAnswer(questionId: questions[8].id, values: [questions[8].options.first]);
    await StorageService().saveAnswers(stored);
    await openChat(tester);
    expect(find.text('Etapa 10 de 31'), findsOneWidget);
    final previous = find.byKey(const Key('petita_previous_question'));
    await tester.ensureVisible(previous);
    await tester.tap(previous);
    await advanceChat(tester);
    expect(find.text('Etapa 9 de 31'), findsOneWidget);
    final next = find.byKey(const Key('petita_next_question'));
    await tester.ensureVisible(next);
    await tester.tap(next);
    await advanceChat(tester);
    expect(find.text('Etapa 10 de 31'), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(9));
    await tester.ensureVisible(previous);
    await tester.tap(previous);
    await advanceChat(tester);
    await tapChoice(tester, questions[8].options[1]);
    final saved = await StorageService().loadAnswers();
    expect(saved, hasLength(9));
    expect(saved.singleWhere((a) => a.questionId == questions[8].id).values, [questions[8].options[1]]);
    expect(saved.singleWhere((a) => a.questionId == questions[7].id).values, stored[7].values);
    expect(find.text('Etapa 10 de 31'), findsOneWidget);
  });

  testWidgets('summary permits editing a saved choice while preserving later answers', (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    final originals = syntheticAnswers(questions);
    final q = questions[8];
    originals[8] = BirthPlanAnswer(questionId: q.id, values: [q.options.first]);
    await StorageService().saveAnswers(originals);
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(const MaterialApp(home: BirthPlanSummaryScreen()));
    await tester.pumpAndSettle();
    final edit = find.byKey(ValueKey('edit_answer_${q.id}'));
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final choice = find.widgetWithText(CheckboxListTile, q.options[1]);
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar minha escolha'));
    await tester.pumpAndSettle();
    final saved = await StorageService().loadAnswers();
    expect(saved, hasLength(31));
    expect(saved.singleWhere((a) => a.questionId == q.id).values, [q.options[1]]);
    expect(saved.singleWhere((a) => a.questionId == questions.last.id).values, originals.last.values);
    expect(tester.takeException(), isNull);
  });

  testWidgets('final summary shows calculated DPP and gestational age, not raw DUM', (tester) async {
    final now = DateTime.now();
    final dum = DateTime.utc(now.year, now.month, now.day).subtract(const Duration(days: 100));
    String br(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    final expected = br(dum.add(const Duration(days: 280)));
    await StorageService().savePlanDueDate(br(dum), fromDum: true);
    setViewport(tester, const Size(393, 852));
    await tester.pumpWidget(const MaterialApp(home: BirthPlanSummaryScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Data provável do parto (DPP)'), findsOneWidget);
    final due = tester.widget<Text>(find.byKey(const ValueKey('saved_answer_dpp')));
    expect(due.data, expected);
    final age = tester.widget<Text>(find.byKey(const ValueKey('saved_answer_semanas_gestacao')));
    expect(age.data, contains('14 semanas e 2 dias'));
    expect(find.text(br(dum)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('editing DPP recalculates age without altering other saved answers', () async {
    final questions = await BirthPlanFlowService().loadQuestions();
    final store = StorageService();
    final originals = syntheticAnswers(questions);
    await store.saveAnswers(originals);
    final due = testDpp();
    await store.savePlanAnswer('dpp', [due]);
    final updated = await store.loadAnswers();
    expect(updated, hasLength(31));
    expect(updated.singleWhere((a) => a.questionId == 'dpp').values, [due]);
    expect(updated.singleWhere((a) => a.questionId == 'semanas_gestacao').values.first, contains('estimativa em'));
    expect(updated.singleWhere((a) => a.questionId == 'observacoes_finais').values, originals.last.values);
    await expectLater(store.savePlanAnswer('dpp', ['31/02/2026']), throwsArgumentError);
    expect((await store.loadAnswers()).singleWhere((a) => a.questionId == 'dpp').values, [due]);
  });

  testWidgets('finished saved plan asks to view it instead of silently restarting',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await StorageService().saveAnswers(syntheticAnswers(questions));
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(const MaterialApp(home: ChatScreen()));
    await tester.pumpAndSettle();
    await tapChoice(tester, 'Montar meu plano');
    expect(find.text('Encontramos um plano salvo'), findsOneWidget);
    expect(find.text('Ver plano salvo'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await advanceChat(tester);
    expect(await StorageService().loadAnswers(), hasLength(31));
  });

  testWidgets('text input is disabled until the person explicitly chooses to write',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await reachPriorities(tester);
    expect(questions[5].id, 'prioridade_parto');
    // No modo de cards, o campo inutilizado some para liberar altura.
    expect(find.byType(TextField), findsNothing);
    await tapChoice(tester, 'Concluir seleção');
    expect(await StorageService().loadAnswers(), hasLength(5));
    await tapChoice(tester, 'Escrever minha resposta');
    expect(tester.widget<TextField>(find.byType(TextField).first).enabled, isTrue);
    await sendText(tester, 'Minha prioridade escrita sintética');
    final answers = await StorageService().loadAnswers();
    expect(answers.last.questionId, 'prioridade_parto');
    expect(answers.last.values, ['Minha prioridade escrita sintética']);
    // Com a interface em cards, a pergunta anterior sai de cena sem
    // apagar a resposta. Nao exigir a bolha de historico do chat legado.
    expect(find.text('Minha prioridade escrita sintética'), findsNothing);
    expect((await StorageService().loadAnswers()).last.values,
        ['Minha prioridade escrita sintética']);
  });

  testWidgets('explicit masculine treatment applies immediately and canonical values persist', (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await openChat(tester);
    await sendText(tester, 'Alex Sintetico');
    await tapChoice(tester, 'Ele/dele');
    expect(find.textContaining('se sinta acolhido'), findsOneWidget);
    expect((await StorageService().loadTreatmentPreferences())!.pronouns, 'Ele/dele');
    await chooseKnownDpp(tester);
    await sendText(tester, testDpp());
    for (final q in questions.skip(3).take(2)) {
      await tapChoice(tester, q.options.first);
    }
    await tapChoice(tester, 'Sentir-me seguro');
    await tapChoice(tester, 'Concluir seleção');
    expect((await StorageService().loadAnswers()).last.values, ['Sentir-me segura']);
  });

  testWidgets('blank input does not advance or persist an answer',
      (tester) async {
    await openChat(tester);
    await sendText(tester, '   ');
    expect(find.text('Etapa 1 de 31'), findsOneWidget);
    expect(await StorageService().loadAnswers(), isEmpty);
  });

  testWidgets(
      'rapid double submission answers once without skipping the next question',
      (tester) async {
    await openChat(tester);
    final choice = find.widgetWithText(InkWell, 'Prefiro não informar');
    await tester.scrollUntilVisible(choice, 250,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(choice);
    await tester.tap(choice);
    await advanceChat(tester);
    expect(find.text('Etapa 2 de 31'), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(1));
  });

  testWidgets(
      'manual UBS warning returns to free text without saving its placeholder',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await StorageService()
        .saveAnswers(syntheticAnswers(questions.take(3).toList()));
    await openChat(tester);
    final option = find.widgetWithText(InkWell, 'Outra UBS').last;
    await tester.scrollUntilVisible(option, 250,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(find.text('UBS fora da lista oficial'), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(3));
    await tester.tap(find.text('Entendi'));
    await advanceChat(tester);
    await sendText(tester, 'UBS Sintetica');
    expect(
        (await StorageService().loadAnswers()).last.values, ['UBS Sintetica']);
  });

  testWidgets(
      'leaving chat during a pending command does not use a disposed context',
      (tester) async {
    setViewport(tester, const Size(800, 1200));
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => const ChatScreen())),
                      child: const Text('Abrir')),
                ))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Abrir cadastro');
    await tester.tap(find.byIcon(Icons.send));
    await tester.tap(find.byIcon(Icons.arrow_back));
    await advanceChat(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Abrir'), findsOneWidget);
  });

  testWidgets(
      'choosing to describe a cultural preference waits for the description',
      (tester) async {
    final questions = await BirthPlanFlowService().loadQuestions();
    await StorageService()
        .saveAnswers(syntheticAnswers(questions.take(29).toList()));
    await openChat(tester);
    await tapChoice(tester, 'Sim, vou descrever');
    expect(find.text('Etapa 30 de 31'), findsOneWidget);
    expect(await StorageService().loadAnswers(), hasLength(29));
    expect(tester.widget<TextField>(find.byType(TextField).first).enabled, isTrue);
    await sendText(tester, 'Preferencia pessoal sintetica');
    final saved = await StorageService().loadAnswers();
    expect(
        saved
            .singleWhere((a) => a.questionId == 'preferencias_culturais')
            .values,
        ['Preferencia pessoal sintetica']);
    expect(find.text('Etapa 31 de 31'), findsOneWidget);
  });
}
