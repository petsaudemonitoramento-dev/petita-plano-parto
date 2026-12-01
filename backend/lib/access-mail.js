import pg from 'pg';
import {timingSafeEqual} from 'node:crypto';
const landing='https://petita-flutter-web-homologacao.vercel.app/#/admin-account';
const account='https://petita-flutter-web-homologacao.vercel.app/#/institutional';
const professional='https://petita-flutter-web-homologacao.vercel.app/#/professional-account';
export function authorizedWorker(header,secret) {
 if(typeof secret!=='string'||secret.length<32||typeof header!=='string')return false;
 const a=Buffer.from(header),b=Buffer.from('Bearer '+secret);
 return a.length===b.length&&timingSafeEqual(a,b);
}
export function mailMessage(row,from) {
 if(!row.email)return null;
 if(!['professional','patient','admin'].includes(row.kind)||!['pending','approved','rejected'].includes(row.event))throw Error('invalid notification');
 const pending=row.event==='pending';
 const subject=pending?'Petita — Nova solicitação de acesso':'Petita — Atualização de solicitação';
 const type=row.kind==='admin'?'de administração geral':row.kind==='professional'?'profissional':'de vínculo institucional';
 const destination=row.kind==='admin'?landing:row.kind==='professional'?professional:account;
 const text=pending
  ? 'Uma nova solicitação '+type+' aguarda avaliação.'+(row.ubs_name?'\nUBS: '+row.ubs_name:'')+'\nAcesse sua conta institucional para analisar: '+landing
  : 'Sua solicitação na Petita foi '+(row.event==='approved'?'aprovada':'recusada')+'. Consulte a situação na sua conta pelo endereço oficial: '+destination;
 return {from,to:[row.email],subject,text};
}
export async function deliverAccessMail(row,{from,key,fetcher=fetch}) {
 const body=mailMessage(row,from);
 if(!body)return {status:'suppressed',providerId:null};
 try {
  const response=await fetcher('https://api.resend.com/emails',{method:'POST',
   headers:{Authorization:'Bearer '+key,'Content-Type':'application/json','Idempotency-Key':'petita-access/'+row.id},
   body:JSON.stringify(body),signal:AbortSignal.timeout(8000),redirect:'error'});
  if(!response.ok)return {status:[400,422].includes(response.status)?'failed':'retry',providerId:null};
  const data=await response.json();
  return typeof data.id==='string'&&data.id.length<=200?{status:'sent',providerId:data.id}:{status:'retry',providerId:null};
 }catch{return {status:'retry',providerId:null};}
}
export async function drainAccessMail(env=process.env) {
 if(env.PETITA_MODE!=='homologacao'||env.PETITA_MAIL_ENABLED!=='true'||!env.PETITA_MAIL_DATABASE_URL||!env.PETITA_MAIL_DB_LOGIN||!env.RESEND_API_KEY||!env.PETITA_MAIL_FROM)throw Error('mail not configured');
 const url=new URL(env.PETITA_MAIL_DATABASE_URL);
 if(!['postgres:','postgresql:'].includes(url.protocol)||url.searchParams.get('sslmode')!=='verify-full'||url.hostname.includes('-pooler')||decodeURIComponent(url.username)!==env.PETITA_MAIL_DB_LOGIN||env.PETITA_MAIL_DB_LOGIN===env.PETITA_DB_LOGIN)throw Error('unsafe worker config');
 const pool=new pg.Pool({connectionString:url.href,max:1,connectionTimeoutMillis:5000,idleTimeoutMillis:1000});
 const client=await pool.connect().catch(async e=>{await pool.end();throw e;});
 try {
  const {rows:[login]}=await client.query('select session_user as login,rolsuper,rolbypassrls,rolcreaterole,rolcreatedb from pg_roles where rolname=session_user');
  if(login?.login!==env.PETITA_MAIL_DB_LOGIN||login.rolsuper||login.rolbypassrls||login.rolcreaterole||login.rolcreatedb)throw Error('unsafe worker login');
  await client.query('SET ROLE petita_mail_worker');
  const {rows:[role]}=await client.query('select current_user as role,rolsuper,rolbypassrls,rolcanlogin from pg_roles where rolname=current_user');
  if(role?.role!=='petita_mail_worker'||role.rolsuper||role.rolbypassrls||role.rolcanlogin)throw Error('unsafe worker role');
  const {rows}=await client.query('select * from petita_private.claim_access_mail()');
  const counts={claimed:rows.length,sent:0,retry:0,failed:0,suppressed:0};
  // Provider idempotency is per durable outbox row. No emails/tokens in logs.
  for(let i=0;i<rows.length;i+=3) {
   const batch=rows.slice(i,i+3);
   const results=await Promise.all(batch.map(row=>deliverAccessMail(row,{from:env.PETITA_MAIL_FROM,key:env.RESEND_API_KEY})));
   for(let j=0;j<batch.length;j++){
    const row=batch[j],result=results[j];
    const {rows:[saved]}=await client.query('select petita_private.finish_access_mail($1,$2,$3,$4) as ok',[row.id,row.lease,result.status,result.providerId]);
    if(saved?.ok===true)counts[result.status]++;
   }
  }
  return counts;
 }finally{client.release(true);await pool.end();}
}
