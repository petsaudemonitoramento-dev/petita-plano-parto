import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:plano_parto_pet_saude/models/user_profile.dart';
import 'package:plano_parto_pet_saude/models/birth_plan_answer.dart';
import 'package:plano_parto_pet_saude/screens/profile/patient_account_screen.dart';
import 'package:plano_parto_pet_saude/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> waitForLocalData(WidgetTester tester) async {
    for (var i = 0; i < 120; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        await tester.pump();
        return;
      }
    }
    fail('A área de contas não concluiu a leitura local.');
  }

  testWidgets('guest can open local account area without a remote session', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PatientAccountScreen()));
    await waitForLocalData(tester);
    expect(find.text('Você pode usar a Petita sem conta'), findsOneWidget);
    expect(find.text('Seu plano funciona sem internet'), findsOneWidget);
    expect(find.text('Começar meu plano'), findsOneWidget);
    expect(find.textContaining('0 de '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('existing profile and answers survive reopening account area offline', (tester) async {
    final storage = StorageService();
    await storage.saveProfile(UserProfile(id: 'local-fixture', name: 'Pessoa fictícia',
      email: 'fixture@example.invalid', role: 'patient', createdAt: DateTime(2026)));
    await storage.saveAnswers([BirthPlanAnswer(questionId: 'nome_gestante', values: ['Pessoa fictícia'])]);
    for (var i = 0; i < 2; i++) {
      await tester.pumpWidget(const MaterialApp(home: PatientAccountScreen()));
      await waitForLocalData(tester);
      expect(find.text('Pessoa fictícia'), findsOneWidget);
      expect(find.text('Perfil salvo neste dispositivo'), findsOneWidget);
      expect(find.textContaining('1 de '), findsOneWidget);
      expect((await storage.loadAnswers()).length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
