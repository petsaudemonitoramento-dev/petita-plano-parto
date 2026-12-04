import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../../config/app_routes.dart';
import '../../services/institutional/runtime.dart';
import '../../services/institutional/auth_transport.dart';
import '../../services/institutional/plan_sync_controller.dart';
import '../../services/storage_service.dart';
import '../../services/neon_api_client.dart';
import '../../widgets/section_card.dart';
import '../../widgets/account_header_menu.dart';

class _ActionCancelled implements Exception {}

class InstitutionalAccountScreen extends StatefulWidget {
  final InstitutionalRuntime? runtime;
  final bool professional, syncOnly, adminEntry;
  const InstitutionalAccountScreen({super.key, this.runtime, this.professional = false, this.syncOnly = false, this.adminEntry = false});
  @override
  State<InstitutionalAccountScreen> createState() =>
      _InstitutionalAccountScreenState();
}

class _InstitutionalAccountScreenState extends State<InstitutionalAccountScreen>
    with WidgetsBindingObserver {
  final _name = TextEditingController(), _email = TextEditingController();
  final _password = TextEditingController(), _otp = TextEditingController();
  final _choices = <String, bool>{};
  static const _unregisteredUbs = '__not_registered__';
  bool _consentKnown = false, _ubsKnown = false, _ubsChoiceSaved = false;
  bool get _acceptedAll => _choices.length == 6 && _choices.values.every((v) => v);
  String? get _approvedUbs => _profile?['ubs_code'] as String?;
  bool get _hasPendingUbs => _requests.any((r) => r['status'] == 'pending');
  InstitutionalRuntime? get _runtime =>
      widget.runtime ?? InstitutionalRuntime.instance;
  Map<String, dynamic>? _profile;
  bool get _canAdmin => _profile?['role'] == 'admin' || _profile?['admin_scope'] == 'local';
  List<Map<String, dynamic>> _plans = [], _units = [], _requests = [];
  bool _busy = false, _googleAvailable = false;
  bool _showPassword = false;
  String _mode = 'login';
  bool _routeRead = false, _resetRequested = false;
  bool _manage = false, _autoEnter = false;
  String? _localEmail, _localUbs;
  bool _localPrefill = false;
  String? _message, _ubs, _loadedSubject;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _run(() async {
      try {
        final local = widget.professional ? null : await StorageService().loadProfile().timeout(const Duration(seconds: 5));
        if (mounted && local != null) {
          _name.text = local.name;
          _email.text = local.email;
          _localEmail = local.email;
          _localUbs = local.ubsCode;
          _localPrefill = true;
        }
      } catch (_) { /* Do not overwrite local storage or prevent account access. */ }
      if (widget.professional && _runtime != null && kIsWeb) {
        final available = await _runtime!.auth.googleAvailable();
        if (mounted) setState(() => _googleAvailable = available);
      }
      await _load();
      if (mounted && _autoEnter && !_manage && _runtime?.auth.signedIn == true) await _openDestination();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeRead) return;
    _routeRead = true;
    final arg = ModalRoute.of(context)?.settings.arguments;
    if (arg == 'signup') _mode = 'signup';
    _manage = arg == 'manage';
    _autoEnter = (arg == 'login' || (widget.professional && arg == null)) && !widget.syncOnly;
  }

  void _switchMode(String mode) {
    setState(() {
      _mode = mode;
      _resetRequested = false;
      _showPassword = false;
      _message = null;
      _password.clear();
      _otp.clear();
    });
  }

  bool _validEmail() => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_email.text.trim());

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _otp.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_busy &&
        _runtime?.auth.signedIn == true) {
      _run(() async {
        await _runtime!.sync.retryPending();
        await _load();
      }, success: 'Conexão verificada.');
    }
  }

  Future<void> _load() async {
    final runtime = _runtime;
    if (runtime == null) return;
    await runtime.auth.restore();
    if (!mounted) return;
    final subject = runtime.auth.signedIn ? runtime.auth.subject : null;
    if (_loadedSubject != subject || subject == null) {
      setState(() {
        _profile = null;
        _plans = [];
        _units = [];
        _requests = [];
        _choices.clear();
        _ubs = null;
        _consentKnown = false;
        _ubsKnown = false;
        _ubsChoiceSaved = false;
        _loadedSubject = subject;
      });
    }
    if (subject == null) return;
    List<Map<String, dynamic>> rows;
    if (widget.adminEntry) {
      // Existing local/global profiles must never be enrolled as new global admins.
      try {
        rows = await runtime.api.loadProfile();
      } on NeonApiException catch (e) {
        if (e.status != 403) rethrow;
        await runtime.api.enrollAdminCandidate();
        rows = await runtime.api.loadProfile();
      }
    } else {
      if (_profile == null) {
        if (widget.professional) { await runtime.api.enrollProfessionalProfile(); }
        else { await runtime.api.enrollProfile(); }
      }
      rows = await runtime.api.loadProfile();
    }
    if (!mounted || runtime.auth.subject != subject) return;
    setState(() => _profile = rows.single);
    if (rows.single['role'] != 'patient' || widget.professional) return;
    var failed = false;
    // Refresh independent sections without clearing the entire account.
    await Future.wait<void>([
      () async {
        try {
          await runtime.sync.refreshConsent();
          if (mounted && runtime.auth.subject == subject) {
            setState(() => _consentKnown = true);
          }
        } catch (_) {
          failed = true;
          if (mounted && runtime.auth.subject == subject) {
            setState(() => _consentKnown = false);
          }
        }
      }(),
      () async {
        try {
          final plans = await runtime.api.listPlans();
          if (mounted && runtime.auth.subject == subject) {
            setState(() => _plans = plans);
          }
        } catch (_) { failed = true; }
      }(),
      () async {
        try {
          final units = await runtime.api.listUbs();
          final requests = await runtime.api.listMyUbsRequests();
          String? preference;
          bool choiceSaved = false;
          try {
            choiceSaved = (await runtime.api.getUbsPreference()).isNotEmpty;
          } catch (_) { /* Older API or network failure; never grants access. */ }
          try {
            preference = await runtime.sync.vault.read('petita.ubs.preference:$subject');
          } catch (_) { /* Local preference is optional. */ }
          if (!mounted || runtime.auth.subject != subject) return;
          setState(() {
            _units = units;
            _requests = requests;
            _ubsKnown = true;
            _ubsChoiceSaved = choiceSaved || preference == _unregisteredUbs;
            if (_approvedUbs != null) {
              _ubs = _approvedUbs;
            } else if (_ubs == null && !_hasPendingUbs) {
              if (_ubsChoiceSaved) {
                _ubs = _unregisteredUbs;
              } else if (_localEmail != null &&
                  '${runtime.auth.user?['email']}'.toLowerCase() == _localEmail!.toLowerCase() &&
                  units.any((u) => u['code'] == _localUbs)) {
                _ubs = _localUbs;
              }
            }
            if (_hasPendingUbs && _ubs == _unregisteredUbs) _ubs = null;
          });
        } catch (_) {
          failed = true;
          if (mounted && runtime.auth.subject == subject) {
            setState(() => _ubsKnown = false);
          }
        }
      }(),
    ]);
    if (failed) throw const NeonApiException(503);
  }

  Future<void> _enterConversation() async {
    if (!mounted || widget.professional) return;
    final runtime = _runtime;
    if (runtime == null || !runtime.auth.signedIn) return;
    if (_profile?['role'] == 'patient' && _ubsKnown &&
        _approvedUbs == null && _requests.isEmpty && !_ubsChoiceSaved) {
      String? selected = _units.any((u) => u['code'] == _ubs) ? _ubs : null;
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
          title: const Text('Qual é sua UBS?'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Escolha sua unidade de saúde uma única vez. Isso permite solicitar acesso ao envio de dúvidas para a equipe.'),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: selected,
                decoration: const InputDecoration(labelText: 'Sua UBS'),
                items: [
                  ..._units.map((u) => DropdownMenuItem<String>(value: u['code'] as String, child: Text('${u['name']}', overflow: TextOverflow.ellipsis))),
                  const DropdownMenuItem(value: _unregisteredUbs, child: Text('Minha UBS não está cadastrada', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (value) => update(() => selected = value),
              ),
              const SizedBox(height: 8),
              Text(selected == _unregisteredUbs
                ? 'Você poderá usar e sincronizar seu plano normalmente. O envio de dúvidas à UBS ficará indisponível.'
                : 'A equipe só receberá suas dúvidas depois que a administração aprovar o vínculo. Você pode usar o plano enquanto aguarda.'),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Voltar')),
            FilledButton(onPressed: selected == null ? null : () => Navigator.pop(ctx, selected), child: const Text('Continuar')),
          ],
        )),
      );
      if (choice == null || !mounted) return;
      if (choice == _unregisteredUbs) {
        await runtime.api.saveNoUbsPreference();
        await _chooseUbs(choice);
        _ubsChoiceSaved = true;
      } else {
        if (!_units.any((u) => u['code'] == choice)) throw const NeonApiException(400);
        await runtime.api.requestPatientUbs(choice, newOperationId());
        _ubs = choice;
      }
    }
    if (mounted) Navigator.pushNamedAndRemoveUntil(context, AppRoutes.chat, (route) => route.isFirst);
  }

  Future<void> _finishLogin() async {
    try {
      await _load();
    } catch (_) {
      // A partial profile/connection failure must be shown; don't force onboarding.
      if (_profile == null) rethrow;
    }
    if (!widget.syncOnly) await _openDestination();
  }

  Future<void> _openDestination() async {
    if (!mounted || _runtime?.auth.signedIn != true) return;
    final role = _profile?['role'];
    if (widget.adminEntry && !_canAdmin) return;
    if (role == 'admin' || role == 'ubs_team' || role == 'professional_pending') {
      Navigator.pushNamedAndRemoveUntil(context, (role == 'admin' || (widget.adminEntry && _canAdmin)) ? AppRoutes.admin : AppRoutes.ubs, (route) => route.isFirst);
    } else if (role == 'patient' && !widget.professional) {
      await _enterConversation();
    }
  }

  Future<void> _recoverPassword(InstitutionalRuntime runtime) async {
    final email = runtime.auth.user?['email'] as String?;
    if (email == null || email.isEmpty) throw const NeonApiException(400);
    if (!await _confirm('Alterar senha', 'Enviaremos um código de recuperação ao e-mail da sua conta.')) throw _ActionCancelled();
    await runtime.auth.requestReset(email);
    if (!mounted) return;
    final code = TextEditingController(), password = TextEditingController();
    try {
      final result = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Nova senha'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Código recebido por e-mail')),
          TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Nova senha (8 caracteres ou mais)')),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Salvar'))],
      ));
      if (result != true) throw _ActionCancelled();
      if (code.text.trim().isEmpty || password.text.length < 8) throw const NeonApiException(400);
      await runtime.auth.reset(email, code.text, password.text);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Senha alterada. Use a nova senha no próximo acesso.')));
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      code.dispose(); password.dispose();
    }
  }

  Future<void> _syncPlan(InstitutionalRuntime runtime) async {
    if (!_consentKnown) {
      await runtime.sync.refreshConsent();
      if (mounted) setState(() => _consentKnown = true);
      return;
    }
    final owner = await runtime.sync.vault.read('petita.local-plan.owner');
    final subject = runtime.auth.subject;
    if (subject == null || (owner != null && owner != subject)) throw PlanConflict();
    final localAnswers = await StorageService().loadAnswers();
    if (owner == null && localAnswers.isNotEmpty) {
      if (!await _confirm('Vincular este plano?', 'Confirme que o plano salvo neste aparelho pertence a você. Ele será vinculado à conta online atual, mediante sua autorização de sincronização.')) throw _ActionCancelled();
      if (runtime.auth.subject != subject) throw PlanConflict();
    }
    if (!runtime.sync.consentActive) {
      if (!_acceptedAll) throw const NeonApiException(400);
      await runtime.sync.grantConsent(_choices);
      if (mounted) setState(() => _choices.clear());
    }
    if (runtime.auth.subject != subject) throw PlanConflict();
    final answers = await StorageService().loadAnswers();
    final hadPending = runtime.sync.pending;
    if (answers.isNotEmpty || hadPending) {
      if (answers.isEmpty) {
        await runtime.sync.retryPending();
      } else {
        await runtime.sync.synchronize(answers);
      }
      final plans = await runtime.api.listPlans();
      if (mounted) setState(() => _plans = plans);
    }
    if (mounted) {
      setState(() => _consentKnown = true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        answers.isEmpty && !hadPending ? 'Sincronização ativada. Seu plano poderá ser salvo online quando estiver preenchido.' : 'Plano salvo online com sucesso.',
      )));
    }
  }

  Future<void> _openLocalProfile() async {
    final user = _runtime?.auth.user;
    final data = <String, String>{};
    if (_profile?['role'] == 'patient' && user != null) {
      if (user['name'] is String) data['name'] = user['name'] as String;
      if (user['email'] is String) data['email'] = user['email'] as String;
      if (_approvedUbs != null) data['ubsCode'] = _approvedUbs!;
    }
    await Navigator.pushNamed(context, AppRoutes.profile, arguments: data);
    if (!mounted) return;
    try {
      final local = await StorageService().loadProfile().timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _localEmail = local?.email;
        _localUbs = local?.ubsCode;
        _localPrefill = local != null;
        if (local != null && _runtime?.auth.signedIn != true) {
          _name.text = local.name;
          _email.text = local.email;
        }
        if (_approvedUbs == null && !_hasPendingUbs && _ubs != _unregisteredUbs &&
            local != null && local.email.toLowerCase() == '${_runtime?.auth.user?['email']}'.toLowerCase() &&
            _units.any((u) => u['code'] == local.ubsCode)) {
          _ubs = local.ubsCode;
        }
      });
    } catch (_) { /* Local editing remains accessible without a network connection. */ }
  }

  Future<void> _chooseUbs(String? value) async {
    setState(() => _ubs = value);
    final runtime = _runtime;
    final subject = runtime?.auth.subject;
    if (runtime == null || subject == null) return;
    try {
      final key = 'petita.ubs.preference:$subject';
      if (value == _unregisteredUbs) {
        await runtime.sync.vault.write(key, _unregisteredUbs);
      } else {
        await runtime.sync.vault.delete(key);
      }
    } catch (_) { /* Selection still works this visit; no fake link is sent. */ }
  }

  String _safe(Object error) {
    if (widget.professional && error is NeonApiException) {
      return 'Não foi possível confirmar o acesso profissional. Verifique sua conexão e tente novamente.';
    }
    if (error is InstitutionalAuthException || error is PlanConflict)
      return '$error';
    if (error is NeonApiException && error.status == 409)
      return 'A operação mudou em outro acesso. Seus dados locais foram mantidos. Atualize e confira as versões.';
    if (_runtime?.auth.signedIn == true && _profile == null) {
      return 'Você entrou na sua conta, mas ainda não conseguimos carregar o perfil online. Seu plano neste aparelho está seguro. Toque em Tentar carregar perfil novamente ou continue sem internet.';
    }
    return 'Não foi possível concluir a operação. O plano local foi mantido. Tente novamente quando houver conexão.';
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) setState(() => _message = success);
    } on _ActionCancelled {
      /* No success message for a cancelled operation. */
    } catch (e) {
      if (mounted) {
        setState(() => _message = _safe(e));
        if (_profile != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_safe(e))));
        }
      }
    } finally {
      if (mounted) {
        _password.clear();
        _otp.clear();
        setState(() { _busy = false; _showPassword = false; });
      }
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) =>
              AlertDialog(title: Text(title), content: Text(message), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancelar')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Confirmar')),
              ])) ??
      false;
  Widget _button(String label, Future<void> Function() action,
          {String? success}) =>
      Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton(
              onPressed: _busy ? null : () => _run(action, success: success),
              child: Text(label)));
  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    final screen = Scaffold(
        appBar: AppBar(title: Text(widget.professional ? (_manage ? 'Configurações da conta' : widget.adminEntry ? 'Acesso administrativo' : 'Acesso profissional') : widget.syncOnly ? 'Meu plano online' : 'Minha conta'), actions: [
          if (runtime?.auth.signedIn == true) AccountHeaderMenu(auth: runtime!.auth, professional: widget.professional, busy: _busy,
            onManage: () => setState(() => _manage = true), onEdit: widget.professional ? null : _openLocalProfile,
            onRefresh: () => _run(_load, success: 'Situação atualizada.'),
            roleLabel: _profile?['role'] == 'admin' ? 'Administração PET Saúde' : widget.professional ? 'Equipe UBS' : 'Plano de parto'),
        ]),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(20), children: [
          if (runtime?.auth.signedIn != true && !widget.syncOnly) ...[
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Image.asset('assets/images/pet_saude_avatar.png', width: 42, height: 42),
              const SizedBox(width: 12),
              Flexible(child: Column(children: [
                const Text('Petita', textAlign: TextAlign.center, style: TextStyle(fontSize: 29, fontWeight: FontWeight.w500, letterSpacing: .15, color: Color(0xFF4E237F))),
                Text(widget.adminEntry ? 'Administração' : widget.professional ? 'Equipe de saúde' : 'Seu espaço de cuidado', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFF6F617F))),
              ])),
              const SizedBox(width: 12),
              Image.asset('assets/images/ufcg_avatar.png', width: 42, height: 42),
            ]),
            const SizedBox(height: 20),
          ],
          if (runtime == null)
            const SectionCard(
                child: Text(
                    'A conexão institucional ainda não está disponível nesta versão. O plano offline continua disponível.')),
          if (_message != null)
            SectionCard(
                child: Semantics(liveRegion: true, child: Text(_message!))),
          if (_busy)
            const LinearProgressIndicator(
                semanticsLabel: 'Concluindo operação'),
          if (runtime != null) ...[
            if (widget.syncOnly && runtime.auth.signedIn && _profile == null)
              _button('Tentar carregar perfil novamente', _load),
            if (widget.syncOnly && !runtime.auth.signedIn)
              const SectionCard(child: Text('Entre em sua conta para salvar ou recuperar seu plano online. O plano local continua disponível.')),
            if (!runtime.auth.signedIn)
              SectionCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_mode == 'login')
                    Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      Container(width: 48, height: 48,
                        decoration: BoxDecoration(color: const Color(0xFFF2E7FF), borderRadius: BorderRadius.circular(18)),
                        child: const Icon(Icons.lock_outline, color: Color(0xFF7133B6), size: 28)),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Entrar', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(widget.professional ? 'Acesse sua conta para continuar' : 'Entre para salvar seu plano online', style: const TextStyle(color: Color(0xFF6F617F), fontSize: 13)),
                      ])),
                    ])
                  else ...[
                  Text(
                    _mode == 'signup' ? (widget.professional ? 'Etapa 1 de 2 • Criar conta profissional' : 'Crie sua conta') : _mode == 'reset' ? 'Recupere sua senha' : 'Entre na sua conta',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(_mode == 'signup'
                      ? (widget.professional ? (widget.adminEntry ? 'Crie sua identidade de acesso. A habilitação administrativa será realizada separadamente pela instituição.' : 'Crie sua conta profissional e escolha a UBS onde atua. A administração precisa aprovar sua solicitação.') : 'Ative sua conta online para guardar uma cópia do plano e acessar serviços da UBS. Você pode continuar usando a Petita sem internet.')
                      : _mode == 'reset'
                          ? 'Informe o e-mail da sua conta para receber um código de recuperação.'
                          : (widget.professional ? (widget.adminEntry ? 'Use sua conta Google ou seu e-mail. O acesso administrativo depende de habilitação institucional.' : 'Use sua conta Google ou seu e-mail. O acesso à equipe depende da aprovação institucional.') : 'Use o e-mail e a senha da sua conta online. Seu plano salvo neste aparelho continua disponível.')),
                  ],
                  if (widget.professional && _mode == 'login') ...[
                    const SizedBox(height: 12),
                    if (_googleAvailable)
                      OutlinedButton.icon(
                        key: const Key('petita_google_auth'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF202124),
                          minimumSize: const Size.fromHeight(58),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          side: const BorderSide(color: Color(0xFFDADCE0)),
                        ),
                        icon: const SizedBox(width: 22, height: 22, child: CustomPaint(painter: _GoogleMark())),
                        onPressed: _busy ? null : () => _run(() async {
                          await runtime.auth.startGoogle(admin: widget.adminEntry);
                        }),
                        label: const Text('Continuar com Google', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      )
                    else
                      const Text('A opção Google será disponibilizada neste ambiente após a validação. Por enquanto, use e-mail e senha.'),
                    if (_googleAvailable) ...[
                      const SizedBox(height: 14),
                      const Row(children: [Expanded(child: Divider()), Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('ou entre com e-mail e senha', style: TextStyle(fontSize: 12))), Expanded(child: Divider())]),
                    ],
                  ],
                  if (_localPrefill && _mode == 'signup') ...[
                    const SizedBox(height: 12),
                    const Text('Aproveitamos seu nome e e-mail do cadastro neste aparelho. Confira se estão corretos.'),
                  ],
                  const SizedBox(height: 16),
                  if (_mode == 'signup') ...[
                    TextField(controller: _name, textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(labelText: widget.professional ? 'Nome do profissional' : 'Seu nome')),
                    const SizedBox(height: 12),
                  ],
                  TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                      autocorrect: false, decoration: const InputDecoration(labelText: 'E-mail', hintText: 'Digite seu e-mail', prefixIcon: Icon(Icons.mail_outline))),
                  if (_mode != 'reset' || _resetRequested) ...[
                    const SizedBox(height: 12),
                    if (_mode == 'reset') ...[
                      TextField(controller: _otp, keyboardType: TextInputType.number,
                          autocorrect: false, enableSuggestions: false,
                          decoration: const InputDecoration(labelText: 'Código recebido por e-mail')),
                      const SizedBox(height: 12),
                    ],
                    TextField(controller: _password, obscureText: !_showPassword,
                        enableSuggestions: false, autocorrect: false,
                        decoration: InputDecoration(
                          labelText: _mode == 'reset' ? 'Nova senha' : 'Senha',
                          hintText: 'Digite sua senha',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            tooltip: _showPassword ? 'Ocultar senha' : 'Mostrar senha',
                            onPressed: _busy ? null : () => setState(() => _showPassword = !_showPassword),
                            icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          ),
                          helperText: _mode == 'signup' || _mode == 'reset' ? 'Use pelo menos 8 caracteres.' : null)),
                  ],
                  const SizedBox(height: 8),
                  if (_mode == 'signup') ...[
                    _button('Criar minha conta', () async {
                      if (_name.text.trim().isEmpty || !_validEmail() || _password.text.length < 8) {
                        setState(() => _message = 'Informe seu nome, um e-mail válido e uma senha de pelo menos 8 caracteres.');
                        throw _ActionCancelled();
                      }
                      final email = _email.text.trim(), password = _password.text;
                      await runtime.auth.signup(_name.text, email, password);
                      if (!mounted) return;
                      setState(() {
                        _mode = 'login';
                        _message = 'Conta criada. Agora vamos entrar com seus dados.';
                      });
                      try {
                        await runtime.auth.login(email, password);
                      } catch (_) {
                        if (mounted) setState(() => _message = 'Sua conta foi criada. Digite sua senha e toque em Entrar para continuar.');
                        throw _ActionCancelled();
                      }
                      await _finishLogin();
                    }, success: widget.professional ? 'Conta criada. Escolha sua UBS para solicitar acesso.' : 'Conta criada e perfil carregado. Que bom ter você na Petita!'),
                    TextButton(onPressed: _busy ? null : () => _switchMode('login'),
                        child: const Text('Já tenho uma conta')),
                  ] else if (_mode == 'login') ...[
                    Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _busy ? null : () => _switchMode('reset'),
                        child: const Text('Esqueci minha senha'))),
                    _button('Entrar', () async {
                      if (!_validEmail() || _password.text.isEmpty) {
                        setState(() => _message = 'Informe seu e-mail e sua senha.');
                        throw _ActionCancelled();
                      }
                      await runtime.auth.login(_email.text, _password.text);
                      await _finishLogin();
                    }, success: 'Você entrou na sua conta.'),
                    const SizedBox(height: 10),
                    const Divider(),
                    OutlinedButton.icon(onPressed: _busy ? null : () => _switchMode('signup'),
                        icon: const Icon(Icons.person_add_outlined),
                        label: const Text('Criar conta')),
                    if (widget.professional) ...[
                      const SizedBox(height: 14),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.verified_user_outlined, size: 18, color: Color(0xFF6F617F)),
                        const SizedBox(width: 8),
                        Expanded(child: Text(widget.adminEntry ? 'Acesso administrativo restrito a pessoas autorizadas pela instituição.' : 'Acesso destinado a profissionais autorizados pela instituição.', style: const TextStyle(fontSize: 12, color: Color(0xFF6F617F)))),
                      ]),
                    ],
                  ] else ...[
                    if (!_resetRequested)
                      _button('Enviar código de recuperação', () async {
                        if (!_validEmail()) {
                          setState(() => _message = 'Informe um e-mail válido.');
                          throw _ActionCancelled();
                        }
                        await runtime.auth.requestReset(_email.text.trim());
                        if (mounted) setState(() => _resetRequested = true);
                      }, success: 'Se houver uma conta cadastrada, o código chegará ao seu e-mail.')
                    else
                      _button('Salvar nova senha', () async {
                        if (!_validEmail() || _otp.text.trim().isEmpty || _password.text.length < 8) {
                          setState(() => _message = 'Informe o código recebido e uma nova senha de pelo menos 8 caracteres.');
                          throw _ActionCancelled();
                        }
                        await runtime.auth.reset(_email.text, _otp.text, _password.text);
                        if (mounted) _switchMode('login');
                      }, success: 'Senha alterada. Entre com a nova senha.'),
                    TextButton(onPressed: _busy ? null : () => _switchMode('login'),
                        child: const Text('Voltar para entrar')),
                  ],
                ])),
            if (runtime.auth.signedIn && !widget.syncOnly && (_profile == null || widget.professional || !_manage))
              SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_profile == null) ...[
                  const Text('Ainda não foi possível confirmar seu perfil.'),
                  _button('Tentar carregar perfil novamente', () async { await _load(); if (!_manage) await _openDestination(); }),
                ] else if (widget.professional) ...[
                  Text(_profile?['role'] == 'admin_pending' ? 'Solicitação administrativa em análise' : _profile?['role'] == 'admin' ? 'Administração geral' : widget.adminEntry && _canAdmin ? 'Administração da UBS' : _profile?['role'] == 'ubs_team' ? 'Equipe UBS' : _profile?['role'] == 'professional_pending' ? (widget.adminEntry ? 'Acesso administrativo ainda não habilitado' : 'Etapa 2 de 2 • Solicitar acesso à UBS') : 'Esta conta é de gestante', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                  const SizedBox(height: 8),
                  Text(_profile?['role'] == 'admin_pending' ? 'Sua solicitação de administração geral foi registrada. Apenas um administrador geral autorizado pode aprová-la. Use Atualizar para consultar a situação.' : widget.adminEntry && !_canAdmin ? 'Sua conta não possui permissão administrativa. Solicite à coordenação do PET Saúde a habilitação institucional desta identidade. Entrar com Google não libera permissões.' : _profile?['role'] == 'patient' ? 'Use uma conta profissional com outro e-mail.' : 'Sua conta está conectada. Consulte as informações e opções no ícone do cabeçalho.'),
                  if (_manage) ...[
                    const SizedBox(height: 12),
                    const Text('Para alterar o nome ou e-mail institucional, solicite a atualização à administração.'),
                    OutlinedButton.icon(onPressed: _busy ? null : () => _run(() => _recoverPassword(runtime)), icon: const Icon(Icons.lock_outline), label: const Text('Alterar senha')),
                  ],
                ] else if (_profile?['role'] == 'patient')
                  _button('Conversar com a Petita', _enterConversation),
              ])),
            if (!widget.professional && _profile?['role'] == 'patient' && runtime.auth.signedIn) ...[
              if (widget.syncOnly) SectionCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    const Text('Sincronização online opcional',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const Text(
                        'Você pode continuar sem sincronizar. O envio pode incluir informações pessoais e de saúde deste plano e ficará associado à conta institucional acima.'),
                    if (_consentKnown && !runtime.sync.consentActive) Material(
                      type: MaterialType.transparency,
                      child: Column(children: [
                        for (final item in (const {
                          'terms': 'Li os Termos de Uso',
                          'privacy': 'Li a Política de Privacidade',
                          'responsibility':
                              'Li o aviso de responsabilidade em saúde',
                          'planScience': 'Li a ciência do Plano de Parto',
                          'healthData':
                              'Concordo com o tratamento das informações de saúde fornecidas',
                          'onlineSync':
                              'Autorizo a sincronização online deste plano'
                        }).entries)
                          CheckboxListTile(
                              value: _choices[item.key] ?? false,
                              onChanged: _busy
                                  ? null
                                  : (v) => setState(
                                      () => _choices[item.key] = v == true),
                              title: Text(item.value)),
                      ]),
                    ),
                    if (_consentKnown && !runtime.sync.consentActive)
                      TextButton(
                        onPressed: () => Navigator.pushNamed(context, AppRoutes.privacy),
                        child: const Text('Ler documentos de privacidade')),
                    const SizedBox(height: 8),
                    Text(!_consentKnown
                        ? 'Não foi possível confirmar a situação online.'
                        : runtime.sync.consentActive
                            ? 'Sincronização ativada'
                            : 'Sincronização desativada',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (_consentKnown && !runtime.sync.consentActive && !_acceptedAll)
                      const Text('Marque todos os itens para autorizar a sincronização.'),
                    if (runtime.sync.pending && _consentKnown && runtime.sync.consentActive)
                      const Text('Há um envio pendente. Seus dados continuam salvos neste aparelho.'),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _busy || (_consentKnown && !runtime.sync.consentActive && !_acceptedAll)
                          ? null
                          : () => _run(() => _syncPlan(runtime)),
                      child: Text(!_consentKnown
                          ? 'Verificar conexão'
                          : !runtime.sync.consentActive
                              ? 'Autorizar e sincronizar'
                              : runtime.sync.pending
                                  ? 'Tentar sincronizar novamente'
                                  : 'Sincronizar meu plano')),
                    if (_consentKnown && runtime.sync.consentActive)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _run(() async {
                          if (!await _confirm('Desativar sincronização?',
                              'Novos envios serão bloqueados. Isso não apaga automaticamente os registros já enviados.')) {
                            throw _ActionCancelled();
                          }
                          await runtime.sync.withdrawConsent();
                          if (mounted) setState(() => _choices.clear());
                        }, success: 'Sincronização desativada.'),
                        child: const Text('Desativar sincronização')),
                  ])),
              if (widget.syncOnly) SectionCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    const Text('Planos da sua conta', style: TextStyle(fontWeight: FontWeight.bold)),
                    if (_plans.isEmpty) const Text('Nenhum plano online disponível.'),
                    for (final plan in _plans)
                      _button('Recuperar plano — revisão ${plan['revision']}',
                          () async {
                        if (!await _confirm('Recuperar plano salvo?',
                            'A versão da nuvem substituirá o plano aberto. Uma cópia local protegida será guardada antes da alteração.'))
                          throw _ActionCancelled();
                        await runtime.sync.restorePlan(plan['id'] as String,
                            confirmedReplace: true);
                      },
                          success:
                              'Plano recuperado. Abra Meu Plano de Parto para revisar e gerar o PDF.'),
                  ])),
              if (!widget.syncOnly) SectionCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    const Text('Sua UBS de referência', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    if (!_ubsKnown)
                      const Text('Não foi possível verificar sua UBS. Atualize a conta.')
                    else if (_approvedUbs != null)
                      Text('Vínculo aprovado: ${_units.where((u) => u['code'] == _approvedUbs).map((u) => u['name']).firstOrNull ?? _approvedUbs}')
                    else if (_hasPendingUbs)
                      const Text('Seu vínculo está em análise. Você pode sincronizar o plano, mas só poderá enviar dúvidas após a aprovação.')
                    else ...[
                      const Text('Escolha sua UBS para solicitar acesso ao envio de dúvidas. Esta escolha é opcional.'),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey(_ubs),
                        isExpanded: true,
                        initialValue: _ubs == _unregisteredUbs || _units.any((u) => u['code'] == _ubs) ? _ubs : null,
                        decoration: const InputDecoration(labelText: 'Selecione sua UBS'),
                        items: [
                          ..._units.map((u) => DropdownMenuItem(
                              value: u['code'] as String,
                              child: Text('${u['name']}', overflow: TextOverflow.ellipsis))),
                          const DropdownMenuItem(value: _unregisteredUbs, child: Text('Minha UBS não está cadastrada', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: _busy ? null : (value) => _run(() async {
                          if (value == _unregisteredUbs) {
                            await runtime.api.saveNoUbsPreference();
                            _ubsChoiceSaved = true;
                          }
                          await _chooseUbs(value);
                        })),
                      if (_ubs == _unregisteredUbs)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Icon(Icons.info_outline),
                              SizedBox(width: 10),
                              Expanded(child: Text('Você pode salvar e sincronizar seu plano online normalmente. O envio de dúvidas à equipe ficará indisponível até que sua UBS esteja cadastrada e seu vínculo seja aprovado.')),
                            ]),
                          ),
                        )
                      else if (_units.any((u) => u['code'] == _ubs))
                        _button('Solicitar vínculo à UBS', () async {
                          if (!_units.any((u) => u['code'] == _ubs)) throw const NeonApiException(400);
                          await runtime.api.requestPatientUbs(_ubs!, newOperationId());
                          await _load();
                        }, success: 'Solicitação enviada. Aguarde a aprovação do vínculo.'),
                    ],
                    for (final request in _requests)
                      Text('Solicitação ${_units.where((u) => u['code'] == request['ubs_code']).map((u) => u['name']).firstOrNull ?? request['ubs_code']}: ${switch (request['status']) {'pending' => 'Em análise', 'approved' => 'Aprovada', 'rejected' => 'Recusada', 'revoked' => 'Revogada', _ => 'Situação indisponível'}}'),
                  ])),
            ],
            if (widget.professional && runtime.auth.signedIn &&
                ((widget.adminEntry && _canAdmin) ||
                 (!widget.adminEntry && ['admin', 'ubs_team', 'professional_pending'].contains(_profile?['role']))))
              _button((widget.adminEntry && _canAdmin) || _profile?['role'] == 'admin' ? 'Abrir administração' : _profile?['role'] == 'ubs_team' ? 'Abrir painel da equipe' : 'Escolher minha UBS', () async {
                await _openDestination();
              }),
          ],
          if (!widget.professional && !widget.syncOnly)
            SectionCard(child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Perfil neste aparelho', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(runtime?.auth.signedIn == true ? 'Atualize os dados do seu plano de parto e suas preferências neste dispositivo.' : 'O plano de parto funciona mesmo sem conta ou internet.'),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _openLocalProfile,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Editar meus dados')),
              ],
            )),
        ])));
    if (widget.professional) return screen;
    final theme = Theme.of(context);
    const purple = Color(0xFF8054AD);
    const surface = Color(0xFFFBF8FD);
    return Theme(data: theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(primary: purple),
      scaffoldBackgroundColor: surface,
      appBarTheme: const AppBarTheme(backgroundColor: surface, foregroundColor: purple, centerTitle: true),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        backgroundColor: purple, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
    ), child: screen);
  }
}


// Multicolour Google G, rendered locally without a network image or dependency.
class _GoogleMark extends CustomPainter {
  const _GoogleMark();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 18, size.height / 18);
    void draw(Path path, int color) => canvas.drawPath(path, Paint()..color = Color(color));
    draw(Path()..moveTo(17.64, 9.205)..cubicTo(17.64,8.567,17.583,7.953,17.476,7.364)..lineTo(9,7.364)..lineTo(9,10.845)..lineTo(13.844,10.845)..cubicTo(13.635,11.97,13.001,12.923,12.048,13.561)..lineTo(12.048,15.819)..lineTo(14.956,15.819)..cubicTo(16.658,14.252,17.64,11.945,17.64,9.205)..close(), 0xFF4285F4);
    draw(Path()..moveTo(9,18)..cubicTo(11.43,18,13.467,17.194,14.956,15.819)..lineTo(12.048,13.561)..cubicTo(11.242,14.101,10.211,14.42,9,14.42)..cubicTo(6.656,14.42,4.672,12.837,3.964,10.71)..lineTo(0.958,10.71)..lineTo(0.958,13.041)..cubicTo(2.438,15.983,5.482,18,9,18)..close(), 0xFF34A853);
    draw(Path()..moveTo(3.964,10.71)..cubicTo(3.784,10.17,3.682,9.593,3.682,9)..cubicTo(3.682,8.407,3.784,7.83,3.964,7.29)..lineTo(3.964,4.959)..lineTo(0.958,4.959)..cubicTo(0.349,6.174,0,7.548,0,9)..cubicTo(0,10.452,0.349,11.826,0.958,13.041)..lineTo(3.964,10.71)..close(), 0xFFFBBC05);
    draw(Path()..moveTo(9,3.58)..cubicTo(10.322,3.58,11.508,4.034,12.441,4.926)..lineTo(15.023,2.344)..cubicTo(13.463,0.892,11.426,0,9,0)..cubicTo(5.482,0,2.438,2.017,0.958,4.959)..lineTo(3.964,7.29)..cubicTo(4.672,5.163,6.656,3.58,9,3.58)..close(), 0xFFEA4335);
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _GoogleMark oldDelegate) => false;
}
