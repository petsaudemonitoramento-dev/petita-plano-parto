import '../../config/app_routes.dart';
import '../../widgets/local_persistence_feedback.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../../config/app_theme.dart';
import '../../models/birth_plan_answer.dart';
import '../../models/birth_plan_question.dart';
import '../../models/treatment_preferences.dart';
import '../../services/birth_plan_flow_service.dart';
import '../../services/pdf_service.dart';
import '../../services/storage_service.dart';
import '../../services/gestational_age_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/section_card.dart';

class BirthPlanSummaryScreen extends StatefulWidget {
  const BirthPlanSummaryScreen({super.key});

  @override
  State<BirthPlanSummaryScreen> createState() => _BirthPlanSummaryScreenState();
}

class _BirthPlanSummaryScreenState extends State<BirthPlanSummaryScreen> {
  final _storage = StorageService();
  List<BirthPlanQuestion> _questions = [];
  List<BirthPlanAnswer> _answers = [];
  TreatmentPreferences? _treatment;
  bool _loading = true;
  int? _questionnaireVersion;
  bool _generatingPdf = false;
  bool _editingAnswer = false;
  final _consultationNotesController = TextEditingController();
  Set<String> _pendingForConsultation = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final questions = await BirthPlanFlowService().loadQuestions();
    final answers = await _storage.loadAnswers();
    final snapshot = await _storage.loadQuestionnaireSnapshot();
    final treatment = await _storage.loadTreatmentPreferences();
    final pending = await _storage.loadConsultationPending();
    final notes = await _storage.loadConsultationNotes();
    if (mounted) {
      setState(() {
        _questions = questions;
        _questionnaireVersion = snapshot?.version;
        _answers = answers;
        _treatment = treatment;
        _pendingForConsultation = pending;
        _consultationNotesController.text = notes;
        _loading = false;
      });
    }
  }

  Future<void> _generatePdf(BirthPlanPdfFormat format) async {
    if (_answers.isEmpty || _generatingPdf) return;
    setState(() => _generatingPdf = true);
    // Deixe o indicador visivel antes da etapa intensiva de criacao do PDF.
    await WidgetsBinding.instance.endOfFrame;
    try {
      final bytes = await PdfService().buildBirthPlanPdf(
        questions: _questions,
        answers: _answers,
        format: format,
        treatment: _treatment,
        questionnaireVersion: _questionnaireVersion,
      );
      if (!mounted) return;
      final filename = format == BirthPlanPdfFormat.resumoVisual
          ? 'plano_de_parto_resumo_pet_saude.pdf'
          : 'plano_de_parto_declaracao_pet_saude.pdf';
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } on BirthPlanPdfTooLongException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível preparar o PDF. Suas respostas continuam salvas.')),
      );
    } finally {
      if (mounted) setState(() => _generatingPdf = false);
    }
  }
 


  @override
  void dispose() {
    _consultationNotesController.dispose();
    super.dispose();
  }

  Future<void> _answerDeferredQuestion(BirthPlanQuestion question) => _editAnswer(question, deferred: true);

  Future<void> _editAnswer(BirthPlanQuestion question, {bool deferred = false}) async {
    if (_editingAnswer || _generatingPdf) return;
    if (question.id == 'semanas_gestacao' && _answers.any((a) => a.questionId == question.id && a.values.any((v) => v.contains('(estimativa em ')))) {
      final dpp = _questions.firstWhere((q) => q.id == 'dpp');
      await _editAnswer(dpp);
      return;
    }
    setState(() => _editingAnswer = true);
    final previous = _answers.where((a) => a.questionId == question.id).expand((a) => a.values).toList();
    final selected = previous.where(question.options.contains).toSet();
    final custom = previous.where((v) => !question.options.contains(v)).toList();
    final initialText = custom.join('\n');
    final freeText = TextEditingController(text: initialText);
    final isDate = question.id == 'dpp';
    var knownDpp = true;
    var saving = false;
    DialogRoute<List<String>>? editorRoute;
    try {
      final route = editorRoute = DialogRoute<List<String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(builder: (ctx, refresh) {
          final typed = freeText.text.trim();
          final date = !isDate ? null : knownDpp
              ? GestationalAgeService.normalizeDpp(typed)
              : GestationalAgeService.dppFromDum(typed);
          final canSave = isDate ? date != null : typed.isNotEmpty || selected.isNotEmpty;
          return AlertDialog(
            title: Text(deferred ? 'Responder com a profissional' : 'Editar resposta'),
            content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(question.question, style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                if (isDate) ...[
                  const Text('A data salva no plano é a DPP. Você pode corrigi-la diretamente ou recalcular pela DUM.'),
                  SwitchListTile.adaptive(contentPadding: EdgeInsets.zero, title: const Text('Calcular pela última menstruação'),
                    value: !knownDpp, onChanged: (value) => refresh(() {
                      knownDpp = !value;
                      freeText.text = knownDpp ? initialText : '';
                    })),
                ] else ...question.options.where((option) => !question.allowOther || !{'Outro', 'Outra UBS', 'Outra preferência', 'Outra posição', 'Sim, vou descrever'}.contains(option)).map((option) => CheckboxListTile(
                  title: Text(option),
                  value: selected.contains(option),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (value) => refresh(() {
                    if (!question.multiple) {
                      selected.clear();
                      freeText.clear();
                    }
                    if (value == true) { selected.add(option); } else { selected.remove(option); }
                  }),
                )),
                const SizedBox(height: 12),
                TextField(
                  controller: freeText,
                  maxLines: isDate ? 1 : 3,
                  maxLength: isDate ? 10 : question.id == 'observacoes_finais' ? 1500 : 500,
                  keyboardType: isDate ? TextInputType.datetime : TextInputType.multiline,
                  onChanged: (_) => refresh(() { if (!question.multiple && !isDate && freeText.text.trim().isNotEmpty) selected.clear(); }),
                  decoration: InputDecoration(
                    labelText: isDate ? (knownDpp ? 'DPP (DD/MM/AAAA)' : 'DUM (DD/MM/AAAA)') : question.id == 'observacoes_finais' ? 'Minhas observações' : 'Minha resposta escrita',
                    hintText: isDate ? 'DD/MM/AAAA' : 'Escreva com suas próprias palavras',
                    errorText: isDate && typed.isNotEmpty && date == null ? 'Confira a data informada.' : null,
                  ),
                ),
                if (isDate && date != null) ...[
                  Text('DPP: $date', style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text(GestationalAgeService.estimate(date) ?? 'Não foi possível estimar a idade gestacional. Revise as semanas com a equipe de pré-natal.'),
                  const Text('A previsão é uma estimativa. Confirme com sua equipe de pré-natal.'),
                ],
                if (question.id == 'ubs_referencia')
                  const Text('Alterar a UBS no plano não altera o vínculo institucional para envio de dúvidas.'),
              ],
            ))),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancelar')),
              FilledButton(
                onPressed: canSave && !saving ? () async {
                  final current = freeText.text.trim();
                  final values = isDate ? [current] : <String>[
                    ...selected,
                    if (current.isNotEmpty) ...(current == initialText.trim() ? custom : [current]),
                  ];
                  if (values.isEmpty) return;
                  refresh(() => saving = true);
                  try {
                    final ok = await confirmLocalChange(ctx, () async {
                      await _storage.saveConsultationNotes(_consultationNotesController.text);
                      if (isDate) {
                        await _storage.savePlanDueDate(values.single, fromDum: !knownDpp);
                      } else {
                        await _storage.savePlanAnswer(question.id, values);
                      }
                    });
                    if (!ctx.mounted) return;
                    if (ok) { Navigator.pop(ctx, values); }
                    else { refresh(() => saving = false); }
                  } catch (_) {
                    if (!ctx.mounted) return;
                    showLocalPersistenceError(ctx);
                    refresh(() => saving = false);
                  }
                } : null,
                child: const Text('Salvar minha escolha'),
              ),
            ],
          );
        }),
      );
      final result = await Navigator.of(context, rootNavigator: true).push(route);
      if (!mounted || result == null || result.isEmpty) return;
      await _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Resposta atualizada no plano.')));
    } finally {
      // Persistence starts on confirmation; dispose only after the overlay
      // and its closing transition have released the text field.
      await editorRoute?.completed;
      freeText.dispose();
      if (mounted) setState(() => _editingAnswer = false);
    }
  }

  Future<void> _saveConsultationNotes() async {
    if (!await confirmLocalChange(context, () => _storage.saveConsultationNotes(_consultationNotesController.text))) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Dúvidas para a consulta salvas neste aparelho.')),
    );
  }

  Future<void> _shareConsultationGuide() async {
    if (_generatingPdf) return;
    // Salva o que estiver digitado antes de montar o roteiro.
    if (!await confirmLocalChange(context, () => _storage.saveConsultationNotes(_consultationNotesController.text))) return;
    if (!mounted) return;
    setState(() => _generatingPdf = true);
    await WidgetsBinding.instance.endOfFrame;
    try {
      final bytes = await PdfService().buildConsultationGuidePdf(
        questions: _questions,
        pendingQuestionIds: _pendingForConsultation,
        notes: _consultationNotesController.text,
      );
      if (!mounted) return;
      setState(() => _generatingPdf = false);
      await Printing.sharePdf(bytes: bytes, filename: 'petita_assuntos_para_consulta.pdf');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível preparar o roteiro. Suas dúvidas permanecem salvas.')),
      );
    } finally {
      if (mounted) setState(() => _generatingPdf = false);
    }
  }

  Future<void> _editTreatment() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Como prefere ser tratada ou tratado?'),
        children: [
          for (final value in [
            'Ela/dela', 'Ele/dele', 'Elu/delu',
            'Prefiro que usem meu nome', 'Quero escrever outra forma',
            'Prefiro não informar',
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, value),
              child: Text(value),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    var selection = choice == 'Prefiro não informar' ? '' : choice;
    if (choice == 'Quero escrever outra forma') {
      final field = TextEditingController(text: _treatment?.pronouns ?? '');
      try {
        final text = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Escreva sua preferência de tratamento'),
            content: TextField(
              controller: field,
              autofocus: true,
              maxLength: 120,
              decoration: const InputDecoration(hintText: 'Como você gostaria de ser chamada ou chamado?'),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(ctx, field.text.trim()), child: const Text('Salvar')),
            ],
          ),
        );
        if (text == null || text.trim().isEmpty) return;
        selection = text.trim();
      } finally {
        field.dispose();
      }
    }
    if (!await confirmLocalChange(context, () => _storage.saveTreatmentPreferences(
      TreatmentPreferences(pronouns: selection),
    ))) return;
    await _load();
  }

  Future<void> _setIncludeInPdf(bool value) async {
    final preference = _treatment;
    if (preference == null || !preference.hasPronouns) return;
    if (!await confirmLocalChange(context, () => _storage.saveTreatmentPreferences(
      preference.copyWith(includeInPdf: value),
    ))) return;
    await _load();
  }

  Future<void> _syncOnline() async {
    final proceed=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Sincronizar dados com o serviço online?'),
      content:const Text('A conta institucional exige verificação e consentimento específico antes do envio. Você pode manter seu plano apenas neste dispositivo.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Manter só neste dispositivo')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Abrir conta institucional'))]));
    if(proceed!=true || !mounted)return;
    await Navigator.pushNamed(context, AppRoutes.institutional);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final answerMap = {for (final a in _answers) a.questionId: a.values.join(', ')};
    final savedDpp = answerMap['dpp'];
    final dppNeedsReview = savedDpp != null && GestationalAgeService.estimate(savedDpp) == null;
    final resumoDados = [
      answerMap['nome_gestante'] ?? 'Nome não informado',
      answerMap['ubs_referencia'] ?? 'UBS não informada',
      'DPP ${savedDpp ?? 'não informada'}${dppNeedsReview ? ' (conferir)' : ''}',
    ].join(' • ');
    return Scaffold(
      appBar: AppBar(title: const Text('Meu Plano de Parto')),
      body: Stack(children: [SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Plano de Parto PET Saúde', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: AppColors.petDarkBlue)),
              if (_questionnaireVersion != null) Text('Questionário v$_questionnaireVersion', style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              const Text('Resumo das preferências registradas pela gestante durante a conversa com a Petita.'),
              const SizedBox(height: 8),
              Text(resumoDados, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (dppNeedsReview) ...[
                const SizedBox(height: 8),
                const Text('Confira a data provável do parto salva. Não foi possível estimar a idade gestacional com essa data. Se você informou a última menstruação (DUM), recalcule a DPP antes de compartilhar o plano.'),
                TextButton.icon(onPressed: _editingAnswer ? null : () => _editAnswer(_questions.firstWhere((q) => q.id == 'dpp')), icon: const Icon(Icons.calendar_month_outlined), label: const Text('Conferir DPP')),
              ],
              const SizedBox(height: 8),
              const Text('As informações principais são mantidas offline no aparelho para não prejudicar a gestante sem internet.'),
              const SizedBox(height: 8),
              const Text('Escolha entre a declaração em texto corrido, com espaço para assinaturas, e o resumo visual por tópicos. Ambos incluem as logos da UFCG e do PET Saúde. Revise suas respostas antes de compartilhar.'),
            ])),
            if (_answers.isNotEmpty)
              SectionCard(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Como deseja ser chamada ou chamado?',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.petDarkBlue)),
                  const SizedBox(height: 8),
                  Text(_treatment?.hasPronouns == true
                    ? _treatment!.pronouns
                    : 'Não informado (opcional)'),
                  TextButton.icon(
                    onPressed: _editTreatment,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Alterar minha preferência de tratamento'),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Incluir minha preferência de tratamento nos PDFs'),
                    subtitle: const Text('Opcional. A equipe só verá essa informação no documento se você autorizar.'),
                    value: (_treatment?.hasPronouns ?? false) && (_treatment?.includeInPdf ?? false),
                    onChanged: (_treatment?.hasPronouns ?? false) ? _setIncludeInPdf : null,
                  ),
                ],
              )),
            if (_answers.isEmpty)
              SectionCard(child: Column(children: [
                Image.asset('assets/images/petita.png', height: 150),
                const SizedBox(height: 10),
                const Text('Você ainda não construiu seu plano. Volte ao chat e toque em "Montar meu plano".', textAlign: TextAlign.center),
              ])),
            ..._questions.where((q) => answerMap.containsKey(q.id)).map((q) => SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(q.section, style: const TextStyle(color: AppColors.primaryPink, fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 5),
              Text(q.id == 'dpp' ? 'Data provável do parto (DPP)' : q.id == 'semanas_gestacao' ? 'Idade gestacional' : (q.reportTitle ?? q.question), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(answerMap[q.id] ?? 'Não informado', key: ValueKey('saved_answer_${q.id}'), style: const TextStyle(color: AppColors.textPrimary)),
              if (q.id == 'dpp' && dppNeedsReview)
                const Padding(padding: EdgeInsets.only(top: 6), child: Text('Data a conferir. Se esta foi a DUM, use Editar resposta e escolha calcular pela última menstruação.')),
              TextButton.icon(key: ValueKey('edit_answer_${q.id}'), onPressed: _editingAnswer ? null : () => _editAnswer(q), icon: const Icon(Icons.edit_outlined, size: 18), label: Text(q.id == 'semanas_gestacao' && (answerMap[q.id]?.contains('(estimativa em ') ?? false) ? 'Alterar DPP para recalcular' : 'Editar resposta')),
            ]))),

            if (answerMap.containsKey('dpp') && !answerMap.containsKey('semanas_gestacao') && !_pendingForConsultation.contains('semanas_gestacao'))
              SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Idade gestacional não estimada', style: TextStyle(fontWeight: FontWeight.bold)),
                const Text('Confirme as semanas com a equipe de pré-natal e registre a informação quando souber.'),
                TextButton.icon(onPressed: _editingAnswer ? null : () => _editAnswer(_questions.firstWhere((q) => q.id == 'semanas_gestacao')), icon: const Icon(Icons.edit_outlined), label: const Text('Informar semanas de gestação')),
              ])),
            SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Para conversar no pré-natal',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.petDarkBlue)),
              const SizedBox(height: 6),
              const Text('Estas questões não foram respondidas e não serão registradas como preferências no Plano de Parto. Você pode retomá-las junto da profissional.'),
              if (_pendingForConsultation.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Nenhuma pergunta foi deixada em aberto para consulta.'),
                ),
              ..._questions.where((q) => _pendingForConsultation.contains(q.id)).map((q) =>
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(q.section, style: const TextStyle(color: AppColors.primaryPink, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        Text(q.question, style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () => _answerDeferredQuestion(q),
                          icon: const Icon(Icons.edit_note),
                          label: const Text('Responder com a profissional'),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const Text('Outras dúvidas que quero levar à consulta',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              TextField(
                controller: _consultationNotesController,
                maxLines: 4,
                maxLength: 1500,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'Escreva aqui. Este texto ficará apenas no seu aparelho.',
                ),
              ),
              const SizedBox(height: 6),
              AppButton(label: 'Salvar minhas dúvidas', icon: Icons.save_outlined,
                  onPressed: _saveConsultationNotes, outlined: true),
              const SizedBox(height: 10),
              AppButton(label: 'Gerar roteiro da próxima consulta', icon: Icons.picture_as_pdf_outlined,
                  outlined: true, onPressed: _shareConsultationGuide),
            ])),
            const SizedBox(height: 10),
            if (_answers.isNotEmpty)
              AppButton(label: 'Gerar PDF — declaração para assinatura', icon: Icons.picture_as_pdf, onPressed: () => _generatePdf(BirthPlanPdfFormat.declaracao)),
            const SizedBox(height: 10),
            if (_answers.isNotEmpty)
              AppButton(label: 'Gerar PDF — resumo visual e registro completo', icon: Icons.description_outlined, outlined: true, onPressed: () => _generatePdf(BirthPlanPdfFormat.resumoVisual)),
            const SizedBox(height: 10),
            if (_answers.isNotEmpty)
              AppButton(label: 'Sincronizar plano online', icon: Icons.cloud_upload_outlined, outlined: true, onPressed: _syncOnline),
            const SizedBox(height: 10),
            AppButton(label: 'Limpar plano local', outlined: true, icon: Icons.delete_outline, onPressed: () async { if (!await confirmLocalChange(context, () => _storage.clearAnswers())) return; await _load(); }),
          ]),
        ),
      ),
      if (_generatingPdf)
        Positioned.fill(
          child: AbsorbPointer(
            child: Container(
              color: Colors.white.withAlpha(235),
              child: const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(),
                SizedBox(height: 20),
                Text('Preparando seu Plano de Parto...',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: AppColors.petDarkBlue)),
                SizedBox(height: 8),
                Text('Suas respostas estão salvas. Não precisa tocar novamente.',
                    textAlign: TextAlign.center),
              ])),
            ),
          ),
        ),
      ]),
    );
  }
}
