import {createAuthClient} from '@neon/auth';
import {sessionAccessToken} from './session-access-token.js';
import {googleOptions, verifiedIdentity} from './professional-google.js';
const error=status=>JSON.stringify({error:{status:Number.isInteger(status)?status:503}});
const ok=data=>JSON.stringify({data});
const providerKey='petita.auth.provider.v1';
let client,clientUrl;
function sdk(url){
 const u=new URL(url);
 if(u.protocol!=='https:'||!u.hostname.endsWith('.neon.tech')||u.username||u.password||u.search||u.hash||u.pathname.replace(/\/$/,'')!=='/neondb/auth')throw Error('config');
 if(!client||clientUrl!==u.href){client=createAuthClient(u.href);clientUrl=u.href;}
 return client;
}
function status(r){return Number.isInteger(r?.error?.status)?r.error.status:503;}
async function localProxy(action,body){
 const r=await fetch('/petita-auth/'+action,{method:'POST',headers:{'Content-Type':'application/json'},credentials:'same-origin',body:JSON.stringify(body),cache:'no-store',redirect:'error',signal:AbortSignal.timeout(16000)});
 if(!r.ok)return error(r.status);
 const result=await r.json();
 if(!result||typeof result.data!=='object'||result.data===null)return error(503);
 return ok(result.data);
}
globalThis.petitaNeonAuthCall=async(action,payload)=>{
 try {
  const {url,body={}}=JSON.parse(payload);
  if(action==='googleAvailable')return ok({enabled:!!googleOptions(location.origin,{mode:'login',area:'ubs'})});
  if(action==='google'){
   const options=googleOptions(location.origin,body);
   if(!options)return error(403);
   const previous=JSON.parse(await localProxy('session',{}));
   if(previous.error&&previous.error.status!==401)return error(previous.error.status);
   if(previous.data?.user?.id){
    const cleared=JSON.parse(await localProxy('logout',{}));
    if(cleared.error)return error(cleared.error.status);
   }
   const auth=sdk(url);
   // Only provider choice is persisted; no credentials, role or tokens in storage.
   localStorage.setItem(providerKey,'google');
   try {
    const result=await auth.signIn.social(options);
    if(result?.error){localStorage.removeItem(providerKey);return error(status(result));}
    return ok({redirecting:true});
   }catch{localStorage.removeItem(providerKey);return error(503);}
  }
  if(!['signup','login','verify','resend','requestReset','reset','session','token','logout'].includes(action))return error(400);
  const google=localStorage.getItem(providerKey)==='google';
  if(google&&['session','token','logout'].includes(action)){
   const auth=sdk(url);
   if(action==='logout'){
    const result=await auth.signOut();
    if(result?.error&&status(result)!==401)return error(status(result));
    localStorage.removeItem(providerKey);return ok({});
   }
   const session=await auth.getSession();
   if(session?.error)return error(status(session));
   const user=verifiedIdentity(session?.data?.user);
   if(!user)return action==='session'?ok({}):error(401);
   if(action==='session')return ok({user,session:{expiresAt:session.data.session?.expiresAt}});
   const token=await sessionAccessToken(auth);
   return token?.error?error(status(token)):ok(token.data);
  }
  if(google&&['signup','login'].includes(action)){
   const result=await sdk(url).signOut();
   if(result?.error&&status(result)!==401)return error(status(result));
   localStorage.removeItem(providerKey);
  }
  return await localProxy(action,body);
 }catch{return error(503);}
};
