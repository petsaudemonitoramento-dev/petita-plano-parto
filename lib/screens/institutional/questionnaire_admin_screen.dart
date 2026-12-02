import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../../models/birth_plan_question.dart';
import '../../models/birth_plan_answer.dart';
import '../../models/questionnaire_snapshot.dart';
import '../../services/neon_api_client.dart';
import '../../services/pdf_service.dart';
import '../../services/institutional/plan_sync_controller.dart';

class QuestionnaireAdminScreen extends StatefulWidget {
  const QuestionnaireAdminScreen({super.key, required this.api});
  final NeonApiClient api;
  @override
  State<QuestionnaireAdminScreen> createState() => _QuestionnaireAdminScreenState();
}

class _QuestionnaireAdminScreenState extends State<QuestionnaireAdminScreen> {
  static const protectedIds = {'nome_gestante', 'dpp', 'semanas_gestacao', 'ubs_referencia', 'observacoes_finais'};
  static const coreIds = {'nome_gestante', 'dpp', 'semanas_gestacao', 'ubs_referencia'};
  final _checkedFormats = <BirthPlanPdfFormat>{};
  List<BirthPlanQuestion> _questions = [];
  List<Map<String, dynamic>> _history = [];
  int? _base, _draft;
  bool _busy = true, _dirty = false, _flowReviewed = false;
  String? _error;
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _busy = true; _error = null; });
    try {
      final profile = await widget.api.loadProfile();
      if (profile.length != 1 || profile.single['role'] != 'admin') throw const NeonApiException(403);
      final history = await widget.api.listQuestionnaireVersions();
      final published = history.firstWhere((row) => row['published'] == true);
      final version = published['version'] as int;
      final snapshot = QuestionnaireSnapshot.fromJson((await widget.api.getAdminQuestionnaire(version)).single);
      if (!mounted) return;
      setState(() {
        _history = history; _base = version; _questions = [...snapshot.questions]; _draft = null;
        _dirty = false; _checkedFormats.clear(); _flowReviewed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível abrir o questionário administrativo. Confira sua permissão ou conexão.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  void _changed() {
    _dirty = true; _draft = null; _checkedFormats.clear(); _flowReviewed = false;
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: Text(title), content: Text(message), actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmar')),
        ],
      )) == true;

  Future<void> _edit({int? index}) async {
    final existing = index == null ? null : _questions[index];
    final result = await Navigator.push<BirthPlanQuestion>(context, MaterialPageRoute(builder: (_) =>
      _QuestionEditor(question: existing, core: existing != null && coreIds.contains(existing.id),
        singleOnly: existing?.id == 'observacoes_finais')));
    if (!mounted || result == null) return;
    setState(() {
      if (index == null) {
        _questions.insert(_questions.length - 1, result);
      } else {
        _questions[index] = result;
      }
      _changed();
    });
  }

  void _move(int index, int by) {
    final target = index + by;
    if (index < 4 || target < 4 || index >= _questions.length - 1 || target >= _questions.length - 1) return;
    setState(() {
      final item = _questions.removeAt(index); _questions.insert(target, item); _changed();
    });
  }

  Future<void> _remove(int index) async {
    final question = _questions[index];
    if (protectedIds.contains(question.id)) return;
    if (!await _confirm('Remover pergunta?', 'A pergunta sairá apenas das próximas versões. Planos anteriores serão mantidos.')) return;
    if (!mounted) return;
    setState(() { _questions.removeAt(index); _changed(); });
  }

  Future<void> _saveDraft() async {
    if (_busy || _base == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final rows = await widget.api.saveQuestionnaireDraft(_base!, _questions.map((q) => q.toJson()).toList());
      final version = rows.single['version'] as int;
      final saved = QuestionnaireSnapshot.fromJson((await widget.api.getAdminQuestionnaire(version)).single);
      if (!mounted) return;
      setState(() {
        _draft = version; _questions = [...saved.questions]; _dirty = false;
        _checkedFormats.clear(); _flowReviewed = false;
      });
      _history = await widget.api.listQuestionnaireVersions();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rascunho registrado. Ainda não publicado.')));
    } catch (_) {
      if (mounted) setState(() => _error = 'Rascunho não salvo. Revise campos obrigatórios, alternativas repetidas e limites.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _openVersion(Map<String, dynamic> row) async {
    if (_dirty && !await _confirm('Descartar edição local?', 'As mudanças ainda não salvas serão descartadas.')) return;
    if (!mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      final version = row['version'] as int;
      final snapshot = QuestionnaireSnapshot.fromJson((await widget.api.getAdminQuestionnaire(version)).single);
      if (!mounted) return;
      setState(() {
        _questions = [...snapshot.questions];
        // Historical content is always copied as a NEW draft, never mutated.
        _changed();
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível abrir esta versão.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _previewFlow() async {
    final confirmed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) =>
      _QuestionnaireFlowPreview(questions: List.of(_questions))));
    if (mounted && confirmed == true && _draft != null) setState(() => _flowReviewed = true);
  }

  List<BirthPlanAnswer> _syntheticAnswers() => [
    for (final q in _questions)
      BirthPlanAnswer(questionId: q.id, values: switch(q.id) {
        'nome_gestante' => ['Pessoa fictícia'],
        'dpp' => ['01/08/2027'],
        'semanas_gestacao' => ['Estimativa ilustrativa'],
        'ubs_referencia' => ['UBS fictícia'],
        _ => q.options.isEmpty ? ['Resposta fictícia para conferência'] :
          q.multiple ? q.options.toList() : [q.options.first],
      }),
  ];

  Future<void> _previewPdf(BirthPlanPdfFormat format) async {
    if (_busy || _draft == null) return;
    setState(() { _busy = true; _error = null; });
    Uint8List? bytes;
    try {
      bytes = await PdfService().buildBirthPlanPdf(questions: _questions, answers: _syntheticAnswers(),
        format: format, questionnaireVersion: _draft, preview: true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível gerar a prévia. Revise a quantidade e o tamanho das perguntas.');
    } finally { if (mounted) setState(() => _busy = false); }
    if (!mounted || bytes == null) return;
    final data = bytes;
    final checked = await Navigator.push<bool>(context, MaterialPageRoute(builder: (ctx) => Scaffold(
      appBar: AppBar(title: const Text('Prévia do PDF')),
      body: Column(children: [
        Expanded(child: PdfPreview(build: (_) async => data, allowPrinting: false, allowSharing: false,
          canChangePageFormat: false, canChangeOrientation: false, canDebug: false)),
        SafeArea(child: Padding(padding: const EdgeInsets.all(12),
          child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Conferi esta prévia')))),
      ]),
    )));
    if (mounted && checked == true && _draft != null) setState(() => _checkedFormats.add(format));
  }

  Future<void> _publish() async {
    if (_busy || _draft == null || _base == null || !_flowReviewed || _checkedFormats.length != BirthPlanPdfFormat.values.length) return;
    if (!await _confirm('Publicar nova versão?', 'Confirme que o conteúdo foi revisado pela equipe responsável e que as duas prévias estão corretas. Novos planos receberão esta versão. Planos existentes não serão modificados.')) return;
    if (!mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.publishQuestionnaire(_draft!, _base!);
      if (!mounted) return;
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'Publicação não confirmada. Pode existir uma versão mais recente. Recarregue e revise antes de publicar.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Gerenciar Plano de Parto'), actions: [
      IconButton(tooltip: 'Recarregar', onPressed: _busy ? null : () async {
        if (!_dirty || await _confirm('Recarregar?', 'Alterações locais não salvas serão descartadas.')) await _load();
      }, icon: const Icon(Icons.refresh)),
    ]),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(14), children: [
      if (_busy) const LinearProgressIndicator(),
      if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      if (_base != null) ...[
        Text('Versão publicada: $_base • ${_questions.length} perguntas', style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(_draft == null ? (_dirty ? 'Alterações locais não salvas' : 'Editando cópia da versão publicada') : 'Rascunho $_draft — não publicado'),
        const Text('As mudanças não atingem planos já iniciados. Os campos de identificação e datas têm proteção especial.'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: _busy || _questions.length >= 60 ? null : () => _edit(), icon: const Icon(Icons.add), label: const Text('Adicionar pergunta')),
          FilledButton(onPressed: _busy ? null : _saveDraft, child: const Text('Salvar rascunho')),
          OutlinedButton.icon(onPressed: _busy || _draft == null ? null : _previewFlow, icon: Icon(_flowReviewed ? Icons.check : Icons.chat_outlined), label: const Text('Simular conversa')),
          for (final format in BirthPlanPdfFormat.values)
            OutlinedButton.icon(onPressed: _busy || _draft == null ? null : () => _previewPdf(format),
              icon: Icon(_checkedFormats.contains(format) ? Icons.check : Icons.picture_as_pdf_outlined),
              label: Text(format == BirthPlanPdfFormat.declaracao ? 'Prévia declaração' : 'Prévia visual')),
          FilledButton.icon(onPressed: _busy || _draft == null || !_flowReviewed || _checkedFormats.length != BirthPlanPdfFormat.values.length ? null : _publish,
            icon: const Icon(Icons.publish), label: const Text('Publicar versão')),
        ]),
        const Divider(),
        for (var i = 0; i < _questions.length; i++) Card(child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${i + 1}. ${_questions[i].section}', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(_questions[i].question),
            Text('${_questions[i].options.length} alternativas • ${_questions[i].multiple ? 'Múltipla escolha' : 'Resposta única ou escrita'}'),
            Wrap(spacing: 4, children: [
              IconButton(tooltip: 'Editar pergunta', onPressed: _busy ? null : () => _edit(index: i), icon: const Icon(Icons.edit_outlined)),
              if (!protectedIds.contains(_questions[i].id)) ...[
                IconButton(tooltip: 'Mover para cima', onPressed: _busy || i <= 4 ? null : () => _move(i,-1), icon: const Icon(Icons.arrow_upward)),
                IconButton(tooltip: 'Mover para baixo', onPressed: _busy || i >= _questions.length - 2 ? null : () => _move(i,1), icon: const Icon(Icons.arrow_downward)),
                IconButton(tooltip: 'Remover pergunta', onPressed: _busy ? null : () => _remove(i), icon: const Icon(Icons.delete_outline)),
              ] else const Chip(label: Text('Protegida')),
            ]),
          ]),
        )),
        const Divider(),
        const Text('Histórico de versões', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        for (final row in _history) Card(child: ListTile(
          title: Text('Versão ${row['version']} • ${row['published'] == true ? 'Publicada' : 'Rascunho'}'),
          subtitle: Text('${row['created_at'] ?? ''}'),
          trailing: const Icon(Icons.content_copy),
          onTap: _busy ? null : () => _openVersion(row),
        )),
      ],
    ])),
  );
}

class _QuestionEditor extends StatefulWidget {
  const _QuestionEditor({this.question, required this.core, required this.singleOnly});
  final BirthPlanQuestion? question;
  final bool core, singleOnly;
  @override
  State<_QuestionEditor> createState() => _QuestionEditorState();
}

class _QuestionEditorState extends State<_QuestionEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _section, _question, _title, _options, _explanation;
  late bool _multiple, _allowOther;
  @override
  void initState() {
    super.initState();
    final q = widget.question;
    _section = TextEditingController(text: q?.section ?? '');
    _question = TextEditingController(text: q?.question ?? '');
    _title = TextEditingController(text: q?.reportTitle ?? '');
    _options = TextEditingController(text: q?.options.join('\n') ?? '');
    _explanation = TextEditingController(text: q?.explanation ?? '');
    _multiple = q?.multiple ?? false; _allowOther = q?.allowOther ?? false;
  }
  @override
  void dispose() {
    for (final c in [_section,_question,_title,_options,_explanation]) { c.dispose(); }
    super.dispose();
  }
  String? _required(String? value) => value == null || value.trim().isEmpty ? 'Preencha este campo.' : null;
  void _save() {
    if (!_form.currentState!.validate()) return;
    final options = _options.text.split('\n').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
    if (options.length > 30 || options.toSet().length != options.length || options.any((v) => v.length > 500) || (_multiple && options.length < 2)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Revise alternativas: sem repetições, até 30 e pelo menos duas para múltipla seleção.')));
      return;
    }
    Navigator.pop(context, BirthPlanQuestion(
      id: widget.question?.id ?? 'q_${newOperationId().replaceAll('-', '')}',
      section: _section.text.trim(), question: _question.text.trim(), options: options,
      multiple: _multiple, allowOther: _allowOther,
      reportTitle: _title.text.trim(), explanation: _explanation.text.trim(),
    ));
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(widget.question == null ? 'Nova pergunta' : 'Editar pergunta')),
    body: SafeArea(child: Form(key: _form, child: ListView(padding: const EdgeInsets.all(16), children: [
      if (widget.core) const Text('Campo protegido: suas alternativas e tipo são fixos.'),
      TextFormField(controller: _section, maxLength: 100, validator: _required, decoration: const InputDecoration(labelText: 'Seção')),
      TextFormField(controller: _question, maxLength: 600, maxLines: 3, readOnly: widget.question?.id == 'dpp', validator: _required, decoration: const InputDecoration(labelText: 'Pergunta')),
      TextFormField(controller: _title, maxLength: 150, validator: _required, readOnly: widget.core, decoration: const InputDecoration(labelText: 'Título no relatório')),
      SwitchListTile(title: const Text('Permitir múltipla seleção'), value: _multiple, onChanged: widget.core || widget.singleOnly ? null : (v) => setState(() => _multiple = v)),
      SwitchListTile(title: const Text('Permitir marcador de outra preferência'), value: _allowOther, onChanged: widget.core ? null : (v) => setState(() => _allowOther = v)),
      TextFormField(controller: _options, maxLines: 8, readOnly: widget.core, decoration: const InputDecoration(labelText: 'Alternativas (uma por linha)', helperText: 'Sem alternativas: resposta escrita.')),
      TextFormField(controller: _explanation, maxLines: 8, maxLength: 4000, decoration: const InputDecoration(labelText: 'Quero entender melhor', helperText: 'Deixe vazio para não exibir esta explicação.')),
      const SizedBox(height: 12),
      FilledButton(onPressed: _save, child: const Text('Aplicar ao rascunho')),
    ]))));
}

class _QuestionnaireFlowPreview extends StatefulWidget {
  const _QuestionnaireFlowPreview({required this.questions});
  final List<BirthPlanQuestion> questions;
  @override
  State<_QuestionnaireFlowPreview> createState() => _QuestionnaireFlowPreviewState();
}

class _QuestionnaireFlowPreviewState extends State<_QuestionnaireFlowPreview> {
  int _index = 0;
  bool _showExplanation = false;
  @override
  Widget build(BuildContext context) {
    final q = widget.questions[_index];
    return Scaffold(appBar: AppBar(title: const Text('Simulação do questionário')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Prévia editorial. Nenhum dado será salvo.'),
        Text('Etapa ${_index + 1} de ${widget.questions.length}'),
        const SizedBox(height: 8),
        Text(q.section, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(q.question, style: Theme.of(context).textTheme.titleLarge),
        if (q.options.isEmpty) const Text('Campo de resposta escrita'),
        for (final option in q.options) ListTile(leading: Icon(q.multiple ? Icons.check_box_outline_blank : Icons.radio_button_unchecked), title: Text(option)),
        if (q.explanation?.isNotEmpty == true) TextButton(onPressed: () => setState(() => _showExplanation = !_showExplanation), child: const Text('Quero entender melhor')),
        if (_showExplanation) Text(q.explanation ?? ''),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(onPressed: _index == 0 ? null : () => setState(() { _index--; _showExplanation = false; }), child: const Text('Anterior')),
          FilledButton(onPressed: () {
            if (_index == widget.questions.length - 1) { Navigator.pop(context, true); }
            else { setState(() { _index++; _showExplanation = false; }); }
          }, child: Text(_index == widget.questions.length - 1 ? 'Conferi a simulação' : 'Próxima')),
        ]),
      ])));
  }
}
