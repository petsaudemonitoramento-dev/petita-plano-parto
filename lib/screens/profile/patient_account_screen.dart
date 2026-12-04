import 'package:flutter/material.dart';
import '../../config/app_routes.dart';
import '../../models/user_profile.dart';
import '../../services/birth_plan_flow_service.dart';
import '../../services/storage_service.dart';
import '../../services/institutional/runtime.dart';

/// Scoped to patient accounts. The local view does not depend on a valid
/// remote session, and never claims a successful backup from connectivity.
class PatientAccountScreen extends StatefulWidget {
  const PatientAccountScreen({super.key});
  @override
  State<PatientAccountScreen> createState() => _PatientAccountScreenState();
}

class _PatientAccountScreenState extends State<PatientAccountScreen> {
  static const _purple = Color(0xFF8054AD);
  static const _ink = Color(0xFF49345E);
  static const _muted = Color(0xFF776A82);
  static const _surface = Color(0xFFFBF8FD);
  static const _line = Color(0xFFE0D5EB);
  final _storage = StorageService();
  UserProfile? _profile;
  int _answered = 0, _total = 0;
  bool _loading = true, _failed = false;
  bool _linkedPlan = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() { _loading = true; _failed = false; });
    try {
      final profile = await _storage.loadProfile();
      final questions = await BirthPlanFlowService().loadQuestions();
      final answers = await _storage.loadAnswers();
      // A previously confirmed owner marker survives loss of the remote session.
      // It proves a prior binding, not that the current version is synced.
      var linked = false;
      try {
        final owner = await InstitutionalRuntime.instance?.sync.vault.read('petita.local-plan.owner');
        linked = owner != null && owner.isNotEmpty;
      } catch (_) { /* The local plan must still open if remote metadata fails. */ }
      final valid = questions.map((q) => q.id).toSet();
      final answered = answers.where((a) => valid.contains(a.questionId) &&
        a.values.any((v) => v.trim().isNotEmpty)).map((a) => a.questionId).toSet();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _linkedPlan = linked;
        _total = questions.length;
        _answered = answered.length;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _failed = true; });
    }
  }

  Future<void> _open(String route, {Object? arguments}) async {
    await Navigator.pushNamed(context, route, arguments: arguments);
    if (mounted) await _reload();
  }

  Widget _panel(Widget child) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: _line)),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(text, style: const TextStyle(fontSize: 17, color: _ink, fontWeight: FontWeight.w700)),
  );

  Widget _item(IconData icon, String title, String subtitle, VoidCallback onTap) =>
    ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon, color: _purple),
      title: Text(title, style: const TextStyle(color: _ink, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: const TextStyle(color: _muted, fontSize: 12)),
      trailing: const Icon(Icons.chevron_right, color: _purple), onTap: onTap);

  Widget _content() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) return Center(child: Padding(padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Não conseguimos abrir os dados locais. Nenhum plano foi apagado.'),
        TextButton(onPressed: _reload, child: const Text('Tentar novamente')),
      ])));
    final profile = _profile;
    final name = profile?.name.trim() ?? '';
    final hasProfile = profile != null;
    final progress = _total == 0 ? 0.0 : (_answered / _total).clamp(0.0, 1.0).toDouble();
    return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 28), children: [
      CircleAvatar(radius: 37, backgroundColor: const Color(0xFFEDE2F5),
        child: name.isEmpty ? const Icon(Icons.person_outline, size: 36, color: _purple)
          : Text(name.characters.first.toUpperCase(), style: const TextStyle(fontSize: 30, color: _purple))),
      const SizedBox(height: 12),
      Text(name.isEmpty ? 'Olá!' : name, textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: _ink)),
      if (profile != null && profile.email.isNotEmpty)
        Text(profile.email, textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
      const SizedBox(height: 4),
      Text(hasProfile ? 'Perfil salvo neste dispositivo' : 'Você pode usar a Petita sem conta',
        textAlign: TextAlign.center, style: const TextStyle(color: _muted, fontSize: 13)),
      if (_linkedPlan) ...[
        const SizedBox(height: 8),
        const Text('Este plano já possui vínculo online', textAlign: TextAlign.center,
          style: TextStyle(color: _purple, fontSize: 13, fontWeight: FontWeight.w600)),
      ],
      const SizedBox(height: 20),
      Container(padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFFF0E8F6), borderRadius: BorderRadius.circular(14)),
        child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.phone_android_outlined, color: _purple), SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Seu plano funciona sem internet', style: TextStyle(color: _ink, fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('A conexão é necessária apenas para entrar na conta online, sincronizar e usar serviços da UBS. Dados não sincronizados podem ser perdidos se apagar os dados do aplicativo.', style: TextStyle(color: _muted, fontSize: 13)),
          ])),
        ])),
      _section('Meu plano de parto'),
      _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _item(Icons.description_outlined, _answered == 0 ? 'Começar meu plano' : 'Meu plano de parto',
          '$_answered de $_total perguntas respondidas', () => _open(AppRoutes.chat)),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: progress, minHeight: 6, borderRadius: BorderRadius.circular(8),
          color: _purple, backgroundColor: const Color(0xFFEDE3F4)),
        if (_answered > 0) ...[
          const SizedBox(height: 12),
          const Row(children: [
            Icon(Icons.check_circle_outline, size: 18, color: Color(0xFF287747)),
            SizedBox(width: 6),
            Expanded(child: Text('Respostas salvas neste dispositivo', style: TextStyle(color: Color(0xFF287747), fontSize: 12))),
          ]),
          TextButton.icon(onPressed: () => _open(AppRoutes.summary),
            icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('Ver plano e gerar PDF')),
        ],
      ])),
      _section('Minha conta'),
      if (!hasProfile) ...[
        FilledButton.icon(key: const Key('patient_create_local'), onPressed: () => _open(AppRoutes.profile),
          icon: const Icon(Icons.person_add_outlined), label: const Text('Criar perfil neste dispositivo')),
        const SizedBox(height: 8),
      ],
      _panel(Column(children: [
        if (hasProfile) ...[
          _item(Icons.edit_outlined, 'Editar meus dados', 'Nome, e-mail e UBS', () => _open(AppRoutes.profile)),
          const Divider(height: 1, color: _line),
        ],
        _item(Icons.cloud_outlined, 'Conta online', 'Entrar com e-mail e senha',
          () => _open(AppRoutes.institutional, arguments: 'manage')),
        if (!_linkedPlan) ...[
          const Divider(height: 1, color: _line),
          _item(Icons.cloud_upload_outlined, 'Ativar conta online', 'Aproveite o cadastro local; requer internet',
            () => _open(AppRoutes.institutional, arguments: 'signup')),
        ],
        const Divider(height: 1, color: _line),
        _item(Icons.sync, 'Sincronização', 'Autorizar, salvar ou recuperar plano online',
          () => _open(AppRoutes.planSync)),
        const Divider(height: 1, color: _line),
        _item(Icons.shield_outlined, 'Privacidade', 'Consultar política de privacidade',
          () => _open(AppRoutes.privacy)),
      ])),
      _section('Minha saúde'),
      _panel(Column(children: [
        _item(Icons.local_hospital_outlined, 'Minha UBS', 'Consultar ou solicitar vínculo online',
          () => _open(AppRoutes.institutional, arguments: 'manage')),
        const Divider(height: 1, color: _line),
        _item(Icons.chat_bubble_outline, 'Minhas dúvidas', 'Serviço online da equipe de saúde',
          () => _open(AppRoutes.myQuestions)),
      ])),
      const SizedBox(height: 24),
      const Text('PET Saúde • UFCG', textAlign: TextAlign.center, style: TextStyle(color: _muted, fontSize: 12)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(data: theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(primary: _purple, surface: Colors.white),
      scaffoldBackgroundColor: _surface,
      appBarTheme: const AppBarTheme(backgroundColor: _surface, foregroundColor: _purple, centerTitle: true),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        backgroundColor: _purple, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
    ), child: Scaffold(
      appBar: AppBar(title: const Text('Minha conta'), actions: [
        IconButton(onPressed: _loading ? null : _reload, tooltip: 'Atualizar dados locais', icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560), child: _content()))),
    ));
  }
}
