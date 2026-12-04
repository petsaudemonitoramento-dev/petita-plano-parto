import '../../widgets/local_persistence_feedback.dart';
import '../../widgets/petita_appearance.dart';
import '../../widgets/petita_animated_mascot.dart';
import '../../widgets/account_header_menu.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import '../../config/app_routes.dart';
import '../../config/app_theme.dart';
import '../../models/birth_plan_answer.dart';
import '../../models/birth_plan_question.dart';
import '../../models/chat_message.dart';
import '../../models/treatment_preferences.dart';
import '../../services/birth_plan_flow_service.dart';
import '../../services/gestational_age_service.dart';
import '../../services/birth_plan_explanations.dart';
import '../../services/chatbot_service.dart';
import '../../services/faq_search_service.dart';
import '../../services/storage_service.dart';
import '../../services/institutional/question_service.dart';
import '../../services/institutional/runtime.dart';
import '../../services/institutional/institutional_auth.dart';

enum _PlanStartChoice { resume, restart, summary }

enum _PlanAnimationScene { welcome, dueDate, observations, completion }

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _cardScrollController = ScrollController();
  final _inputFocusNode = FocusNode();
  final _storage = StorageService();
  final _online = InstitutionalQuestionService();
  late final ChatbotService _chatbot;
  late final InstitutionalAuth? _auth;
  TreatmentPreferences? _treatment;
  String? _treatmentAcknowledgement;
  String get _conversationScope => _auth?.signedIn == true ? 'account:${_auth!.subject}' : 'guest';
  TreatmentPreferences? get _currentTreatment => _treatment?.conversationScope == _conversationScope ? _treatment : null;
  void _onAuthChanged() {
    if (!mounted) return;
    setState(() {
      if (_treatment?.conversationScope != _conversationScope) {
        _treatment = null;
        _treatmentAcknowledgement = null;
      }
    });
  }

  String _address({required String neutral, required String feminine, required String masculine, required String inclusive}) =>
      _currentTreatment?.address(neutral: neutral, feminine: feminine, masculine: masculine, inclusive: inclusive) ?? neutral;

  // Keep canonical question identifiers and answer values unchanged.
  // Only the wording shown/read to the person is adapted.
  String _displayWording(String value) {
    final choices = <String, List<String>>{
      'Dados da gestante': ['Seus dados', 'Seus dados', 'Seus dados', 'Seus dados'],
      'Sentir-me segura': ['Sentir segurança', 'Sentir-me segura', 'Sentir-me seguro', 'Sentir-me segure'],
      'permanecer acompanhada durante': ['ter companhia durante', 'permanecer acompanhada durante', 'permanecer acompanhado durante', 'ter companhia durante'],
      'ficar sozinha em alguns momentos': ['ficar sem companhia em alguns momentos', 'ficar sozinha em alguns momentos', 'ficar sozinho em alguns momentos', 'ficar sem companhia em alguns momentos'],
      'Sentada': ['Posição sentada', 'Sentada', 'Sentado', 'Posição sentada'],
      'Deitada de lado': ['Posição lateral', 'Deitada de lado', 'Deitado de lado', 'Posição lateral'],
      'Semi-sentada': ['Posição semissentada', 'Semi-sentada', 'Semi-sentado', 'Posição semissentada'],
      'Deitada de costas': ['Posição de costas', 'Deitada de costas', 'Deitado de costas', 'Posição de costas'],
      'Você deseja ser informada antes': ['Você deseja receber informações antes', 'Você deseja ser informada antes', 'Você deseja ser informado antes', 'Você deseja receber informações antes'],
      'desejo ser informada antes': ['desejo receber informações antes', 'desejo ser informada antes', 'desejo ser informado antes', 'desejo receber informações antes'],
      'Ser informada': ['Receber informações', 'Ser informada', 'Ser informado', 'Receber informações'],
      'Quando mãe e bebê estão bem': ['Quando você e o bebê estão bem', 'Quando você e o bebê estão bem', 'Quando você e o bebê estão bem', 'Quando você e o bebê estão bem'],
    };
    for (final entry in choices.entries) {
      value = value.replaceAll(entry.key, _address(neutral: entry.value[0], feminine: entry.value[1], masculine: entry.value[2], inclusive: entry.value[3]));
    }
    return value;
  }

  Future<void> _loadTreatment() async {
    final scope = _conversationScope;
    final value = await _storage.loadTreatmentPreferences();
    if (!mounted || scope != _conversationScope) return;
    _treatment = value?.conversationScope == scope ? value : null;
  }

  List<ChatMessage> _messages = [];
  List<BirthPlanQuestion> _questions = [];
  List<BirthPlanAnswer> _answers = [];
  int _currentQuestion = -1;
  bool _loading = true;
  bool _showFirstIntro = false;
  bool _showDueIntro = false;
  bool _firstIntroPlayed = false;
  bool _observationIntroPlayed = false;
  bool _showObservationIntro = false;
  bool _showCompletionIntro = false;
  bool _completionPlayed = false;
  final _visitedQuestions = <String>{};
  Set<String> _deferredQuestions = {};
  bool _revisiting = false;
  String _initialDraft = '';
  Set<String> _initialSelections = {};
  bool _initialKnownDpp = false;
  List<String> _savedValues = [];
  bool get _draftChanged => _controller.text != _initialDraft ||
      !setEquals(_multiSelection, _initialSelections) ||
      (_isDppInput && (_useKnownDpp != _initialKnownDpp || _calculatedDpp != null));
  bool get _canMove => !_answering && !_petitaSearching && !_sceneVisible && !_awaitingPronouns;
  bool get _currentDeferred => _currentQuestion >= 0 && _currentQuestion < _questions.length && _deferredQuestions.contains(_questions[_currentQuestion].id);
  bool get _sceneVisible => _showFirstIntro || _showDueIntro || _showObservationIntro || _showCompletionIntro;
  bool _answering = false;
  bool _confirmingSelection = false;
  bool _textInputEnabled = true;
  bool _awaitingPronouns = false;
  bool _pronounCustomInput = false;
  bool _petitaSearching = false;
  bool _showCardExplanation = false;
  bool _writingModeSelected = false;
  String? _cardFeedback;
  String? _dppError;
  bool _useKnownDpp = false;
  String? _calculatedDpp;
  String? _enteredDum;
  String get _dateQuestion => _useKnownDpp
      ? 'Qual é a Data Provável do Parto (DPP) informada no seu pré-natal?'
      : 'Você se lembra do primeiro dia da sua última menstruação (DUM)?';
  String _dueDateMessage(String date) =>
      'Que momento especial! 💜 Pela data da sua última menstruação, a previsão para a chegada do seu bebê é $date. Essa é uma estimativa; confirme a data com a equipe de pré-natal.';
  void _changeDateMode(bool knownDpp) {
    if (_answering || _petitaSearching) return;
    _controller.clear();
    setState(() {
      _useKnownDpp = knownDpp;
      _showDueIntro = false;
      _calculatedDpp = null;
      _enteredDum = null;
      _dppError = null;
      _textInputEnabled = true;
      _writingModeSelected = true;
    });
    _resetCardScrollToTop();
  }
  Future<void> _confirmCalculatedDpp() async {
    final due = _calculatedDpp;
    final dum = _enteredDum;
    if (due == null || dum == null || !_isDppInput || _answering || _petitaSearching || _sceneVisible) return;
    // Persist through the source-aware date path, not the raw text-answer path.
    await _answerCurrentQuestion([due], dumSource: dum);
  }
  bool get _isDppInput => !_awaitingPronouns && _currentQuestion >= 0 &&
      _currentQuestion < _questions.length && _questions[_currentQuestion].id == 'dpp';
  final FlutterTts _tts = FlutterTts();
  bool _readingVoice = false;
  int _typingDots = 1;
  Timer? _typingTimer;
  _QuestionDialogResult? _pendingUbsQuestion;
  final Set<String> _multiSelection = <String>{};

  @override
  void initState() {
    super.initState();
    _chatbot = ChatbotService(FaqSearchService());
    _auth = InstitutionalRuntime.instance?.auth;
    _auth?.addListener(_onAuthChanged);
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _readingVoice = false);
    });
    _tts.setErrorHandler((_) {
      if (mounted) setState(() => _readingVoice = false);
    });
    _init();
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    _typingTimer?.cancel();
    _tts.stop();
    _controller.dispose();
    _inputFocusNode.dispose();
    _cardScrollController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _setPetitaSearching(bool value) {
    _typingTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _petitaSearching = value;
      _typingDots = 1;
    });
    if (value) {
      _typingTimer = Timer.periodic(const Duration(milliseconds: 430), (_) {
        if (mounted) {
          setState(() => _typingDots = _typingDots == 3 ? 1 : _typingDots + 1);
          _scrollToBottom();
        }
      });
    }
    _scrollToBottom();
  }

  Future<void> _init() async {
    _questions = await BirthPlanFlowService().loadQuestions();
    _answers = await _storage.loadAnswers();
    await _loadTreatment();
    if (!mounted) return;
    _messages = [_chatbot.welcome(treatment: _currentTreatment)];
    if (mounted) setState(() => _loading = false);
    _scrollToBottom();
  }

  bool get _weeksCalculatedAutomatically => _answers.any((answer) =>
      answer.questionId == 'semanas_gestacao' &&
      answer.values.isNotEmpty &&
      answer.values.first.contains('(estimativa em '));

  int get _visibleTotalSteps => _questions.length - (_weeksCalculatedAutomatically ? 1 : 0);

  int get _visibleCurrentStep {
    if (_currentQuestion < 0) return 0;
    return _currentQuestion + 1 -
        (_weeksCalculatedAutomatically && _currentQuestion > 2 ? 1 : 0);
  }

  double get _progress {
    if (_questions.isEmpty || _currentQuestion < 0) return 0;
    return (_visibleCurrentStep / _visibleTotalSteps).clamp(0, 1).toDouble();
  }

  String get _currentSectionName {
    if (_currentQuestion < 0 || _questions.isEmpty) return 'Conversa com a Petita';
    return _displayWording(_questions[_currentQuestion].section);
  }

  Future<void> _send([String? override]) async {
    if (_petitaSearching || _answering || _sceneVisible) return;
    var text = (override ?? _controller.text).trim();
    if (!_textInputEnabled && override == null) return;
    if (_isDppInput) {
      final normalized = GestationalAgeService.normalizeDpp(text);
      if (normalized == null) {
        setState(() => _dppError = 'Informe uma data válida no formato DD/MM/AAAA.');
        return;
      }
      text = normalized;
      if (!_useKnownDpp) {
        final due = GestationalAgeService.dppFromDum(text);
        if (due == null) {
          setState(() => _dppError = 'Confira a data da última menstruação ou informe a DPP do pré-natal.');
          return;
        }
        _inputFocusNode.unfocus();
        _controller.clear();
        setState(() {
          _enteredDum = text;
          _calculatedDpp = due;
          _showDueIntro = !_revisiting && !MediaQuery.of(context).disableAnimations;
          _dppError = null;
          _textInputEnabled = false;
          _writingModeSelected = false;
        });
        _resetCardScrollToTop();
        return;
      }
      setState(() => _dppError = null);
      _inputFocusNode.unfocus();
    }
    if (text.isEmpty) return;
    _controller.clear();

    if (_awaitingPronouns) {
      if (!_pronounCustomInput) return;
      await _savePronouns(text);
      return;
    }

    if (_currentQuestion >= 0) {
      final q = _questions[_currentQuestion];
      if (q.multiple) {
        final values = {..._multiSelection, ...(text == _initialDraft.trim() && _initialDraft.isNotEmpty ? _savedValues.where((v) => !q.options.contains(v)) : [text])}.toList();
        setState(() => _messages.add(ChatMessage(text: values.join(', '), isUser: true)));
        await _answerCurrentQuestion(values);
      } else {
        setState(() => _messages.add(ChatMessage(text: text, isUser: true)));
        await _answerCurrentQuestion([text]);
      }
      return;
    }

    setState(() => _messages.add(ChatMessage(text: text, isUser: true)));
    await Future.delayed(const Duration(milliseconds: 160));
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;

    if (text == 'Montar meu plano') {
      await _startPlanFlow();
      return;
    }
    if (text == 'Minha conta' || text == 'Criar cadastro local' || text == 'Abrir cadastro' || text == 'Perfil da gestante') {
      Navigator.pushNamed(context, AppRoutes.institutional, arguments: _auth?.signedIn == true ? 'manage' : 'login');
      return;
    }
    if (text == 'Enviar dúvida à UBS' || text == 'Ainda tenho dúvida') {
      _askUbsQuestion();
      return;
    }
    if (text == 'Resposta satisfatória' || text == 'Essa resposta ajudou') {
      _pendingUbsQuestion = null;
      setState(() => _messages.add(const ChatMessage(
            addressByName: true,
            text: 'Que bom! Fico feliz em ajudar. Se surgir outra dúvida, pode me chamar novamente.',
            isUser: false,
            options: ['Montar meu plano', 'Ver meu plano'],
          )));
      _scrollToBottom();
      return;
    }
    if (text == 'Enviar para Equipe UBS') {
      await _submitPendingUbsQuestion();
      return;
    }
    if (text == 'Ver meu plano') {
      Navigator.pushNamed(context, AppRoutes.summary);
      return;
    }
    if (text == 'Minhas dúvidas') {
      Navigator.pushNamed(context, AppRoutes.myQuestions);
      return;
    }

    _setPetitaSearching(true);
    try {
      final reply = await _chatbot.respond(text, treatment: _currentTreatment);
      await Future.delayed(const Duration(milliseconds: 480));
      if (!mounted) return;
      setState(() => _messages.add(reply));
    } finally {
      _setPetitaSearching(false);
    }
    _scrollToBottom();
  }

  Future<void> _startPlanFlow() async {
    // A versão anterior retomava silenciosamente a primeira pergunta não
    // respondida. Quem tocava em "Montar meu plano" via "Etapa 10 de 31"
    // sem saber que suas respostas antigas ainda estavam salvas no navegador.
    final saved = await _storage.loadAnswers();
    final deferred = await _storage.loadConsultationPending();
    if (!mounted) return;

    var answers = saved;
    var restarting = false;
    if (saved.isNotEmpty || deferred.isNotEmpty) {
      final answeredIds = saved.map((answer) => answer.questionId).toSet();
      final completed = _questions.every((q) => answeredIds.contains(q.id) || deferred.contains(q.id));
      final choice = await showDialog<_PlanStartChoice>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Encontramos um plano salvo'),
          content: Text(
            'Este dispositivo tem ${saved.length} resposta(s) armazenada(s). '
            'Você pode continuar de onde parou ou começar um novo plano.\n\n'
            'Começar de novo apagará respostas, dúvidas reservadas para consulta e pronomes '
            'salvos neste dispositivo, mas não apagará seu perfil nem seu aceite.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _PlanStartChoice.restart),
              child: const Text('Começar novo plano'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                completed ? _PlanStartChoice.summary : _PlanStartChoice.resume,
              ),
              child: Text(completed ? 'Ver plano salvo' : 'Continuar meu plano'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == _PlanStartChoice.summary) {
        Navigator.pushNamed(context, AppRoutes.summary);
        return;
      }
      if (choice == _PlanStartChoice.restart) {
        if (!await confirmLocalChange(context, () => _storage.clearAnswers())) return;
        answers = [];
        restarting = true;
        _treatment = null;
        _treatmentAcknowledgement = null;
      }
    }

    if (!mounted) return;
    _answers = answers;
    await _loadTreatment();
    if (!mounted) return;
    final answeredIds = _answers.map((answer) => answer.questionId).toSet();
    final pending = await _storage.loadConsultationPending();
    if (!mounted) return;
    _deferredQuestions = pending;
    _visitedQuestions.clear();
    _completionPlayed = false;
    final next = _questions.indexWhere((question) => !answeredIds.contains(question.id) && !pending.contains(question.id));
    if (next < 0) {
      if (mounted) Navigator.pushNamed(context, AppRoutes.summary);
      return;
    }
    _currentQuestion = next;
    _multiSelection.clear();
    _awaitingPronouns = false;
    _pronounCustomInput = false;
    _textInputEnabled = false;
    _controller.clear();
    setState(() {
      _showFirstIntro = false;
      _showDueIntro = false;
      _showObservationIntro = false;
      _showCompletionIntro = false;
      if (restarting) {
        _firstIntroPlayed = false;
        _observationIntroPlayed = false;
        _messages = [_chatbot.welcome(treatment: _currentTreatment)];
      }
      _messages.add(ChatMessage(
        addressByName: true,
        text: restarting
            ? 'Vamos criar um novo Plano de Parto! 💜 As respostas do plano anterior foram apagadas deste dispositivo.'
            : 'Que bom que vamos construir esse plano! 💜 Aqui você pode pensar nas suas preferências com tranquilidade. Não existe resposta certa ou errada: o importante é que suas escolhas sejam ouvidas. Se algum termo parecer difícil, toque em “Quero entender melhor”.',
        isUser: false,
      ));
    });
    await _showCurrentQuestion();
  }

  Future<void> _showCurrentQuestion() async {
    if (_currentQuestion < 0 || _currentQuestion >= _questions.length) return;
    _setPetitaSearching(true);
    await Future.delayed(const Duration(milliseconds: 520));
    if (!mounted || _currentQuestion < 0 || _currentQuestion >= _questions.length) return;
    _setPetitaSearching(false);
    final q = _questions[_currentQuestion];
    _multiSelection.clear();
    _controller.clear();
    _showCardExplanation = false;
    _cardFeedback = null;
    _dppError = null;
    _useKnownDpp = false;
    _showDueIntro = false;
    _calculatedDpp = null;
    _enteredDum = null;
    _writingModeSelected = false;
    if (_readingVoice) {
      try { await _tts.stop(); } catch (_) { /* Voice playback is optional. */ }
      if (mounted) setState(() => _readingVoice = false);
    }
    final options = q.multiple ? [...q.options, 'Concluir seleção'] : [...q.options];
    if (q.options.isNotEmpty) options.add('Escrever minha resposta');
    if (BirthPlanExplanations.forQuestion(q.id) != null) {
      options.add('Quero entender melhor');
    }
    final intro = _introForQuestion(q);
    _savedValues = _answers.where((a) => a.questionId == q.id).expand((a) => a.values).toList();
    _revisiting = !_visitedQuestions.add(q.id) || _savedValues.isNotEmpty || _deferredQuestions.contains(q.id);
    setState(() {
      _textInputEnabled = q.options.isEmpty || q.id == 'nome_gestante' || q.id == 'observacoes_finais';
      _writingModeSelected = _textInputEnabled;
      if (_savedValues.isNotEmpty) {
        if (q.id == 'dpp') {
          _useKnownDpp = true;
          _controller.text = _savedValues.first;
          _textInputEnabled = _writingModeSelected = true;
        } else if (q.multiple) {
          _multiSelection.addAll(_savedValues.where(q.options.contains));
          final custom = _savedValues.where((v) => !q.options.contains(v)).toList();
          if (custom.isNotEmpty) {
            _controller.text = custom.join('\n');
            _textInputEnabled = _writingModeSelected = true;
          }
        } else if (!q.options.contains(_savedValues.first)) {
          _controller.text = _savedValues.first;
          _textInputEnabled = _writingModeSelected = true;
        } else if (q.id == 'nome_gestante' || q.id == 'observacoes_finais') {
          // The saved alternative is highlighted; it is not a typed answer.
          _controller.clear();
        }
      }
      _initialDraft = _controller.text;
      _initialSelections = {..._multiSelection};
      _initialKnownDpp = _useKnownDpp;
      if (q.id == 'nome_gestante' && !_firstIntroPlayed && _answers.isEmpty && !MediaQuery.of(context).disableAnimations) {
        _showFirstIntro = true;
        _firstIntroPlayed = true;
      }
      if (q.id == 'observacoes_finais' && !_revisiting && !_observationIntroPlayed && !MediaQuery.of(context).disableAnimations) {
        _showObservationIntro = true;
        _observationIntroPlayed = true;
      }
      if (intro.isNotEmpty && (_currentQuestion == 0 || _questions[_currentQuestion - 1].section != q.section)) {
        _messages.add(ChatMessage(text: intro, isUser: false));
      }
      _messages.add(ChatMessage(
        text: q.question,
        isUser: false,
        options: options,
      ));
    });
    _resetCardScrollToTop();
  }

  String _introForQuestion(BirthPlanQuestion q) {
    final section = q.section.toLowerCase();
    if (q.id == 'nome_gestante') return 'Que bom ter você aqui! 💜 Vamos começar com calma. Primeiro, me conte algumas informações para identificar seu plano.';
    if (q.id == 'ubs_referencia') return 'Agradeço por compartilhar essas informações comigo. 💗 Agora vamos identificar a UBS que acompanha você. Se não souber, tudo bem: podemos conversar sobre isso.';
    if (section.contains('acompanhante')) return _address(neutral: 'Você merece receber acolhimento e companhia.', feminine: 'Você merece se sentir acolhida e acompanhada.', masculine: 'Você merece se sentir acolhido e acompanhado.', inclusive: 'Você merece receber acolhimento e companhia.') + ' 💜 Vamos conversar sobre quem você gostaria de ter ao seu lado nesse momento.';
    if (section.contains('trabalho')) return 'Cada parto tem seu próprio ritmo, e suas preferências importam. 🌷 Vamos conhecer algumas possibilidades para o trabalho de parto, sempre considerando sua segurança e a avaliação da equipe.';
    if (section.contains('alívio')) return 'É natural ter dúvidas sobre as sensações do parto. 💗 Existem formas diferentes de buscar conforto e aliviar a dor. Vou ajudar você a conhecer essas opções.';
    if (section.contains('nascimento')) return 'Estamos chegando a uma parte muito especial: o nascimento. 💜 Vamos registrar o que é importante para você nesse momento.';
    if (section.contains('bebê')) return 'Agora vamos pensar nos primeiros momentos com seu bebê. 🌷 Vou explicar as opções para que você possa fazer escolhas informadas.';
    if (section.contains('cesárea')) return 'Mesmo quando uma cesárea é necessária, sua voz continua sendo importante. 💜 Vamos conversar sobre as preferências que podem ser consideradas com segurança.';
    if (section.contains('observ')) return 'Você chegou até aqui! 💗 Antes de terminar, há algo que gostaria que a equipe soubesse sobre seus desejos, preocupações ou necessidades?';
    return '';
  }

  void _showPronounsPrompt() {
    setState(() {
      _awaitingPronouns = true;
      _pronounCustomInput = false;
      _textInputEnabled = false;
      _messages.add(const ChatMessage(
        text: 'Antes de continuar: como você prefere que a Petita e a equipe se refiram a você? 💜\n\n'
            'Pronomes são palavras usadas no lugar do nome de alguém. '
            'Exemplos: “Ela escolheu”, “Ele escolheu”, “Elu escolheu”. '
            '“Elu” é uma forma neutra usada por algumas pessoas. '
            'Você também pode pedir que usem apenas seu nome ou não informar. '
            'Sua escolha é opcional e não muda seus cuidados de saúde.',
        isUser: false,
        options: [
          'Ela/dela',
          'Ele/dele',
          'Elu/delu',
          'Prefiro que usem meu nome',
          'Quero escrever outra forma',
          'Prefiro não informar',
        ],
      ));
    });
    _scrollToBottom();
  }

  Future<void> _savePronouns(String pronouns) async {
    final scope = _conversationScope;
    final preference = TreatmentPreferences(pronouns: pronouns, conversationScope: scope, includeInPdf: _currentTreatment?.includeInPdf ?? false);
    if (!await confirmLocalChange(context, () => _storage.saveTreatmentPreferences(preference))) return;
    if (!mounted || scope != _conversationScope) return;
    setState(() {
      _treatment = preference;
      _treatmentAcknowledgement = _address(neutral: 'Combinado! Vou respeitar sua preferência. 💜', feminine: 'Combinado! Quero que você se sinta acolhida aqui. 💜', masculine: 'Combinado! Quero que você se sinta acolhido aqui. 💜', inclusive: 'Combinado! Quero que você se sinta acolhide aqui. 💜');
      _messages.add(ChatMessage(
        text: pronouns.isEmpty ? 'Prefiro não informar' : pronouns,
        isUser: true,
      ));
      _awaitingPronouns = false;
      _pronounCustomInput = false;
      _textInputEnabled = false;
    });
    await _showCurrentQuestion();
  }

  Future<void> _answerCurrentQuestion(List<String> values, {bool confirmSelection = false, String? dumSource}) async {
    if (_answering || _currentQuestion < 0) return;
    final q = _questions[_currentQuestion];
    final cleaned = values.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (cleaned.isEmpty) return;
    _answering = true;
    if (confirmSelection) setState(() { _confirmingSelection = true; _cardFeedback = null; });
    final previousAnswers = List<BirthPlanAnswer>.from(_answers);
    try {
      _answers = q.id == 'dpp'
          ? await _storage.savePlanDueDate(dumSource ?? cleaned.first, fromDum: dumSource != null)
          : await _storage.savePlanAnswer(q.id, cleaned);
      _deferredQuestions = await _storage.loadConsultationPending();
      final gestationalEstimate = q.id == 'dpp' ? GestationalAgeService.estimate(_answers.firstWhere((a) => a.questionId == 'dpp').values.first) : null;
      if (!mounted) return;
      // Allow the confirmation color to be visible before leaving the card.
      if (confirmSelection) await Future<void>.delayed(const Duration(milliseconds: 240));
      if (!mounted) return;
      _confirmingSelection = false;
      _treatmentAcknowledgement = null;
      _controller.clear();
      _inputFocusNode.unfocus();
      _currentQuestion++;
      if (q.id == 'dpp' && gestationalEstimate != null &&
          _currentQuestion < _questions.length &&
          _questions[_currentQuestion].id == 'semanas_gestacao') {
        _currentQuestion++;
      }
      if (q.id == 'nome_gestante' && _currentTreatment == null) {
        _showPronounsPrompt();
        return;
      }
      if (_currentQuestion >= _questions.length) {
        _completePlan();
      } else {
        await _showCurrentQuestion();
      }
    } on LocalPersistenceException {
      try { _answers = await _storage.loadAnswers(); } catch (_) { _answers = previousAnswers; }
      _controller.text = dumSource ?? cleaned.join(", ");
      if (mounted) showLocalPersistenceError(context);
    } finally {
      _answering = false;
      if (mounted) setState(() => _confirmingSelection = false);
    }
  }

  Future<void> _askUbsQuestion() async {
    final canProceed = await _ensurePatientCanAskUbsQuestion();
    if (!canProceed) return;

    final onlineCategories = await _online.listKnowledgeCategories();
    final categoryNames = onlineCategories.map((item) => item.name).where((name) => name.trim().isNotEmpty).toList();
    final result = await showDialog<_QuestionDialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _QuestionToUbsDialog(categories: categoryNames),
    );
    if (result == null) return;

    _pendingUbsQuestion = result;
    final hasRiskAlert = result.risk == 'high' || result.warningSigns.isNotEmpty;

    setState(() {
      _messages.add(ChatMessage(text: result.question, isUser: true));
      if (hasRiskAlert) {
        _messages.add(const ChatMessage(
          text: 'Atenção: pelos sinais informados, este canal não substitui atendimento presencial. Se você estiver com sintomas importantes ou sentir insegurança, procure uma maternidade, pronto atendimento ou serviço de urgência.',
          isUser: false,
        ));
      }
    });

    _setPetitaSearching(true);
    try {
      final reply = await _chatbot.respond(result.question, category: result.category, treatment: _currentTreatment);
      final answerText = reply.text.contains('Ainda não encontrei uma resposta segura')
          ? 'Eu não encontrei uma resposta suficientemente segura na minha base validada para essa dúvida. Posso encaminhar sua pergunta, de forma pseudonimizada, para a Equipe UBS vinculada ao seu perfil.'
          : '${reply.text}\n\nEssa resposta foi satisfatória para você?';

      if (!mounted) return;
      setState(() => _messages.add(ChatMessage(
            text: answerText,
            isUser: false,
            options: const ['Resposta satisfatória', 'Enviar para Equipe UBS'],
          )));
    } finally {
      _setPetitaSearching(false);
    }
    _scrollToBottom();
  }

  Future<bool> _ensurePatientCanAskUbsQuestion() async {
    if (!_online.isLoggedIn) {
      await _showAccessRequiredDialog(
        title: 'Cadastro necessário',
        message:
            'Para enviar uma dúvida à Equipe UBS, é necessário entrar em uma conta com e-mail e senha.\n\nVocê ainda pode conversar com a Petita, montar seu Plano de Parto e gerar o PDF offline, mas o envio de dúvidas para a UBS só funciona com cadastro online.',
      );
      return false;
    }

    final status = await _online.checkConnection();
    if (!status.connected) {
      await _showAccessRequiredDialog(
        title: 'Conexão necessária',
        message:
            'Para enviar uma dúvida à Equipe UBS, o app precisa estar online.\n\nVerifique sua internet e tente novamente. Em caso de urgência ou sinais de alerta, procure uma maternidade, pronto atendimento ou serviço de urgência.',
      );
      return false;
    }

    try {
      final profile = await _online.loadOnlineProfile();
      if (profile == null || profile.role != 'patient') {
        await _showAccessRequiredDialog(
          title: 'Conta de paciente necessária',
          message:
              'O envio de dúvidas é exclusivo para contas da área de gestação.\n\nEntre na sua conta para continuar.',
        );
        return false;
      }
      return true;
    } catch (_) {
      await _showAccessRequiredDialog(
        title: 'Não foi possível confirmar o cadastro',
        message:
            'Não consegui confirmar seu cadastro online agora. Entre novamente com e-mail e senha no Perfil e tente enviar a dúvida depois.',
      );
      return false;
    }
  }

  Future<void> _showAccessRequiredDialog({required String title, required String message}) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Entendi')),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pushNamed(context, AppRoutes.profile);
            },
            child: const Text('Ir para Perfil'),
          ),
        ],
      ),
    );
  }

  Future<void> _submitPendingUbsQuestion() async {
    final pending = _pendingUbsQuestion;
    if (pending == null) {
      setState(() => _messages.add(const ChatMessage(
            text: 'Digite sua dúvida primeiro para que eu tente responder com a base da Petita antes de encaminhar para a UBS.',
            isUser: false,
            options: ['Enviar dúvida à UBS'],
          )));
      _scrollToBottom();
      return;
    }

    final onlineProfile = await _online.loadOnlineProfile().catchError((_) => null);
    final activeProfile = onlineProfile;

    if (!_online.isLoggedIn) {
      setState(() => _messages.add(const ChatMessage(
            text: 'Para enviar uma dúvida à UBS, você precisa entrar em uma conta online usando e-mail e senha. Mesmo sem login, você ainda pode montar, editar e gerar seu Plano de Parto offline.',
            isUser: false,
            options: ['Minha conta', 'Montar meu plano'],
          )));
      _scrollToBottom();
      return;
    }

    final ubsCode = activeProfile?.ubsCode;
    if (ubsCode == null || ubsCode.isEmpty) {
      setState(() => _messages.add(const ChatMessage(
            text: 'Antes de enviar uma dúvida, selecione uma UBS oficial no seu perfil. Se você digitou uma UBS manualmente, ela aparece no PDF, mas as dúvidas não podem ser encaminhadas para a Equipe UBS.',
            isUser: false,
            options: ['Abrir cadastro', 'Montar meu plano'],
          )));
      _scrollToBottom();
      return;
    }

    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ConfirmAnonymousSendDialog(),
    );
    if (accepted != true) return;

    try {
      final data = await _online.submitPatientQuestion(
        ubsCode: ubsCode,
        category: pending.category,
        questionText: pending.question,
        selfRiskLevel: pending.risk,
        warningSigns: pending.warningSigns,
        urgencyAcknowledged: pending.urgencyAcknowledged,
        expectedResponseNoticeAccepted: true,
        ownUbsAcknowledged: true,
        pseudonymizationAcknowledged: true,
      );
      final publicCode = data['public_code']?.toString() ?? 's/código';
      _pendingUbsQuestion = null;
      setState(() => _messages.add(ChatMessage(
            text: 'Sua dúvida foi enviada de forma pseudonimizada para a Equipe UBS.\n\nCódigo da dúvida: $publicCode\n\nA equipe verá a dúvida, a UBS vinculada, a autopercepção de risco e os sinais informados, mas não verá seu nome, e-mail ou outros dados pessoais.',
            isUser: false,
            options: const ['Minhas dúvidas', 'Montar meu plano', 'Ver meu plano'],
          )));
    } catch (e) {
      setState(() => _messages.add(ChatMessage(
            text: 'Não foi possível enviar sua dúvida agora. Verifique sua internet e tente novamente. Em caso de urgência, procure imediatamente um serviço de saúde.\n\nSeus dados locais foram preservados.',
            isUser: false,
            options: const ['Sinais de atenção', 'Montar meu plano'],
          )));
    }
    _scrollToBottom();
  }

  Future<void> _showManualUbsWarning() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('UBS fora da lista oficial'),
        content: const Text(
          'Você pode digitar o nome da sua UBS para que ele apareça no Plano de Parto gerado.\n\n'
          'Mas, se você não selecionar uma UBS oficial da lista, as dúvidas enviadas pelo chat não poderão ser encaminhadas nem respondidas pela Equipe UBS.\n\n'
          'A funcionalidade de dúvidas depende de uma UBS oficial cadastrada para preservar a organização Multi UBS do sistema.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Entendi')),
        ],
      ),
    );
  }

  Future<void> _handleOption(String option) async {
    if (_petitaSearching || _answering || _sceneVisible) return;
    if (_awaitingPronouns) {
      if (option == 'Quero escrever outra forma') {
        setState(() {
          _pronounCustomInput = true;
          _textInputEnabled = true;
          _writingModeSelected = true;
          _messages.add(const ChatMessage(
            text: 'Escreva como prefere que a Petita se refira a você. Por exemplo: “Use apenas meu nome”.',
            isUser: false,
          ));
        });
        _scrollToBottom();
        return;
      }
      await _savePronouns(option == 'Prefiro não informar' ? '' : option);
      return;
    }
    if (_currentQuestion >= 0 &&
        _questions[_currentQuestion].allowOther &&
        (option == 'Outro' || option == 'Outra preferência' || option == 'Outra posição')) {
      setState(() {
        _textInputEnabled = true;
          _writingModeSelected = true;
        _messages.add(const ChatMessage(
          text: 'Pode explicar sua outra preferência com suas próprias palavras. Só seguirei após o envio.',
          isUser: false,
        ));
      });
      _scrollToBottom();
      return;
    }
    if (option == 'Escrever minha resposta' && _currentQuestion >= 0) {
      if (_writingModeSelected) {
        _inputFocusNode.unfocus();
        // Keep the unsent draft for reactivation on this question only.
        setState(() {
          _writingModeSelected = false;
          _textInputEnabled = false;
          _cardFeedback = null;
        });
      } else {
        _enableWritingMode();
      }
      return;
    }
    if (option == 'Quero entender melhor' && _currentQuestion >= 0) {
      final explanation = BirthPlanExplanations.forQuestion(_questions[_currentQuestion].id);
      if (explanation != null) {
        setState(() {
          _messages.add(const ChatMessage(text: 'Quero entender melhor', isUser: true));
          _messages.add(ChatMessage(
            text: '$explanation\n\nAgora você pode escolher a opção que combina mais com o que deseja. Se ainda tiver dúvidas, converse com a equipe de saúde.',
            isUser: false,
            options: _questions[_currentQuestion].multiple
                ? [..._questions[_currentQuestion].options, 'Concluir seleção', 'Escrever minha resposta', 'Quero entender melhor']
                : [..._questions[_currentQuestion].options, 'Escrever minha resposta', 'Quero entender melhor'],
          ));
        });
        _scrollToBottom();
      }
      return;
    }
    if (option == 'Ver meu plano') {
      Navigator.pushNamed(context, AppRoutes.summary);
      return;
    }
    if (option == 'Minhas dúvidas') {
      Navigator.pushNamed(context, AppRoutes.myQuestions);
      return;
    }
    if (option == 'Minha conta' || option == 'Perfil da gestante' || option == 'Abrir cadastro' || option == 'Criar cadastro local') {
      Navigator.pushNamed(context, AppRoutes.institutional, arguments: _auth?.signedIn == true ? 'manage' : 'login');
      return;
    }

    if (_currentQuestion >= 0 && !_questions[_currentQuestion].multiple) {
      final current = _questions[_currentQuestion];
      if (current.allowOther && option == 'Sim, vou descrever') {
        setState(() {
          _textInputEnabled = true;
          _writingModeSelected = true;
          _messages.add(ChatMessage(text: option, isUser: true));
          _messages.add(const ChatMessage(
            text: 'Digite sua resposta no campo de mensagem para registrar no plano.',
            isUser: false,
          ));
        });
        _scrollToBottom();
        return;
      }
      if (current.id == 'ubs_referencia' && option == 'Outra UBS') {
        await _showManualUbsWarning();
        if (!mounted) return;
        setState(() {
          _textInputEnabled = true;
          _writingModeSelected = true;
          _messages.add(const ChatMessage(text: 'Outra UBS', isUser: true));
          _messages.add(const ChatMessage(
            text: 'Sem problema. Digite o nome da sua UBS de referência no campo de mensagem para registrar no plano.\n\nImportante: como ela não foi selecionada da lista oficial, ela aparecerá no PDF, mas as dúvidas não poderão ser respondidas pela Equipe UBS via chat até que uma UBS oficial seja vinculada ao seu perfil.',
            isUser: false,
          ));
        });
        _scrollToBottom();
        return;
      }
    }

    if (_currentQuestion >= 0 && _questions[_currentQuestion].multiple) {
      if (option == 'Concluir seleção') {
        if (_reviewMultipleValues().isEmpty) {
          setState(() {
            _cardFeedback = 'Selecione pelo menos uma opção ou toque em “Escrever minha resposta”.';
            _messages.add(ChatMessage(
                text: 'Selecione pelo menos uma opção ou toque em “Escrever minha resposta”.',
                isUser: false,
                options: [..._questions[_currentQuestion].options, 'Concluir seleção', 'Escrever minha resposta',
                  if (BirthPlanExplanations.forQuestion(_questions[_currentQuestion].id) != null)
                    'Quero entender melhor'],
              ));
          });
          _scrollToBottom();
          return;
        }
        final values = _reviewMultipleValues();
        setState(() => _messages.add(ChatMessage(text: values.join(', '), isUser: true)));
        await _answerCurrentQuestion(values, confirmSelection: true);
        return;
      }
      setState(() {
        if (_multiSelection.contains(option)) {
          _multiSelection.remove(option);
          _messages.add(ChatMessage(text: 'Removido: $option', isUser: true));
        } else {
          _multiSelection.add(option);
          _messages.add(ChatMessage(text: 'Selecionado: $option', isUser: true));
        }
      });
      _scrollToBottom();
      return;
    }

    _send(option);
  }


  List<String> _reviewMultipleValues() {
    final typed = _writingModeSelected ? _controller.text.trim() : _initialDraft.trim();
    final custom = typed == _initialDraft.trim() && _initialDraft.isNotEmpty
        ? _savedValues.where((v) => !_questions[_currentQuestion].options.contains(v))
        : [if (typed.isNotEmpty) typed];
    return {..._multiSelection, ...custom}.toList();
  }

  int _adjacentQuestion(int direction) {
    var target = _currentQuestion + direction;
    if (target >= 0 && target < _questions.length &&
        _questions[target].id == 'semanas_gestacao' && _weeksCalculatedAutomatically) {
      target += direction;
    }
    return target;
  }

  Future<void> _previousQuestion() async {
    if (!_canMove || _adjacentQuestion(-1) < 0) return;
    if (_draftChanged) {
      final discard = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Descartar alterações não salvas?'),
        content: const Text('As respostas já salvas serão mantidas. O texto ou as escolhas ainda não confirmados nesta pergunta serão descartados.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuar editando')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Voltar sem salvar')),
        ],
      ));
      if (!mounted || discard != true || !_canMove) return;
    }
    _inputFocusNode.unfocus();
    _treatmentAcknowledgement = null;
    _currentQuestion = _adjacentQuestion(-1);
    await _showCurrentQuestion();
  }

  Future<void> _nextQuestion() async {
    if (!_canMove) return;
    final q = _questions[_currentQuestion];
    if (_calculatedDpp != null) {
      await _confirmCalculatedDpp();
      return;
    }
    if (_draftChanged || (_savedValues.isEmpty && !_currentDeferred)) {
      if (_isDppInput) {
        if (_controller.text.trim().isNotEmpty) await _send();
      } else if (q.multiple) {
        final values = _reviewMultipleValues();
        if (values.isNotEmpty) await _answerCurrentQuestion(values, confirmSelection: true);
      } else if (_controller.text.trim().isNotEmpty) {
        await _send();
      }
      return;
    }
    if (_savedValues.isEmpty && !_currentDeferred) return;
    _inputFocusNode.unfocus();
    _treatmentAcknowledgement = null;
    _currentQuestion = _adjacentQuestion(1);
    if (_currentQuestion >= _questions.length) {
      _completePlan(deferredLast: _savedValues.isEmpty && _deferredQuestions.contains(q.id));
    } else {
      await _showCurrentQuestion();
    }
  }

  Widget _questionNavigation() {
    final enabled = _canMove;
    final q = _questions[_currentQuestion];
    final next = _calculatedDpp != null || (_textInputEnabled && _controller.text.trim().isNotEmpty) ||
        (q.multiple && _reviewMultipleValues().isNotEmpty) || (!_draftChanged && (_savedValues.isNotEmpty || _currentDeferred));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 20),
      if (_currentDeferred && _savedValues.isEmpty)
        const Text('Esta pergunta está reservada para a próxima consulta.', style: TextStyle(fontSize: 12)),
      // Buttons share the actual width of the speech card, not the screen.
      // Compact cards use stacked icon/label inside each touch target.
      LayoutBuilder(builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compact = constraints.maxWidth < 340 * scale;
        Widget navigationButton({required Key key, required String label,
          required IconData icon, required VoidCallback? onPressed, bool trailing = false}) {
          final text = Text(label, textAlign: TextAlign.center, softWrap: true);
          final symbol = Icon(icon, size: 20);
          return TextButton(key: key, onPressed: onPressed,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            ),
            child: compact
              ? Column(mainAxisSize: MainAxisSize.min, children: [symbol, const SizedBox(height: 2), text])
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (!trailing) symbol,
                  const SizedBox(width: 4),
                  Flexible(child: text),
                  const SizedBox(width: 4),
                  if (trailing) symbol,
                ]),
          );
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: navigationButton(key: const Key('petita_previous_question'),
            label: 'Anterior', icon: Icons.chevron_left,
            onPressed: enabled && _adjacentQuestion(-1) >= 0 ? _previousQuestion : null)),
          const SizedBox(width: 4),
          Expanded(child: navigationButton(key: const Key('petita_next_question'),
            label: 'Próxima', icon: Icons.chevron_right, trailing: true,
            onPressed: enabled && next ? _nextQuestion : null)),
        ]);
      }),
    ]);
  }

  void _resetCardScrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_cardScrollController.hasClients) return;
      // Novo card sempre inicia do comeco; o deslocamento do card anterior
      // nao deve ser herdado mesmo quando o anterior era muito longo.
      _cardScrollController.jumpTo(0);
    });
  }

  void _enableWritingMode() {
    if (!mounted) return;
    setState(() {
      _textInputEnabled = true;
      _writingModeSelected = true;
      _cardFeedback = null;
    });
    // Fazer o toque produzir feedback imediato e abrir o teclado,
    // inclusive se o campo ja estiver disponivel para a pergunta.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _textInputEnabled) _inputFocusNode.requestFocus();
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }



  Future<void> _toggleQuestionVoice() async {
    if (_currentQuestion < 0 || _currentQuestion >= _questions.length) return;
    if (_readingVoice) {
      await _tts.stop();
      if (mounted) setState(() => _readingVoice = false);
      return;
    }

    // Nunca ativa voz em nuvem: apenas vozes locais ja instaladas no Android.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('A leitura em voz alta será disponibilizada no aplicativo Android.'),
      ));
      return;
    }

    try {
      final available = await _tts.getVoices;
      final voices = available is List ? available.whereType<Map>().toList() : <Map>[];
      Map? localVoice;
      for (final voice in voices) {
        final locale = voice['locale']?.toString().replaceAll('_', '-').toLowerCase();
        final requiresNetwork = voice['network_required'];
        if (locale == 'pt-br' &&
            (requiresNetwork == false || requiresNetwork == 'false' || requiresNetwork == 0)) {
          localVoice = voice;
          break;
        }
      }
      if (localVoice == null) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Este celular não disponibilizou uma voz local em português. Você pode continuar usando a Petita normalmente.'),
        ));
        return;
      }
      await _tts.setVoice({
        'name': localVoice['name'].toString(),
        'locale': localVoice['locale'].toString(),
      });
      await _tts.setSpeechRate(0.46);
      final q = _questions[_currentQuestion];
      final text = [
        if (q.id == 'dpp')
          _calculatedDpp == null ? _dateQuestion : _dueDateMessage(_calculatedDpp!)
        else _displayWording(q.question),
        if (q.options.isNotEmpty) 'Alternativas: ${q.options.map(_displayWording).join('. ')}.',
        if (_showCardExplanation)
          BirthPlanExplanations.forQuestion(q.id) ?? '',
      ].join(' ');
      setState(() => _readingVoice = true);
      await _tts.speak(text);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Não foi possível ler a pergunta neste aparelho. O preenchimento em texto continua disponível.'),
      ));
      if (mounted) setState(() => _readingVoice = false);
    }
  }

  bool get _canDeferCurrentQuestion {
    if (_currentQuestion < 0 || _currentQuestion >= _questions.length) return false;
    const administrative = {'nome_gestante', 'ubs_referencia', 'dpp', 'semanas_gestacao'};
    return _savedValues.isEmpty && !administrative.contains(_questions[_currentQuestion].id);
  }

  Future<void> _deferCurrentQuestion({bool unknownDate = false}) async {
    if (_answering || _petitaSearching || (!_canDeferCurrentQuestion && !(unknownDate && _isDppInput))) return;
    _answering = true;
    try {
      final q = _questions[_currentQuestion];
      if (_savedValues.isNotEmpty) return;
      if (!await confirmLocalChange(context, () => _storage.deferQuestionForConsultation(q.id))) return;
      _deferredQuestions.add(q.id);
      if (!mounted) return;
      _controller.clear();
      _inputFocusNode.unfocus();
      setState(() {
        _messages.add(ChatMessage(
          text: 'Vou conversar sobre esta pergunta na próxima consulta.',
          isUser: true,
        ));
        _currentQuestion++;
        _multiSelection.clear();
        _textInputEnabled = false;
      });
      if (_currentQuestion >= _questions.length) {
        _completePlan(deferredLast: true);
      } else {
        await _showCurrentQuestion();
      }
    } finally {
      _answering = false;
      if (mounted) setState(() {});
    }
  }



  void _completePlan({bool deferredLast = false}) {
    if (!mounted) return;
    final text = deferredLast
        ? 'Seu roteiro está pronto. As perguntas deixadas para a próxima consulta estão em Meu Plano de Parto; não foram registradas como escolhas.'
        : _address(neutral: 'Você conseguiu!', feminine: 'Parabéns, você está pronta para revisar suas escolhas!', masculine: 'Parabéns, você está pronto para revisar suas escolhas!', inclusive: 'Parabéns por chegar até aqui!') + ' 💜 Agradeço por compartilhar suas escolhas comigo. Seu Plano de Parto está pronto para ser revisado com calma. Você pode conferir as respostas, conversar com a equipe de saúde e gerar o PDF quando quiser.';
    setState(() {
      _messages.add(ChatMessage(addressByName: true, text: text, isUser: false, options: const ['Ver meu plano']));
      _currentQuestion = -1;
      _multiSelection.clear();
      _textInputEnabled = true;
      _showFirstIntro = false;
      _showDueIntro = false;
      _showObservationIntro = false;
      _showCompletionIntro = !_completionPlayed && !MediaQuery.of(context).disableAnimations;
      _completionPlayed = true;
    });
    if (!_showCompletionIntro) _scrollToBottom();
  }

  void _finishObservationIntro() {
    if (!mounted || !_showObservationIntro) return;
    setState(() => _showObservationIntro = false);
    _resetCardScrollToTop();
  }

  void _finishCompletionIntro({bool openSummary = false}) {
    if (!mounted || !_showCompletionIntro) return;
    setState(() => _showCompletionIntro = false);
    _scrollToBottom();
    if (openSummary && ModalRoute.of(context)?.isCurrent != false) {
      Navigator.pushNamed(context, AppRoutes.summary);
    }
  }

  Widget _navigationHeader() => _ChatHeader(
    auth: _auth, progress: _progress, currentSection: _currentSectionName,
    inPlanFlow: _currentQuestion >= 0,
    currentStep: _visibleCurrentStep, totalSteps: _visibleTotalSteps,
  );

  // Single portrait per question; the navigation header scrolls with the card.
  Widget _buildAdaptivePanel({required Widget child, required String section}) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final outer = width < 360 ? 8.0 : width < 430 ? 12.0 : 20.0;
      return SingleChildScrollView(
        key: const Key('petita_cards_scroll'),
        controller: _cardScrollController,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(outer, 4, outer, 20),
        child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _navigationHeader(),
            Padding(
              padding: const EdgeInsets.only(top: 5, bottom: 14),
              child: Row(children: [
                Flexible(child: Text(section.toUpperCase(), style: const TextStyle(
                  color: AppColors.primaryPink, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .6))),
                const SizedBox(width: 9),
                const Expanded(child: Divider(color: AppColors.softGray)),
              ]),
            ),
            if (_petitaSearching)
              _PetitaTypingBubble(dotCount: _typingDots, preparingQuestion: true)
            else
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _PetitaPortrait(size: width < 360 ? 38 : 50, key: const Key('petita_question_avatar'),
                  pose: _readingVoice ? PetitaPose.falando : _calculatedDpp != null ? PetitaPose.feliz :
                    _confirmingSelection ? PetitaPose.confirmando : _textInputEnabled ? PetitaPose.escutando : PetitaPose.base,
                  active: true),
                const SizedBox(width: 12),
                Expanded(child: _PetitaSpeechSurface(
                  key: const Key('petita_question_bubble'),
                  padding: EdgeInsets.all(width < 360 ? 11 : 15),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const _PetitaSpeaker(), const SizedBox(height: 7), child,
                  ]),
                )),
              ]),
          ]),
        )),
      );
    });
  }

  Widget _buildPronounsCard() {
    const options = [
      'Ela/dela',
      'Ele/dele',
      'Elu/delu',
      'Prefiro que usem meu nome',
      'Quero escrever outra forma',
      'Prefiro não informar',
    ];
    return _buildAdaptivePanel(
      section: 'Preferência de tratamento',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Antes de continuar, como prefere que a Petita e a equipe se refiram a você?',
            style: TextStyle(fontSize: 19, height: 1.3, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        const Text('Essa escolha é opcional e não muda seus cuidados de saúde.'),
        const SizedBox(height: 16),
        ...options.map((o) => Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: _ChoicePill(
            label: o,
            icon: _optionIcon(o),
            onTap: () => _handleOption(o),
          ),
        )),
        if (_pronounCustomInput)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Escreva sua preferência no campo abaixo e toque em enviar.'),
          ),
      ]),
    );
  }

  Widget _buildQuestionSupport({required String voiceLabel, required bool hasExplanation}) {
    final style = TextButton.styleFrom(
      foregroundColor: const Color(0xFF6F617F),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      minimumSize: const Size(0, 44),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 14),
      Wrap(key: const Key('petita_question_support'), alignment: WrapAlignment.center,
        spacing: 4, runSpacing: 0, children: [
          TextButton.icon(key: const Key('petita_voice_button'), onPressed: _toggleQuestionVoice,
            style: style,
            icon: Icon(_readingVoice ? Icons.stop_circle_outlined : Icons.volume_up_outlined, size: 15),
            label: Text(_readingVoice ? 'Parar leitura' : voiceLabel)),
          if (hasExplanation)
            TextButton.icon(onPressed: () => setState(() => _showCardExplanation = !_showCardExplanation),
              style: style, icon: const Icon(Icons.lightbulb_outline, size: 15),
              label: Text(_showCardExplanation ? 'Ocultar explicação' : 'Quero entender melhor')),
        ]),
    ]);
  }

  Widget _buildDateCard(BirthPlanQuestion q) {
    final due = _calculatedDpp;
    final palette = PetitaAppearanceScope.paletteOf(context);
    return _buildAdaptivePanel(
      section: _displayWording(q.section),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_treatmentAcknowledgement != null) ...[
          Text(_treatmentAcknowledgement!, style: const TextStyle(color: AppColors.petDarkBlue, height: 1.3)),
          const SizedBox(height: 12),
        ],
        if (due == null) ...[
          Text(_dateQuestion, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.petDarkBlue)),
          const SizedBox(height: 9),
          Text(_useKnownDpp
            ? 'Use a data informada pela equipe de saúde, inclusive se foi definida por ultrassonografia.'
            : 'Com essa data, posso calcular uma previsão para o nascimento do seu bebê. Digite o primeiro dia do último período menstrual. Se não tiver certeza, use a DPP do pré-natal.',
            style: const TextStyle(height: 1.4, color: AppColors.textPrimary)),
          const SizedBox(height: 14),
          OutlinedButton(onPressed: () => _changeDateMode(!_useKnownDpp),
            child: Text(_useKnownDpp ? 'Calcular pela última menstruação' : 'Já sei minha DPP pelo pré-natal', textAlign: TextAlign.center)),
          if (_savedValues.isEmpty) TextButton(onPressed: () => _deferCurrentQuestion(unknownDate: true),
            child: const Text('Não sei informar', textAlign: TextAlign.center)),
        ] else ...[
          const Text('Que momento especial! 💜', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.petDarkBlue)),
          const SizedBox(height: 8),
          Text('Pela data da sua última menstruação ($_enteredDum), a previsão para a chegada do seu bebê é:', style: const TextStyle(height: 1.4)),
          const SizedBox(height: 12),
          Semantics(liveRegion: true, child: Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(color: palette.soft, borderRadius: BorderRadius.circular(16)),
            child: Column(children: [
              Text(due, key: const Key('petita_calculated_dpp'), style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800, color: palette.confirm), textAlign: TextAlign.center),
              const Text('Data provável do parto', textAlign: TextAlign.center),
            ]),
          )),
          const SizedBox(height: 10),
          const Text('Essa é uma estimativa, não uma data garantida. Confirme com sua equipe de pré-natal.', style: TextStyle(height: 1.4, color: AppColors.textPrimary)),
          const SizedBox(height: 14),
          FilledButton(onPressed: _confirmCalculatedDpp,
            style: FilledButton.styleFrom(backgroundColor: palette.confirm),
            child: const Text('Confirmar e continuar', textAlign: TextAlign.center)),
          TextButton(onPressed: () {
            final previous = _enteredDum;
            _changeDateMode(false);
            if (previous != null) _controller.text = previous;
          }, child: const Text('Corrigir a data informada', textAlign: TextAlign.center)),
          TextButton(onPressed: () => _changeDateMode(true), child: const Text('Usar DPP do pré-natal', textAlign: TextAlign.center)),
        ],
        if (_showCardExplanation) const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Text('A DUM é o primeiro dia da última menstruação. Somamos 280 dias para estimar a DPP. Ciclos irregulares ou uma DUM incerta podem alterar a estimativa. Use a DPP definida pelo pré-natal quando disponível.')),
        _buildQuestionSupport(voiceLabel: due == null ? 'Ouvir pergunta' : 'Ouvir previsão', hasExplanation: true),
        _questionNavigation(),
      ]),
    );
  }

  void _finishFirstIntro() {
    if (!mounted || !_showFirstIntro) return;
    setState(() => _showFirstIntro = false);
    _resetCardScrollToTop();
  }

  void _finishDueIntro() {
    if (!mounted || !_showDueIntro) return;
    setState(() => _showDueIntro = false);
    _resetCardScrollToTop();
  }

  Widget _buildAnimationScene(_PlanAnimationScene scene) {
    final palette = PetitaAppearanceScope.paletteOf(context);
    final (sceneKey, motionKey, title, message, pose, label, finish) = switch (scene) {
      _PlanAnimationScene.welcome => ('petita_intro_scene', 'first_intro_motion', 'Vamos começar?', _introForQuestion(_questions[_currentQuestion]), PetitaPose.acenando, 'Começar agora', _finishFirstIntro),
      _PlanAnimationScene.dueDate => ('petita_due_intro_scene', 'due_intro_motion', 'Que momento especial!', 'Calculei uma previsão para a chegada do seu bebê! 💜 Vamos conferir a data com carinho.', PetitaPose.feliz, 'Ver previsão agora', _finishDueIntro),
      _PlanAnimationScene.observations => ('petita_observations_scene', 'observations_motion', 'Sua voz é importante!', 'Você chegou até aqui! 💜 Antes de finalizar, este espaço é seu. Registre os desejos, preocupações ou necessidades que gostaria de compartilhar com a equipe de saúde ao apresentar seu Plano de Parto.', PetitaPose.escutando, 'Escrever minhas observações', _finishObservationIntro),
      _PlanAnimationScene.completion => ('petita_completion_scene', 'completion_motion', 'Parabéns por chegar até aqui!', 'Seu Plano de Parto está pronto para revisão! 💜 Confira suas escolhas e as dúvidas que ficaram para a consulta. Você pode revisar o plano e gerar o PDF quando quiser.', PetitaPose.feliz, 'Ver meu plano', () => _finishCompletionIntro()),
    };
    final intro = ChatMessage(text: message, isUser: false, addressByName: true)
        .textForAccount(signedIn: _auth?.signedIn == true, accountName: _auth?.user?['name']);
    return SingleChildScrollView(
      key: Key(sceneKey),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _navigationHeader(),
          const SizedBox(height: 20),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 3800),
            key: ValueKey(motionKey),
            onEnd: finish,
            builder: (context, value, child) {
              final entrance = Curves.easeOutCubic.transform((value * 5).clamp(0.0, 1.0).toDouble());
              return Opacity(opacity: entrance,
                child: Transform.translate(offset: Offset(0, 16 * (1 - entrance)), child: child));
            },
            child: Column(children: [
              Container(width: 164, height: 164,
                decoration: BoxDecoration(shape: BoxShape.circle, color: palette.soft),
                alignment: Alignment.center,
                child: PetitaPortraitImage(size: 150, pose: pose)),
              const SizedBox(height: 20),
              Text(title, textAlign: TextAlign.center,
                style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800, color: palette.confirm)),
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: palette.soft)),
                child: Text(intro, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, height: 1.5, color: Color(0xFF554665))))),
            ]),
          ),
          const SizedBox(height: 20),
          TextButton.icon(onPressed: scene == _PlanAnimationScene.completion ? () => _finishCompletionIntro(openSummary: true) : finish,
            icon: const Icon(Icons.arrow_forward_rounded),
            label: Text(label)),
        ]),
      )),
    );
  }

  Widget _buildQuestionCard() {
    final q = _questions[_currentQuestion];
    final options = <String>[
      ...q.options,
      if (q.multiple) 'Concluir seleção',
      if (q.options.isNotEmpty) 'Escrever minha resposta',
    ];
    final explanation = BirthPlanExplanations.forQuestion(q.id);
    if (q.id == 'dpp') return _buildDateCard(q);
    final compact = MediaQuery.sizeOf(context).width < 360;
    final isSectionStart = _currentQuestion == 0 || _questions[_currentQuestion - 1].section != q.section;
    final introduction = (isSectionStart || q.id == 'ubs_referencia') && !(q.id == 'nome_gestante' && _firstIntroPlayed) && !(q.id == 'observacoes_finais' && _observationIntroPlayed) ? _introForQuestion(q) : '';
    final intro = ChatMessage(text: introduction, isUser: false, addressByName: true).textForAccount(signedIn: _auth?.signedIn == true, accountName: _auth?.user?['name']);
    return _buildAdaptivePanel(
      section: _displayWording(q.section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_treatmentAcknowledgement != null) ...[
            Text(_treatmentAcknowledgement!, style: const TextStyle(color: AppColors.petDarkBlue, height: 1.3)),
            const SizedBox(height: 14),
          ],
          if (introduction.isNotEmpty) ...[
            Text(intro, style: const TextStyle(color: Color(0xFF6F617F), height: 1.4, fontSize: 14)),
            const SizedBox(height: 9),
          ],
          Text(_displayWording(q.question),
              style: TextStyle(
                fontSize: compact ? 17 : 19,
                height: 1.3,
                fontWeight: FontWeight.w800,
                color: AppColors.petDarkBlue,
              )),
          const SizedBox(height: 14),
          ...options.map((option) {
            final isSelected = (q.multiple && _multiSelection.contains(option)) || (!q.multiple && _savedValues.contains(option)) ||
                (option == 'Escrever minha resposta' && _writingModeSelected);
            return Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: _ChoicePill(
                label: _displayWording(option),
                icon: isSelected && option == 'Escrever minha resposta'
                    ? Icons.check_circle_rounded
                    : (option == 'Concluir seleção'
                        ? Icons.check_circle_outline : _optionIcon(option)),
                selected: isSelected || (option == 'Concluir seleção' && _confirmingSelection),
                primary: option == 'Concluir seleção',
                help: false,
                onTap: () => _handleOption(option),
              ),
            );
          }),
          if (_cardFeedback != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_cardFeedback!, style: const TextStyle(
                  color: AppColors.petOrange, fontWeight: FontWeight.bold)),
            ),
          if (_writingModeSelected)
            Semantics(
              liveRegion: true,
              child: const Padding(
                padding: EdgeInsets.fromLTRB(6, 0, 6, 10),
                child: Text(
                  'Modo escrita ativado. Digite sua resposta abaixo.',
                  key: Key('petita_writing_confirmation'),
                  style: TextStyle(
                    color: Color(0xFF625772),
                    fontSize: 13,
                    height: 1.4,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ),
          if (explanation != null && _showCardExplanation)
            Semantics(liveRegion: true, child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(explanation, style: const TextStyle(height: 1.4)),
            )),
          if (_canDeferCurrentQuestion) ...[
            const Divider(height: 24),
            OutlinedButton.icon(
              onPressed: _deferCurrentQuestion,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 52),
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 12),
              ),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: const Text('Conversar sobre isto na próxima consulta',
                  textAlign: TextAlign.center),
            ),
            const SizedBox(height: 8),
            const Text(
              'Esta pergunta ficará em aberto e poderá ser respondida depois, com a profissional.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textPrimary),
            ),
          ],
          _buildQuestionSupport(voiceLabel: 'Ouvir pergunta', hasExplanation: explanation != null),
          _questionNavigation(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final activeOptionsIndex = _messages.lastIndexWhere((message) => !message.isUser);
    return Scaffold(
      backgroundColor: const Color(0xFFF9F6FF),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _showCompletionIntro
                  ? _buildAnimationScene(_PlanAnimationScene.completion)
                  : _awaitingPronouns
                  ? _buildPronounsCard()
                  : _currentQuestion >= 0
                      ? (_showFirstIntro ? _buildAnimationScene(_PlanAnimationScene.welcome) : _showDueIntro ? _buildAnimationScene(_PlanAnimationScene.dueDate) : _showObservationIntro ? _buildAnimationScene(_PlanAnimationScene.observations) : _buildQuestionCard())
                      : ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                itemCount: 1 + _messages.length + (_petitaSearching ? 1 : 0),
                itemBuilder: (context, itemIndex) {
                   if (itemIndex == 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                     _navigationHeader(),
                     Align(alignment: Alignment.centerRight, child: TextButton.icon(
                       onPressed: () => Navigator.pushNamed(context, AppRoutes.planSync),
                       icon: const Icon(Icons.cloud_upload_outlined, size: 19),
                       label: const Text('Sincronizar meu plano'),
                     )),
                   ]);
                   final index = itemIndex - 1;
                  if (_petitaSearching && index == _messages.length) {
                    return _PetitaTypingBubble(dotCount: _typingDots);
                  }
                  final msg = _messages[index];
                  return Column(crossAxisAlignment: msg.isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
                    _PetitaChatBubble(text: msg.textForAccount(signedIn: _auth?.signedIn == true, accountName: _auth?.user?['name']), isUser: msg.isUser,
                      pose: index == 0 && !msg.isUser ? PetitaPose.acenando : PetitaPose.base),
                    if (!msg.isUser && msg.options.isNotEmpty && index == activeOptionsIndex)
                      Padding(
                        padding: const EdgeInsets.only(left: 46, top: 8, bottom: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: msg.options.map((o) {
                            final isSelected = _currentQuestion >= 0 && _questions[_currentQuestion].multiple && _multiSelection.contains(o);
                            final isFinish = o == 'Concluir seleção';
                            final isHelp = o == 'Quero entender melhor';
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _ChoicePill(
                                label: o,
                                icon: isHelp ? Icons.lightbulb_outline_rounded : (isFinish ? Icons.check_circle_outline : _optionIcon(o)),
                                selected: isSelected || (isFinish && _confirmingSelection),
                                primary: isFinish,
                                help: isHelp,
                                onTap: () => _handleOption(o),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                  ]);
                },
              ),
            ),
            // Nos cards de alternativas, nao ocupar a parte inferior
            // da tela com um campo desabilitado e avisos repetidos.
            // O campo reaparece automaticamente quando a usuaria escolhe
            // escrever uma resposta ou retorna ao chat.
            if (!_sceneVisible && (_textInputEnabled || (!_awaitingPronouns && _currentQuestion < 0)))
              _ChatInput(
                controller: _controller,
                focusNode: _inputFocusNode,
                enabled: _textInputEnabled,
                dateInput: _isDppInput,
                errorText: _isDppInput ? _dppError : null,
                onChanged: (_) { setState(() => _dppError = null); },
                onSend: () => _send(),
              ),
          ],
        ),
      ),
    );
  }

  IconData _optionIcon(String label) {
    final s = label.toLowerCase();
    if (s.contains('plano')) return Icons.description_outlined;
    if (s.contains('dúvida') || s.contains('pergunta')) return Icons.chat_bubble_outline;
    if (s.contains('sinais') || s.contains('atenção')) return Icons.warning_amber_rounded;
    if (s.contains('ubs')) return Icons.local_hospital_outlined;
    if (s.contains('esposo') || s.contains('parceiro')) return Icons.favorite_border;
    if (s.contains('mãe')) return Icons.person_outline;
    if (s.contains('doula')) return Icons.volunteer_activism_outlined;
    if (s.contains('familiar')) return Icons.groups_outlined;
    if (s.contains('não')) return Icons.person_off_outlined;
    return Icons.radio_button_unchecked;
  }
}

class _ChatHeader extends StatelessWidget {
  const _ChatHeader({required this.auth, required this.progress,
    required this.currentSection, required this.inPlanFlow,
    required this.currentStep, required this.totalSteps});
  final InstitutionalAuth? auth;
  final double progress;
  final String currentSection;
  final bool inPlanFlow;
  final int currentStep, totalSteps;

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 700;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Padding(
      key: const Key('petita_scroll_header'),
      padding: EdgeInsets.only(bottom: short ? 9 : 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(tooltip: 'Voltar', onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back, color: AppColors.petDarkBlue)),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Petita', style: TextStyle(color: AppColors.petDarkBlue, fontSize: 19, fontWeight: FontWeight.w800)),
            if (!short && !keyboardVisible) const Text('Seu plano de parto, com carinho.',
              style: TextStyle(color: Color(0xFF736681), fontSize: 11)),
          ])),
          if (inPlanFlow) IconButton(tooltip: 'Sincronizar meu plano',
            onPressed: () => Navigator.pushNamed(context, AppRoutes.planSync),
            icon: const Icon(Icons.cloud_upload_outlined, color: AppColors.petDarkBlue)),
          AccountHeaderMenu(auth: auth, color: AppColors.petDarkBlue, roleLabel: 'Plano de parto'),
        ]),
        if (inPlanFlow && !keyboardVisible) ...[
          const SizedBox(height: 4),
          Semantics(label: currentSection, child: Text('Etapa $currentStep de $totalSteps',
            style: const TextStyle(color: Color(0xFF736681), fontSize: 12, fontWeight: FontWeight.w700))),
          const SizedBox(height: 6),
          ClipRRect(borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(value: progress, minHeight: 5,
              backgroundColor: AppColors.softGray,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primaryPink))),
        ],
      ]),
    );
  }
}

class _PetitaPortrait extends StatelessWidget {
  const _PetitaPortrait({super.key, required this.size, this.pose = PetitaPose.base, this.active = false});
  final double size;
  final PetitaPose pose;
  final bool active;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Petita, personagem do aplicativo', image: true,
    child: Container(
      width: size, height: size, padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white,
        boxShadow: [BoxShadow(color: AppColors.primaryPink.withAlpha(28), blurRadius: 7, offset: const Offset(0, 2))]),
      child: ClipOval(child: ColoredBox(color: AppColors.softPink,
        child: PetitaPortraitImage(size: size, pose: pose, active: active))),
    ),
  );
}

class _PetitaSpeaker extends StatelessWidget {
  const _PetitaSpeaker();
  @override
  Widget build(BuildContext context) => const Text.rich(TextSpan(
    text: 'Petita', style: TextStyle(fontSize: 12, color: Color(0xFF8B49BF), fontWeight: FontWeight.w800),
    children: [TextSpan(text: '  • sua guia', style: TextStyle(fontSize: 11, color: Color(0xFF736681), fontWeight: FontWeight.w400))],
  ));
}

class _PetitaSpeechSurface extends StatelessWidget {
  const _PetitaSpeechSurface({super.key, required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
    Container(
      padding: padding,
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: const Color(0xFFE7DCF2)),
        borderRadius: const BorderRadius.only(topLeft: Radius.circular(20), topRight: Radius.circular(20), bottomLeft: Radius.circular(8), bottomRight: Radius.circular(20)),
        boxShadow: [BoxShadow(color: Colors.black.withAlpha(9), blurRadius: 9, offset: const Offset(0, 3))]),
      child: child,
    ),
    Positioned(left: -11, top: 13, child: IgnorePointer(
      child: CustomPaint(key: const Key('petita_speech_tail'), size: const Size(12, 21), painter: _SpeechTailPainter()),
    )),
  ]);
}

class _SpeechTailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..moveTo(size.width, 0)..lineTo(1, size.height / 2)..lineTo(size.width, size.height);
    canvas.drawPath(path, Paint()..color = Colors.white..style = PaintingStyle.fill);
    canvas.drawPath(path, Paint()..color = const Color(0xFFE7DCF2)..style = PaintingStyle.stroke..strokeWidth = 1);
  }
  @override
  bool shouldRepaint(covariant _SpeechTailPainter oldDelegate) => false;
}

class _PetitaChatBubble extends StatelessWidget {
  const _PetitaChatBubble({required this.text, required this.isUser, this.pose = PetitaPose.base});
  final String text;
  final bool isUser;
  final PetitaPose pose;
  @override
  Widget build(BuildContext context) {
    final content = Text(text, style: TextStyle(color: isUser ? Colors.white : AppColors.textPrimary,
      height: 1.35, fontWeight: isUser ? FontWeight.w600 : FontWeight.w400));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!isUser) ...[_PetitaPortrait(size: 40, pose: pose), const SizedBox(width: 12)],
          Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 540),
            child: isUser ? Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              decoration: const BoxDecoration(color: Color(0xFF8741C6), borderRadius: BorderRadius.only(
                topLeft: Radius.circular(20), topRight: Radius.circular(6), bottomLeft: Radius.circular(20), bottomRight: Radius.circular(20))),
              child: content) : _PetitaSpeechSurface(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
                children: [const _PetitaSpeaker(), const SizedBox(height: 6), content])),
          )),
        ]),
    );
  }
}

class _PetitaTypingBubble extends StatelessWidget {
  const _PetitaTypingBubble({required this.dotCount, this.preparingQuestion = false});
  final int dotCount;
  final bool preparingQuestion;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const _PetitaPortrait(size: 40, pose: PetitaPose.pensando), const SizedBox(width: 12),
      Flexible(child: _PetitaSpeechSurface(child: Text.rich(TextSpan(children: [
        TextSpan(text: preparingQuestion ? 'Petita está preparando a próxima pergunta' : 'Petita está buscando uma resposta',
          style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.textPrimary)),
        TextSpan(text: List.filled(dotCount, '.').join(),
          style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.primaryPink)),
      ])))),
    ]),
  );
}

class _ChoicePill extends StatefulWidget {
  const _ChoicePill({required this.label, required this.icon, required this.onTap, this.selected = false, this.primary = false, this.help = false});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;
  final bool primary;
  final bool help;

  @override
  State<_ChoicePill> createState() => _ChoicePillState();
}

class _ChoicePillState extends State<_ChoicePill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final accent = PetitaAppearanceScope.paletteOf(context).accent;
    final selected = widget.selected;
    final primary = widget.primary;
    final help = widget.help;
    final filled = selected || primary;
    final baseFill = selected ? accent : (primary ? PetitaAppearanceScope.paletteOf(context).confirm : (help ? const Color(0xFFFFF0DC) : Colors.white));
    final fillColor = _pressed ? Color.alphaBlend(AppColors.petDarkBlue.withAlpha(32), baseFill) : baseFill;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: widget.onTap,
      onHighlightChanged: (value) {
        if (mounted && _pressed != value) setState(() => _pressed = value);
      },
      child: AnimatedContainer(
        duration: MediaQuery.of(context).disableAnimations ? Duration.zero : Duration(milliseconds: _pressed ? 70 : 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        decoration: BoxDecoration(
          color: fillColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: filled ? fillColor : (help ? const Color(0xFFE6A34E) : accent.withAlpha((255 * 0.7).round()))),
          boxShadow: [BoxShadow(color: Colors.black.withAlpha((255 * 0.025).round()), blurRadius: 6, offset: const Offset(0, 3))],
        ),
        constraints: const BoxConstraints(minHeight: 54),
        child: Row(children: [
          Icon(widget.icon, size: 20,
              color: filled ? Colors.white
                  : (help ? const Color(0xFF8B5D1D) : accent)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.label,
              softWrap: true,
              style: TextStyle(
                fontSize: 15,
                height: 1.3,
                color: filled ? Colors.white
                    : (help ? const Color(0xFF8B5D1D) : AppColors.petDarkBlue),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _DppInputFormatter extends TextInputFormatter {
  const _DppInputFormatter();
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!newValue.composing.isCollapsed) return newValue;
    if (!RegExp(r'^[0-9/]*$').hasMatch(newValue.text)) return oldValue;
    final digits = newValue.text.replaceAll('/', '');
    if (digits.length > 8) return oldValue;
    String formatted = digits;
    if (digits.length > 4) {
      formatted = '${digits.substring(0, 2)}/${digits.substring(2, 4)}/${digits.substring(4)}';
    } else if (digits.length > 2) {
      formatted = '${digits.substring(0, 2)}/${digits.substring(2)}';
    }
    final offset = newValue.selection.extentOffset;
    final before = offset < 0 ? digits.length : newValue.text.substring(0, offset.clamp(0, newValue.text.length).toInt()).replaceAll('/', '').length;
    var caret = before;
    if (before > 2) caret++;
    if (before > 4) caret++;
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: caret.clamp(0, formatted.length).toInt()));
  }
}

class _ChatInput extends StatelessWidget {
  const _ChatInput({required this.controller, required this.focusNode, required this.enabled, required this.onSend,
    required this.dateInput, required this.errorText, required this.onChanged});
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSend;
  final bool dateInput;
  final String? errorText;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final short = MediaQuery.sizeOf(context).height < 700;
    return SafeArea(
      top: false,
      child: Container(
        padding: EdgeInsets.fromLTRB(
            12, 8, 12, keyboardVisible ? 5 : 8),
        color: AppColors.background,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                enabled: enabled,
                minLines: 1,
                maxLines: dateInput ? 1 : 3,
                keyboardType: dateInput ? TextInputType.number : null,
                inputFormatters: dateInput ? const [_DppInputFormatter()] : null,
                autocorrect: !dateInput,
                enableSuggestions: !dateInput,
                onChanged: onChanged,
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(
                  hintText: enabled
                      ? (dateInput ? 'DD/MM/AAAA' : 'Digite sua resposta...')
                      : 'Escolha uma alternativa acima',
                  errorText: errorText,
                  errorMaxLines: 2,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                ),
                onSubmitted: (_) => onSend(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: 'Enviar resposta',
              onPressed: enabled ? onSend : null,
              style: IconButton.styleFrom(
                backgroundColor: enabled ? PetitaAppearanceScope.paletteOf(context).accent : Colors.grey,
                foregroundColor: Colors.white,
                minimumSize: const Size(48, 48),
              ),
              icon: const Icon(Icons.send),
            ),
          ]),
          if (!keyboardVisible && !short) ...[
            const SizedBox(height: 5),
            const Text(
              'Confirme informações de saúde com a equipe da UBS.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11, color: Color(0xFF777777), height: 1.2),
            ),
          ],
        ]),
      ),
    );
  }
}

class _QuestionDialogResult {
  const _QuestionDialogResult({
    required this.category,
    required this.question,
    required this.risk,
    required this.warningSigns,
    required this.urgencyAcknowledged,
    required this.expectedResponseNoticeAccepted,
  });

  final String category;
  final String question;
  final String risk;
  final List<String> warningSigns;
  final bool urgencyAcknowledged;
  final bool expectedResponseNoticeAccepted;
}


class _ConfirmAnonymousSendDialog extends StatefulWidget {
  const _ConfirmAnonymousSendDialog();

  @override
  State<_ConfirmAnonymousSendDialog> createState() => _ConfirmAnonymousSendDialogState();
}

class _ConfirmAnonymousSendDialogState extends State<_ConfirmAnonymousSendDialog> {
  bool _anonymousAck = false;
  bool _responseAck = false;
  bool _ubsAck = false;

  bool get _canSend => _anonymousAck && _responseAck && _ubsAck;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Enviar para a Equipe UBS'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.softPink,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.primaryPink.withAlpha((255 * 0.35).round())),
            ),
            child: const Text(
              'Sua dúvida será encaminhada de forma pseudonimizada. O sistema não envia os campos de identificação ou seu plano completo à equipe. Não escreva nomes, contatos ou documentos no texto da dúvida.',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _anonymousAck,
            onChanged: (v) => setState(() => _anonymousAck = v ?? false),
            title: const Text('Entendi que a dúvida será enviada de forma pseudonimizada e não incluirei identificadores pessoais no texto.'),
          ),
          CheckboxListTile(
            value: _responseAck,
            onChanged: (v) => setState(() => _responseAck = v ?? false),
            title: const Text('Entendi que a resposta não é imediata e depende da disponibilidade da UBS.'),
          ),
        ],
      ),
      actions: [
        CheckboxListTile(value:_ubsAck,onChanged:(v)=>setState(()=>_ubsAck=v==true),title:const Text('Autorizo o envio somente à minha UBS aprovada.')),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(onPressed: _canSend ? () => Navigator.pop(context, true) : null, child: const Text('Enviar')),
      ],
    );
  }
}

class _QuestionToUbsDialog extends StatefulWidget {
  const _QuestionToUbsDialog({required this.categories});

  final List<String> categories;

  @override
  State<_QuestionToUbsDialog> createState() => _QuestionToUbsDialogState();
}

class _QuestionToUbsDialogState extends State<_QuestionToUbsDialog> {
  final _questionController = TextEditingController();
  String _category = 'Plano de Parto';
  String _risk = 'low';
  bool _urgencyAck = false;
  final Set<String> _warningSigns = <String>{};

  static const _warnings = <String>[
    'Sangramento vaginal',
    'Perda de líquido pela vagina',
    'Dor de cabeça intensa ou visão turva',
    'Dor abdominal forte',
    'Febre',
    'Falta de ar importante',
    'Desmaio ou convulsão',
    'Pressão alta',
    'Diminuição dos movimentos do bebê',
  ];

  bool get _canSend => _questionController.text.trim().isNotEmpty && _urgencyAck;

  @override
  void initState() {
    super.initState();
    if (widget.categories.isNotEmpty) _category = widget.categories.first;
  }

  @override
  Widget build(BuildContext context) {
    final highRisk = _risk == 'high' || _warningSigns.isNotEmpty;
    return AlertDialog(
      title: const Text('Verificar dúvida'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.softPink,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.primaryPink.withAlpha((255 * 0.35).round())),
              ),
              child: const Text(
                'Este canal não é atendimento de urgência. As respostas dependem da disponibilidade da UBS e podem não ser imediatas. Em caso de sinais de alerta, procure uma maternidade, pronto atendimento ou serviço de urgência.',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _category,
              items: (widget.categories.isEmpty
                      ? const ['Plano de Parto', 'Sinais de atenção', 'Trabalho de parto', 'Nascimento', 'Cuidados com o bebê', 'Pós-parto', 'Outros']
                      : widget.categories)
                  .map((category) => DropdownMenuItem(value: category, child: Text(category)))
                  .toList(),
              onChanged: (value) => setState(() => _category = value ?? _category),
              decoration: const InputDecoration(labelText: 'Categoria da dúvida'),
            ),
            const SizedBox(height: 12),
            TextField(controller: _questionController, maxLines: 4, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Digite sua dúvida')),
            const SizedBox(height: 12),
            const Text('Como você classifica sua dúvida?', style: TextStyle(fontWeight: FontWeight.w900, color: AppColors.petDarkBlue)),
            RadioGroup<String>(
              groupValue: _risk,
              onChanged: (value) => setState(() => _risk = value ?? _risk),
              child: Column(children: [
                RadioListTile<String>(value: 'low', title: const Text('Baixo risco'), subtitle: const Text('Dúvida geral, educativa ou sobre Plano de Parto.')),
                RadioListTile<String>(value: 'medium', title: const Text('Médio risco'), subtitle: const Text('Estou preocupada, mas sem sinais de urgência.')),
                RadioListTile<String>(value: 'high', title: const Text('Alto risco'), subtitle: const Text('Tenho sintomas importantes ou insegurança sobre procurar atendimento.')),
              ]),
            ),
            const SizedBox(height: 8),
            const Text('Você apresenta algum destes sinais agora?', style: TextStyle(fontWeight: FontWeight.w900, color: AppColors.petDarkBlue)),
            ..._warnings.map((warning) => CheckboxListTile(
                  value: _warningSigns.contains(warning),
                  dense: true,
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      _warningSigns.add(warning);
                    } else {
                      _warningSigns.remove(warning);
                    }
                  }),
                  title: Text(warning),
                )),
            if (highRisk)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFFFF3E8), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.petOrange)),
                child: const Text('Atenção: se você marcou alto risco ou algum sinal de alerta, este canal pode não ser adequado. Procure atendimento presencial imediatamente se precisar de avaliação rápida.', style: TextStyle(fontWeight: FontWeight.w900, color: AppColors.petDarkBlue)),
              ),
            CheckboxListTile(value: _urgencyAck, onChanged: (v) => setState(() => _urgencyAck = v ?? false), title: const Text('Entendi que este canal não é para urgências.')),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _canSend
              ? () => Navigator.pop(
                    context,
                    _QuestionDialogResult(category: _category, question: _questionController.text.trim(), risk: _risk, warningSigns: _warningSigns.toList(), urgencyAcknowledged: _urgencyAck, expectedResponseNoticeAccepted: false),
                  )
              : null,
          child: const Text('Continuar'),
        ),
      ],
    );
  }
}
