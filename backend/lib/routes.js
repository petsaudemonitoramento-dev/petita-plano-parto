// HTTP contract for the canonical petita/petita_private migrations 001–003.
export function problem(status, message) { return Object.assign(new Error(message), { status }); }
const invalid = () => { throw problem(400, 'Dados inválidos. Revise os campos.'); };
const text = (v, min, max) => { if (typeof v !== 'string' || v.trim().length < min || v.trim().length > max) invalid(); return v.trim(); };
const uuid = v => { if (typeof v !== 'string' || !/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v)) invalid(); return v; };
const noBody = b => { if (b && Object.keys(b).length) invalid(); };
const only = (b, keys) => { if (!b || Array.isArray(b) || typeof b !== 'object' || Object.keys(b).some(k=>!keys.includes(k))) invalid(); };
const q = (sql, params = [], isPublic = false) => ({sql, params, isPublic});
const consentVersion='2026-10-21-v1';
const allowedAnswers=new Set(["nome_gestante","dpp","semanas_gestacao","ubs_referencia","cenario_parto","prioridade_parto","acompanhante_principal","doula","apoio_comunicacao","acompanhamento_continuo","comunicacao_equipe","movimentacao","posicao_contracoes","alimentacao","ambiente","informacao_procedimentos","alivio_dor","posicao_nascimento","episiotomia","toque_vaginal","kristeller","cordao_umbilical","bebe_primeira_hora","cuidados_nao_urgentes","alojamento_conjunto","orientacoes_posparto","cesarea","privacidade","registros_fotograficos","preferencias_culturais","observacoes_finais"]);
function answers(v, version = null) {
  if (!v || typeof v!=='object' || Array.isArray(v) || Object.keys(v).length>60 || Object.keys(v).some(k=>version==null ? !allowedAnswers.has(k) : !/^[a-z][a-z0-9_]{0,63}$/.test(k))) invalid();
  for (const values of Object.values(v)) {
    if(!Array.isArray(values)||values.length>30||values.some(x=>typeof x!=='string'||x.length>1500)) invalid();
  }
  if(Buffer.byteLength(JSON.stringify(v))>(version==null?12000:64000)) invalid();
  return JSON.stringify(v);
}
const positiveVersion=v=>{if(!Number.isSafeInteger(v)||v<1||v>2147483647)invalid();return v;};
const coreOrder=['nome_gestante','dpp','semanas_gestacao','ubs_referencia'];
function questionnaire(v) {
  if(!Array.isArray(v)||v.length<5||v.length>60||Buffer.byteLength(JSON.stringify(v))>175000)invalid();
  const ids=new Set();
  const reserved=new Set(['Concluir seleção','Escrever minha resposta','Quero entender melhor','Montar meu plano','Ver meu plano','Minha conta','Minhas dúvidas','Enviar dúvida à UBS','Ainda tenho dúvida','Resposta satisfatória','Essa resposta ajudou','Enviar para Equipe UBS','Criar cadastro local','Abrir cadastro','Perfil da gestante']);
  const result=v.map(x=>{
    only(x,['id','section','question','options','multiple','allowOther','reportTitle','explanation']);
    const id=text(x.id,1,64);if(!/^[a-z][a-z0-9_]*$/.test(id)||ids.has(id))invalid();ids.add(id);
    if(!Array.isArray(x.options)||x.options.length>30||typeof x.multiple!=='boolean'||typeof x.allowOther!=='boolean')invalid();
    const options=x.options.map(o=>text(o,1,500));if(new Set(options).size!==options.length||options.some(o=>reserved.has(o)))invalid();
    if(x.multiple&&options.length<2)invalid();
    return {id,section:text(x.section,1,100),question:text(x.question,3,600),options,multiple:x.multiple,allowOther:x.allowOther,reportTitle:text(x.reportTitle,1,150),explanation:typeof x.explanation==='string'&&x.explanation.trim().length<=4000?x.explanation.trim():invalid()};
  });
  if(coreOrder.some((id,i)=>result[i].id!==id)||result.at(-1).id!=='observacoes_finais')invalid();
  if(result[1].options.length!==0||result.slice(0,4).some(q=>q.multiple)||result.at(-1).multiple)invalid();
  const protectedCore=[{"id":"nome_gestante","options":["Prefiro não informar"],"allowOther":false,"multiple":false},{"id":"dpp","options":[],"allowOther":false,"multiple":false},{"id":"semanas_gestacao","options":["Menos de 12 semanas","12 a 19 semanas","20 a 27 semanas","28 a 36 semanas","37 semanas ou mais","Não sei informar","Prefiro não informar"],"allowOther":false,"multiple":false},{"id":"ubs_referencia","options":["UBS - Estação Velha","UBS - Antônio Aurélio Ventura (Cinza)","UBS - Romualdo Brito de Figueiredo","Outra UBS"],"allowOther":true,"multiple":false}];
  for(let i=0;i<protectedCore.length;i++){
    const original=protectedCore[i], revised=result[i];
    if(JSON.stringify(revised.options)!==JSON.stringify(original.options)||revised.allowOther!==original.allowOther||revised.multiple!==original.multiple)invalid();
  }
  if(result[1].reportTitle!=='Data provável do parto (DPP)'||result[2].reportTitle!=='Idade gestacional')invalid();
  return JSON.stringify(result);
}
const nullableText=(v,max)=>v==null?null:text(v,1,max);
function isoDate(v) {
  if(v==null) return null;
  if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(v)) invalid();
  const d=new Date(v+'T00:00:00Z');
  if(Number.isNaN(d.getTime())||d.toISOString().slice(0,10)!==v) invalid();
  return v;
}
export function route(method, path, body = {}) {
  if(method==='GET' && path==='/api/questionnaire'){noBody(body);return q('select version,questions from petita.questionnaire_versions where published order by version desc limit 1',[],true);}
  const versionPath=path.match(/^\/api\/questionnaire\/([1-9][0-9]*)$/);
  if(method==='GET' && versionPath){noBody(body);return q('select version,questions from petita.questionnaire_versions where published and version=$1',[positiveVersion(Number(versionPath[1]))],true);}
  if(method==='GET' && path==='/api/admin/questionnaire'){noBody(body);return q('select version,published,base_version,created_at,created_by from petita.questionnaire_versions where petita_private.is_admin() order by version desc limit 100');}
  const adminVersion=path.match(/^\/api\/admin\/questionnaire\/([1-9][0-9]*)$/);
  if(method==='GET' && adminVersion){noBody(body);return q('select version,published,base_version,questions from petita.questionnaire_versions where petita_private.is_admin() and version=$1',[positiveVersion(Number(adminVersion[1]))]);}
  if(method==='POST' && path==='/api/admin/questionnaire/draft'){
    only(body,['base_version','questions']);
    return {...q('insert into petita.questionnaire_versions(published,base_version,questions,created_by) values(false,$1,$2::jsonb,petita_private.actor_id()) returning version',[positiveVersion(body.base_version),questionnaire(body.questions)]),requireRow:true};
  }
  if(method==='POST' && path==='/api/admin/questionnaire/publish'){
    only(body,['draft_version','base_version','reviewed']);
    if(body.reviewed!==true)invalid();
    return q('select petita.publish_questionnaire($1,$2) as version',[positiveVersion(body.draft_version),positiveVersion(body.base_version)]);
  }
  if(method==='POST' && path==='/api/admin-candidate/profile'){noBody(body);return {...q('select petita.ensure_admin_candidate() as id'),enrollment:true};}
  if(method==='GET' && path==='/api/admin-candidate/request'){noBody(body);return q('select * from petita.my_admin_request()');}
  if(method==='GET' && path==='/api/admin/admin-requests'){noBody(body);return q('select * from petita.list_admin_requests()');}
  const adminDecision=path.match(/^\/api\/admin\/admin-requests\/([^/]+)\/(approve|reject)$/);
  if(method==='POST' && adminDecision){noBody(body);return q('select petita.decide_admin_request($1::uuid,$2::boolean) as result',[uuid(adminDecision[1]),adminDecision[2]==='approve']);}
  if(method==='GET' && path==='/api/patient/ubs-preference') {noBody(body);return q('select patient_id from petita.patient_no_ubs_preference where patient_id=petita_private.actor_id()');}
  if(method==='POST' && path==='/api/patient/ubs-preference') {noBody(body);return q('insert into petita.patient_no_ubs_preference(patient_id) values(petita_private.actor_id()) on conflict(patient_id) do nothing returning patient_id');}
  if(method==='GET' && path==='/api/patient/ubs-requests') {noBody(body);return q('select * from petita.list_my_ubs_requests()');}
  if(method==='POST' && path==='/api/patient/ubs-requests') {only(body,['ubs_code','operation_id']);return q('select petita.request_patient_ubs($1,$2::uuid) as result',[text(body.ubs_code,1,80),uuid(body.operation_id)]);}
  if(method==='GET' && path==='/api/admin/patient-ubs-requests') {noBody(body);return q('select * from petita.list_patient_ubs_requests()');}
  const patientDecision=path.match(/^\/api\/admin\/patient-ubs-requests\/([^/]+)\/(approve|reject)$/);
  if(method==='POST' && patientDecision){noBody(body);return q('select petita.decide_patient_ubs($1::uuid,$2::boolean) as result',[uuid(patientDecision[1]),patientDecision[2]==='approve']);}
  const revokePatient=path.match(/^\/api\/admin\/patient-ubs-members\/([^/]+)\/revoke$/);
  if(method==='POST' && revokePatient){only(body,['reason']);return q('select petita.revoke_patient_ubs($1::uuid,$2) as result',[uuid(revokePatient[1]),text(body.reason,3,1000)]);}
  if (method==='GET' && path==='/api/consent') { noBody(body); return q('select terms_version,action,created_at from petita.sync_consent_events order by id desc limit 1'); }
  if (method==='POST' && (path==='/api/consent' || path==='/api/consent/withdraw')) {
    const grant=path==='/api/consent';
    const flags=['accepted_terms','accepted_privacy','accepted_responsibility','accepted_plan_science','accepted_health_data','accepted_online_sync'];
    only(body,grant?['operation_id','terms_version',...flags]:['operation_id','terms_version']);
    if(body.terms_version!==consentVersion || (grant && flags.some(k=>body[k]!==true))) invalid();
    return {...q("insert into petita.sync_consent_events(patient_id,terms_version,operation_id,action) values(petita_private.actor_id(),$1,$2::uuid,$3) on conflict(patient_id,operation_id) do nothing returning terms_version,action,created_at",[consentVersion,uuid(body.operation_id),grant?'grant':'withdraw']), requireRow:true, actorLock:true};
  }
  if (method==='GET' && path==='/api/plans') {
    noBody(body); return q("select id,patient_name,dpp,companion,answers_json,revision,updated_at from petita.birth_plans where (to_jsonb(birth_plans)->>'questionnaire_version') is null order by updated_at desc limit 25");
  }
  if (method==='GET' && path==='/api/plans/versioned') {
    noBody(body); return q("select id,patient_name,dpp,companion,answers_json,revision,updated_at,(to_jsonb(birth_plans)->>'questionnaire_version')::integer as questionnaire_version from petita.birth_plans order by updated_at desc limit 25");
  }
  if (method==='POST' && path==='/api/plans') {
    only(body,['id','expected_revision','patient_name','dpp','companion','answers','questionnaire_version']);
    const version=body.questionnaire_version==null?null:positiveVersion(body.questionnaire_version);
    const rev=body.expected_revision;
    if(!Number.isInteger(rev)||rev<0||rev>2147483646) invalid();
    const params=[uuid(body.id),nullableText(body.patient_name,240),isoDate(body.dpp),nullableText(body.companion,240),answers(body.answers,version)];
    // Legacy clients retain their original contract and cannot overwrite a
    // versioned plan. The compatibility expression also supports pre-015 DBs.
    if(version===null) {
      if(rev===0) return {...q('insert into petita.birth_plans(id,patient_id,ubs_code,patient_name,dpp,companion,answers_json) values($1::uuid,petita_private.actor_id(),petita_private.actor_ubs(),$2,$3::date,$4,$5::jsonb) on conflict(id) do nothing returning id,revision,updated_at',params),requireRow:true,actorLock:true};
      return {...q("update petita.birth_plans set patient_name=$2,dpp=$3::date,companion=$4,answers_json=$5::jsonb,ubs_code=petita_private.actor_ubs(),revision=revision+1 where id=$1::uuid and revision=$6 and (to_jsonb(birth_plans)->>'questionnaire_version') is null returning id,revision,updated_at",[...params,rev]),requireRow:true,actorLock:true};
    }
    if(rev===0) return {...q('insert into petita.birth_plans(id,patient_id,ubs_code,patient_name,dpp,companion,answers_json,questionnaire_version) values($1::uuid,petita_private.actor_id(),petita_private.actor_ubs(),$2,$3::date,$4,$5::jsonb,$6::integer) on conflict(id) do nothing returning id,revision,updated_at',[...params,version]),requireRow:true,actorLock:true};
    return {...q('update petita.birth_plans set patient_name=$2,dpp=$3::date,companion=$4,answers_json=$5::jsonb,ubs_code=petita_private.actor_ubs(),revision=revision+1 where id=$1::uuid and revision=$7 and questionnaire_version IS NOT DISTINCT FROM $6::integer returning id,revision,updated_at',[...params,version,rev]),requireRow:true,actorLock:true};
  }
  if (method === 'GET' && path === '/api/knowledge') { noBody(body); return q('select id,category,question,keywords,answer,risk_level from petita.knowledge_base order by created_at desc limit 200',[],true); }
  if (method === 'GET' && path === '/api/knowledge/categories') { noBody(body); return q('select name from petita.knowledge_categories order by name',[],true); }
  if (method === 'POST' && path === '/api/admin/knowledge/categories') {
    only(body,['name']);
    return q('insert into petita.knowledge_categories(name) values($1) returning name',[text(body.name,2,80)]);
  }
  if (method === 'POST' && path === '/api/admin/knowledge') {
    only(body,['category','question','keywords','answer']);
    const category=text(body.category,2,80),question=text(body.question,3,240),answer=text(body.answer,10,6000);
    if(!Array.isArray(body.keywords)||body.keywords.length<1||body.keywords.length>24) invalid();
    const keywords=body.keywords.map(k=>text(k,2,80));
    if(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i.test(question+' '+answer)||/\b\d{3}\.?\d{3}\.?\d{3}-?\d{2}\b/.test(question+' '+answer)) invalid();
    return q('insert into petita.knowledge_base(category,question,keywords,answer) values($1,$2,$3::text[],$4) returning id',[category,question,keywords,answer]);
  }
  if (method === 'GET' && path === '/api/ubs') { noBody(body); return q('select code,name,city,state from petita.ubs where active order by name', [], true); }
  if (method === 'POST' && path === '/api/professional/profile') { noBody(body); return {...q('select petita.ensure_professional_profile() as id'), enrollment:true}; }
  if (method === 'GET' && path === '/api/team/my-requests') { noBody(body); return q('select * from petita.list_my_professional_requests()'); }
  if (method === 'GET' && path === '/api/admin/professional-approvals') { noBody(body); return q('select * from petita.list_professional_approvals()'); }
  if (method === 'POST' && path === '/api/profile') { noBody(body); return {...q('select petita.ensure_patient_profile() as id'), enrollment:true}; }
  if (method === 'GET' && path === '/api/me') { noBody(body); return q('select id,display_name,role,ubs_code,petita.admin_scope() as admin_scope,petita.admin_ubs() as admin_ubs from petita.profiles where id=petita_private.actor_id()'); }
  if (method === 'GET' && path === '/api/admin/global-admins') { noBody(body); return q('select * from petita.list_global_admins()'); }
  if (method === 'POST' && path === '/api/admin/global-admins') {
    only(body,['profile_id']); return q('select petita.promote_global_admin($1::uuid) as result',[uuid(body.profile_id)]);
  }
  if (method === 'GET' && path === '/api/admin/local-admins') { noBody(body); return q('select * from petita.list_admin_candidates()'); }
  if (method === 'POST' && path === '/api/admin/local-admins') {
    only(body,['profile_id','enabled']); if(typeof body.enabled!=='boolean') invalid();
    return q('select petita.set_local_admin($1::uuid,$2::boolean) as result',[uuid(body.profile_id),body.enabled]);
  }
  if (method === 'GET' && path === '/api/questions/mine') { noBody(body); return q('select * from petita.list_my_patient_questions(50,null,null)'); }
  if (method === 'GET' && path === '/api/team/queue') { noBody(body); return q('select * from petita.list_team_patient_questions(50,null,null)'); }
  if (method === 'GET' && path === '/api/admin/team-requests') { noBody(body); return q('select * from petita.list_team_access_requests(50)'); }
  if (method === 'POST' && path === '/api/questions') {
    only(body,['idempotency_key','ubs_code','category','question_text','self_risk_level','warning_signs','confirmou_nao_urgencia','confirmou_resposta_facultativa','confirmou_visibilidade_anonimizada','confirmou_ubs_exclusiva']);
    const message=text(body.question_text,5,1500);
    const category=text(body.category,2,80);
    if (!['low','medium'].includes(body.self_risk_level) || !Array.isArray(body.warning_signs) || body.warning_signs.length !== 0)
      throw problem(400,'Canal não urgente. Procure atendimento presencial se houver sinais de alerta.');
    if (['confirmou_nao_urgencia','confirmou_resposta_facultativa','confirmou_visibilidade_anonimizada','confirmou_ubs_exclusiva'].some(k=>body[k]!==true)) invalid();
    if (/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i.test(message) || /\b\d{3}\.?\d{3}\.?\d{3}-?\d{2}\b/.test(message))
      throw problem(400,'Remova identificadores pessoais da mensagem.');
    return q('select petita.submit_patient_question($1::uuid,$2,$3,$4,$5,$6::text[],$7,$8) as result',[uuid(body.idempotency_key),text(body.ubs_code,1,80),category,message,body.self_risk_level,[],false,true]);
  }
  if (method==='POST' && path==='/api/team/access-request') {
    only(body,['ubs_code','idempotency_key']);
    return q('select petita.request_ubs_team_access($1,$2::uuid) as result',[text(body.ubs_code,1,80),uuid(body.idempotency_key)]);
  }
  let m=path.match(/^\/api\/team\/questions\/([^/]+)\/answer$/);
  if(method==='POST' && m) {
    only(body,['answer_text','idempotency_key']);
    return q('select petita.respond_to_patient_question($1::uuid,$2,$3::uuid) as result',[uuid(m[1]),text(body.answer_text,3,6000),uuid(body.idempotency_key)]);
  }
  m=path.match(/^\/api\/admin\/team-requests\/([^/]+)\/(approve|reject)$/);
  if(method==='POST' && m) { noBody(body); return q('select petita.decide_team_access_request($1::uuid,$2::boolean) as result',[uuid(m[1]),m[2]==='approve']); }
  m=path.match(/^\/api\/admin\/team-members\/([^/]+)\/revoke$/);
  if(method==='POST' && m) { only(body,['reason']); return q('select petita.revoke_ubs_team_access($1::uuid,$2) as result',[uuid(m[1]),text(body.reason,3,1000)]); }
  // No generic SQL endpoint, no fallback to legacy schema, no privilege elevation.
  throw problem(404,'Rota indisponível nesta homologação.');
}
export function publicError(err) {
  const status = [400,401,403,404,405,409,413,415,503].includes(err.status) ? err.status : ({'42501':403,'22023':400,'23505':409,'P0001':409}[err.code] || 503);
  return {status, message: ({400:'Dados inválidos.',401:'Autenticação necessária.',403:'Acesso não autorizado.',404:'Rota indisponível.',405:'Método não permitido.',409:'Conflito na operação.',413:'Requisição muito grande.',415:'Formato não aceito.',503:'Serviço indisponível.'})[status]};
}
