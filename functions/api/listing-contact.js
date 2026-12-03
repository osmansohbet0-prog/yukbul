import {json,fail,digest} from '../_lib/core.js';
import {cookieToken} from '../_lib/member.js';
import {contactNumber} from '../_lib/contact-number.js';
import {PUBLIC_FILTER} from '../_lib/directory.js';

const ID=/^[A-Za-z0-9_-]{8,80}$/;
const excludedAgent=/bot|crawler|spider|headless|preview|facebookexternalhit|curl|python|wget|release[-_ ]?test|smoke[-_ ]?test|emulator/i;
const firm=v=>String(v||'').trim().toLocaleLowerCase('tr').replace(/ı/g,'i').normalize('NFD').replace(/\p{M}/gu,'').replace(/[^a-z0-9]/g,'');
const normalizedPhone=v=>contactNumber(v)?.tel||'';
const cookie=(request,name)=>{const x=(request.headers.get('cookie')||'').split(';').map(s=>s.trim()).find(s=>s.startsWith(name+'='));try{return x?decodeURIComponent(x.slice(name.length+1)):''}catch{return ''}};

async function mayMeasure(request,env,item){
 const ua=request.headers.get('user-agent')||'';
 if(!env.METRICS||!ua||excludedAgent.test(ua)||request.cf?.botManagement?.verifiedBot||!request.headers.get('cf-connecting-ip')||request.headers.get('sec-fetch-site')==='cross-site')return false;
 const a=cookie(request,'__Host-yv_admin'), m=cookieToken(request),now=Math.floor(Date.now()/1000);
 if(a){const admin=await env.DB.prepare("SELECT u.id FROM admin_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='admin'").bind(await digest(a),now).first();if(admin)return false;}
 if(m){
  const member=await env.DB.prepare("SELECT u.id,u.company_name,u.profile_phone FROM user_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='member'").bind(await digest(m),now).first();
  if(!member||member.id===item.user_id)return false;
  const memberFirm=firm(member.company_name),ownerFirm=firm(item.owner_company),listingFirm=firm(item.business_name);
  if(memberFirm&&(memberFirm===ownerFirm||memberFirm===listingFirm))return false;
  const p=normalizedPhone(member.profile_phone);if(p&&(p===normalizedPhone(item.owner_phone)||p===normalizedPhone(item.contact_phone)))return false;
 }
 return true;
}

export async function onRequestGet({request,env,params,ctx}){
 const id=String(params.id||''),action=String(params.action||'');
 if(!ID.test(id)||!['call','whatsapp'].includes(action))return fail('İletişim bağlantısı bulunamadı.',404);
 if(!env.DB)return fail('İletişim şu anda kullanılamıyor.',503);
 try{
  const row=await env.DB.prepare("SELECT l.id,l.user_id,l.business_name,l.contact_phone,u.company_name AS owner_company,u.profile_phone AS owner_phone FROM listings l JOIN users u ON u.id=l.user_id WHERE l.id=? AND l.status='approved' AND l.member_paused_at IS NULL AND u.active=1 AND "+PUBLIC_FILTER('l')+" AND (COALESCE(l.service_category,l.category_detail,l.category)='operator' OR u.role='admin' OR l.trial_expires_at>unixepoch() OR l.paid_until>unixepoch())").bind(id).first();
  const phone=contactNumber(row?.contact_phone);if(!row||!phone)return fail('İlan iletişim bağlantısı bulunamadı.',404);
  if(request.method==='GET'){
   const measure=(async()=>{try{if(!await mayMeasure(request,env,row))return;const h=new Headers(request.headers);h.set('origin','https://yukvinc.com.tr');h.set('content-type','application/json');h.delete('content-length');await env.METRICS.fetch(new Request('https://yukvinc.com.tr/api/listing-event',{method:'POST',headers:h,body:JSON.stringify({id,kind:action==='call'?'phone':'whatsapp'})}));}catch{}})();
   if(ctx?.waitUntil)ctx.waitUntil(measure);else await measure;
  }
  const location=action==='call'?'tel:'+phone.tel:'https://wa.me/'+phone.whatsapp;
  return new Response(null,{status:302,headers:{location,'cache-control':'no-store','x-content-type-options':'nosniff'}});
 }catch{return fail('İletişim bağlantısı alınamadı.',503);}
}
