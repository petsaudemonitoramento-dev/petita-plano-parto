import test from 'node:test';
import assert from 'node:assert/strict';
import {authorizedWorker,mailMessage,deliverAccessMail} from '../lib/access-mail.js';
import {route} from '../lib/routes.js';
const row={id:'synthetic-id',email:'synthetic@example.invalid',kind:'professional',event:'pending',ubs_name:'UBS Teste',patient_name:'NEVER_INCLUDE',dpp:'NEVER_INCLUDE'};
test('notification contains only administrative metadata and fixed login link',()=>{
 const m=mailMessage(row,'Petita <test@example.invalid>');
 assert.deepEqual(m.to,[row.email]);assert.match(m.text,/UBS Teste/);
 assert.match(m.text,/petita-flutter-web-homologacao\.vercel\.app/);
 assert.doesNotMatch(m.text,/NEVER_INCLUDE/);
 assert.doesNotMatch(mailMessage({...row,kind:'admin',ubs_name:null},'sender').text,/UBS:/);
 assert.equal(mailMessage({...row,email:null},'sender'),null);
});
test('worker secret and API validation',()=>{
 const secret='a'.repeat(32);
 assert.equal(authorizedWorker('Bearer '+secret,secret),true);
 assert.equal(authorizedWorker('Bearer '+secret+'b',secret),false);
 assert.equal(authorizedWorker('Bearer short','short'),false);
 assert.throws(()=>route('POST','/api/admin/local-admins',{profile_id:'bad',enabled:true}));
 assert.throws(()=>route('POST','/api/admin/local-admins',{profile_id:'00000000-0000-4000-8000-000000000005',enabled:'true'}));
 assert.deepEqual(route('POST','/api/admin/local-admins',{profile_id:'00000000-0000-4000-8000-000000000005',enabled:true}).params,['00000000-0000-4000-8000-000000000005',true]);
});
test('provider retries reuse stable key; no email goes to an unverified recipient',async()=>{
 const keys=[];
 const fetcher=async(url,options)=>{keys.push(options.headers['Idempotency-Key']);return {ok:keys.length>1,status:keys.length>1?200:503,json:async()=>({id:'provider-test'})};};
 const config={from:'test@example.invalid',key:'fake',fetcher};
 assert.equal((await deliverAccessMail(row,config)).status,'retry');
 assert.equal((await deliverAccessMail(row,config)).status,'sent');
 assert.equal((await deliverAccessMail({...row,email:null},config)).status,'suppressed');
 assert.deepEqual(keys,['petita-access/synthetic-id','petita-access/synthetic-id']);
});
