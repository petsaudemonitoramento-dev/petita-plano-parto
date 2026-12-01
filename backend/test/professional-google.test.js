import test from 'node:test';
import assert from 'node:assert/strict';
import {googleOptions,verifiedIdentity} from '../src/professional-google.js';
const origin='https://petita-flutter-web-homologacao.vercel.app';
test('single Google entry supports existing users and first-time registration',()=>{
 for(const area of ['admin','ubs']){
  const options=googleOptions(origin,{area});
  assert.equal(options.provider,'google');
  assert.equal(options.disableSignUp,false);
  assert.equal(options.requestSignUp,true);
  assert.equal(options.callbackURL,origin+'/#/'+(area==='admin'?'admin-account':'professional-account'));
  assert.equal(options.newUserCallbackURL,options.callbackURL);
 }
});
test('rejects arbitrary redirect, origin, role, provider and unverified identity',()=>{
 assert.equal(googleOptions('https://evil.invalid',{area:'admin'}),null);
 assert.equal(googleOptions(origin,{area:'admin',callbackURL:'https://evil.invalid'}),null);
 assert.equal(googleOptions(origin,{area:'owner'}),null);
 assert.equal(googleOptions(origin,{area:'admin',mode:'signup'}),null);
 assert.equal(verifiedIdentity({id:'a',emailVerified:false}),null);
 assert.deepEqual(verifiedIdentity({id:'a',name:'Fixture',email:'a@example.invalid',emailVerified:true,role:'admin'}),{id:'a',name:'Fixture',email:'a@example.invalid',emailVerified:true});
});
