import {test} from 'node:test';
import assert from 'node:assert/strict';
import {route} from '../lib/routes.js';

const core=[{"id":"nome_gestante","section":"Dados da gestante","question":"Para começar, qual nome deve aparecer no seu Plano de Parto?","options":["Prefiro não informar"],"multiple":false,"allowOther":false,"reportTitle":"Para começar, qual nome deve aparecer no seu Plano de Parto?","explanation":"Explicação fictícia"},{"id":"dpp","section":"Dados da gestante","question":"Qual é a sua Data Provável do Parto (DPP)? Exemplo: 18/11/2026.","options":[],"multiple":false,"allowOther":false,"reportTitle":"Data provável do parto (DPP)","explanation":"Explicação fictícia"},{"id":"semanas_gestacao","section":"Dados da gestante","question":"Quantas semanas de gestação você está? (Opcional.)","options":["Menos de 12 semanas","12 a 19 semanas","20 a 27 semanas","28 a 36 semanas","37 semanas ou mais","Não sei informar","Prefiro não informar"],"multiple":false,"allowOther":false,"reportTitle":"Idade gestacional","explanation":"Explicação fictícia"},{"id":"ubs_referencia","section":"Dados da gestante","question":"Escolha sua UBS de referência. Se sua UBS não aparecer, você pode digitar o nome no campo de mensagem.","options":["UBS - Estação Velha","UBS - Antônio Aurélio Ventura (Cinza)","UBS - Romualdo Brito de Figueiredo","Outra UBS"],"multiple":false,"allowOther":true,"reportTitle":"Escolha sua UBS de referência. Se sua UBS não aparecer, você pode digitar o nome no campo de mensagem.","explanation":"Explicação fictícia"},{"id":"observacoes_finais","section":"Observações finais","question":"Deseja adicionar alguma observação final ao seu Plano de Parto? Você pode digitar sua frase ou tocar na sugestão abaixo.","options":["Desejo que minha autonomia, minhas escolhas e meu direito à informação sejam respeitados durante toda a assistência."],"multiple":false,"allowOther":false,"reportTitle":"Deseja adicionar alguma observação final ao seu Plano de Parto? Você pode digitar sua frase ou tocar na sugestão abaixo.","explanation":"Explicação fictícia"}];
const questions=[...core.slice(0,4), {id:'q_nova',section:'Preferências adicionais',question:'Nova pergunta de teste?',options:['Sim','Não'],multiple:false,allowOther:false,reportTitle:'Nova preferência',explanation:'Explicação fictícia'},core.at(-1)];
const draft={base_version:1,questions};
test('public questionnaire reads only published immutable definitions',()=>{
  const current=route('GET','/api/questionnaire');
  assert.equal(current.isPublic,true);
  assert.match(current.sql,/where published/);
  assert.deepEqual(route('GET','/api/questionnaire/2').params,[2]);
  assert.equal(route('GET','/api/admin/questionnaire').isPublic,false);
});
test('draft publication is private, exact-version and explicit',()=>{
  const saved=route('POST','/api/admin/questionnaire/draft',draft);
  assert.equal(saved.isPublic,false);
  assert.equal(JSON.parse(saved.params[1]).length,6);
  assert.match(saved.sql,/actor_id/);
  assert.equal(route('POST','/api/admin/questionnaire/publish',{draft_version:2,base_version:1,reviewed:true}).isPublic,false);
  assert.throws(()=>route('POST','/api/admin/questionnaire/publish',{draft_version:2,base_version:1,reviewed:false}),{status:400});
});
test('reject duplicate IDs and reserved choices, and protect DPP and UBS fields',()=>{
  for(const bad of [
    [...questions.slice(0,-1),questions[4],questions.at(-1)],
    questions.filter(q=>q.id!=='dpp'),
    questions.map(q=>q.id==='q_nova'?{...q,options:['Quero entender melhor']}:q),
    questions.map(q=>q.id==='dpp'?{...q,options:['Sim']}:q),
    questions.map(q=>q.id==='ubs_referencia'?{...q,options:['Outra UBS']}:q),
  ]) assert.throws(()=>route('POST','/api/admin/questionnaire/draft',{base_version:1,questions:bad}),{status:400});
});
test('legacy plans cannot accept new question IDs or overwrite versioned data',()=>{
  const plan={id:'12345678-1234-1234-1234-123456789abc',expected_revision:1,answers:{q_nova:['Sim']}};
  assert.throws(()=>route('POST','/api/plans',plan),{status:400});
  const dynamic=route('POST','/api/plans',{...plan,questionnaire_version:2});
  assert.match(dynamic.sql,/questionnaire_version IS NOT DISTINCT FROM/);
  const legacy=route('POST','/api/plans',{...plan,answers:{nome_gestante:['Teste']}});
  assert.match(legacy.sql,/questionnaire_version.*is null/);
  assert.match(route('GET','/api/plans').sql,/questionnaire_version.*is null/);
});
