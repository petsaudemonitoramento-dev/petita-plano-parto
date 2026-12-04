# Contas de gestantes — candidata isolada

Base: feat/versioned-questionnaire-admin, commit 0c817abb42d30c3258589601f2304574aa832028.

## Entregue nesta etapa
- Área Minha conta com acesso local independente do servidor, progresso derivado do questionário salvo, navegação para perfil, PDF, login, UBS, dúvidas, privacidade e sincronização.
- Paleta lilás restrita às contas de gestantes. Sem Google para gestantes.
- Confirmação explícita de titularidade antes do primeiro envio do plano local pela tela de sincronização. Preservada a autorização específica e a proteção por subject.
- Indicação de vínculo persistido (não equivale a backup confirmado).
- Testes de navegação e reabertura local com dados fictícios.

## Bloqueios para considerar a evolução completa
- O armazenamento ainda é um único espaço local ativo, não um banco multi-contas/planos. Implementar migração atômica e verificável para perfis isolados, identificadores de planos, snapshots do questionário, observações, preferências, consentimento e histórico. Nunca atribuir dados legados a uma identidade remota só porque os e-mails coincidem.
- Implementar proteção local independente da sessão Neon, desbloqueio e encerramento seguro, inclusive quando a rede está indisponível. Não armazenar senha online para cadastro futuro; concluir ativação explicitamente após conexão e validação de identidade.
- Sincronização automática por plano, consentimento, outbox durável, idempotência, controle de revisão e resolução de conflitos; recuperar todos os planos e observações permitidos. Não enviar automaticamente o espaço legado compartilhado.
- Detecção de conectividade real e estado de confirmação do servidor, não apenas Wi-Fi; cache dos recursos públicos para reabertura Web offline, sem cache público de dados de saúde.
- Validar fluxo de cadastro, migração, logout, dois perfis no mesmo aparelho, perda/retorno da conexão, expiração de sessão, revogação de consentimento, conflito, PDF e questionário original. Testar APK e Safari/Chromium reais.
- Conciliar PRs #28–33 e verificar os gates herdados. Nenhuma implantação, migração de produção, dados reais ou publicação APK nesta etapa.

Status: NO-GO para produção até homologação completa.
