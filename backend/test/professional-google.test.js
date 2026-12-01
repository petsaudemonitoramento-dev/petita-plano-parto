import test from 'node:test';
import assert from 'node:assert/strict';
import {googleOptions,verifiedIdentity} from '../src/professional-google.js';
const origin='https://petita-flutter-web-homologacao.vercel.app';
test('login denies implicit registration and signup explicitly permits it',()=>{
 for(const area of ['admin','ubs']){
  const a=googleOptions(origin,{area,mode:'login'}),b=googleOptions(origin,{area,mode:'signup'});
  assert.equal(a.disableSignUp,true);assert.equal(b.disableSignUp,false);
  assert.equal(a.requestSignUp,false);assert.equal(b.requestSignUp,true);
  assert.equal(a.callbackURL,origin+'/#/'+(area==='admin'?'admin-account':'professional-account'));
 }
});
test('rejects arbitrary redirect, origin, role, provider and unverified identity',()=>{
 assert.equal(googleOptions('https://evil.invalid',{area:'admin',mode:'signup'}),null);
 assert.equal(googleOptions(origin,{area:'admin',mode:'signup',callbackURL:'https://evil.invalid'}),null);
 assert.equal(googleOptions(origin,{area:'owner',mode:'signup'}),null);
 assert.equal(verifiedIdentity({id:'a',emailVerified:false}),null);
 assert.deepEqual(verifiedIdentity({id:'a',name:'Fixture',email:'a@example.invalid',emailVerified:true,role:'admin'}),{id:'a',name:'Fixture',email:'a@example.invalid',emailVerified:true});
});
