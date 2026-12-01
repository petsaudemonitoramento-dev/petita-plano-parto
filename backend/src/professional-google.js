// No user-controlled redirect, provider, or role.
const stableOrigin='https://petita-flutter-web-homologacao.vercel.app';
export function googleOptions(origin,body){
 if(origin!==stableOrigin||!body||Object.keys(body).length!==2||!['login','signup'].includes(body.mode)||!['ubs','admin'].includes(body.area))return null;
 const landing=stableOrigin+'/#/'+(body.area==='admin'?'admin-account':'professional-account');
 return {provider:'google',callbackURL:landing,newUserCallbackURL:landing,errorCallbackURL:landing,disableSignUp:body.mode==='login',requestSignUp:body.mode==='signup'};
}
export function verifiedIdentity(u){
 if(!u||typeof u.id!=='string'||!u.id||u.emailVerified!==true)return null;
 return {id:u.id,name:u.name,email:u.email,emailVerified:true};
}
