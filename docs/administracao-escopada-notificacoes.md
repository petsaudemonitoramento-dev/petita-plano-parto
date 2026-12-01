# Administração geral, administração local e notificações — candidata 01/12/2026

A migração 011 já existente no banco é a de aprovação Google de administradores gerais. As novas migrações são 012 (escopo por UBS), 013 (promoção de profissionais a administrador geral) e 014 (fila de notificações, adiada). Não executar contra main. Validar primeiro em PostgreSQL descartável, sem copiar dados de pacientes.

- O papel histórico admin continua sendo administração geral. Um administrador local é um profissional ubs_team com vínculo ativo e concessão explícita àquela mesma UBS; não recebe o papel admin. Não pode nomear administradores nem aprovar solicitações gerais.
- Um administrador geral pode promover um profissional com vínculo ativo e identidade de e-mail verificada; a decisão é auditada no banco. A conta permanece a mesma. O fluxo anterior de solicitação Google para administração geral continua sujeito à aprovação explícita de outro administrador geral.
- A concessão guarda o instante do vínculo aprovado; revogação ou novo vínculo invalida a concessão anterior. A listagem de elegíveis e o botão de nomeação são restritos ao administrador geral.
- A fila registra inserções e decisões de solicitações profissionais, vínculos de gestantes e administração geral. Para nova solicitação, destinatários: geral + locais da UBS (gerais apenas para nova administração geral). Decisões geram retorno ao solicitante. Nenhum dado clínico no e-mail.
- A entrega só é habilitada após configuração do serviço. Endereços vêm de identidades verificadas e ativas; não aceitar endereço fornecido pelo solicitante para encaminhamento. O worker suprime destinatários sem e-mail verificado, e revalida o escopo de administradores antes de enviar. A fila não depende da disponibilidade do provedor; no máximo 5 tentativas e janela de 20 horas; chave idempotente por item.

## Ativação condicionada
1. Rodar a suíte sintética tools/test_neon_scoped_admin.py e testes Node; auditar casos de concorrência, troca de UBS e revogação. Validar o fluxo Flutter completo, inclusive retorno Google e as telas administrativas.
2. Confirmar o alvo homologacao-backend-neon-20261126 e migrações 001–011; somente então aplicar 012 e 013 nessa branch; 014 fica adiada para a entrega de e-mails, coordenando deploy de API e Flutter. O /api/me agora depende de 012. Não implantar API nova antes do banco compatível.
3. Provisionar um LOGIN de banco exclusivo para o worker, sem privilégios administrativos e com associação somente ao papel petita_mail_worker. Usar conexão direta TLS verify-full, sem pooler. Não reutilizar o login da API.
4. Configurar no backend de homologação PETITA_MAIL_DATABASE_URL, PETITA_MAIL_DB_LOGIN, RESEND_API_KEY, PETITA_MAIL_FROM (remetente de domínio verificado), CRON_SECRET (>=32 caracteres aleatórios). Após configurar e testar, PETITA_MAIL_ENABLED=true. Nunca incluir segredos no app ou repositório.
5. Configurar um agendador autenticado para GET /api/internal/access-mail com Authorization Bearer CRON_SECRET. Sugestão: a cada 5 minutos; sem agendador não há entrega automática. Não habilitar envio real antes de validar proteção de dados, remetente e destinatários sintéticos. Monitorar contagens failed/suppressed, sem log de destinatários.
6. Não alterar o domínio fixo, credenciais OAuth ou produção nesta etapa. Os e-mails levam ao endereço fixo autorizado e não aprovam por link.

Limitações: uma UBS ativa por profissional/administrador local no modelo atual; sem cadastro múltiplo de UBS ou nova interface de catálogo; pedidos antigos anteriores à ativação não são retroalimentados automaticamente. Entrega não garantida a contas sem e-mail verificado. Aprovação geral Google existente preservada; não concede privilégios pela autenticação.
