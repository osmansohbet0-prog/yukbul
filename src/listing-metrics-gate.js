import {digest,readBoundedText} from '../functions/_lib/core.js';
import {contactNumber} from '../functions/_lib/contact-number.js';

const ADMIN_COOKIE='__Host-yv_admin', MEMBER_COOKIE='__Host-yv_member';
const ID=/^[A-Za-z0-9_-]{8,80}$/;
const BOT=/bot|crawler|spider|headless|preview|facebookexternalhit|curl|python|wget|release[-_ ]?test|smoke[-_ ]?test|emulator/i;
const fold=v=>String(v||'').trim().toLocaleLowerCase('tr').replace(/ı/g,'i').normalize('NFD').replace(/\p{M}/gu,'').replace(/[^a-z0-9]/g,'');
const phone=v=>contactNumber(v)?.tel||'';
function cookie(r,n){const x=(r.headers.get('cookie')||'').split(';').map(s=>s.trim()).find(s=>s.startsWith(n+'='));try{return x?decodeURIComponent(x.slice(n.length+1)):''}catch{return ''}}
const suppressed=()=>new Response(JSON.stringify({ok:true,measured:false}),{status:200,headers:{'content-type':'application/json; charset=utf-8','cache-control':'no-store'}});

async function isInternal(request,listingId,env){
 const a=cookie(request,ADMIN_COOKIE),m=cookie(request,MEMBER_COOKIE);
 if(!a&&!m)return false;
 const now=Math.floor(Date.now()/1000);
 if(a){const admin=await env.DB.prepare("SELECT u.id FROM admin_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='admin'").bind(await digest(a),now).first();if(admin||!m)return true;}
 if(!m)return false;
 const member=await env.DB.prepare("SELECT u.id,u.company_name,u.profile_phone,EXISTS(SELECT 1 FROM listings l WHERE l.user_id=u.id) AS is_advertiser FROM user_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='member'").bind(await digest(m),now).first();
 if(!member||member.is_advertiser)return true; // Preserve the existing advertiser exclusion.
 const item=await env.DB.prepare('SELECT l.user_id,l.business_name,l.contact_phone,u.company_name,u.profile_phone FROM listings l LEFT JOIN users u ON u.id=l.user_id WHERE l.id=?').bind(listingId).first();
 if(!item||item.user_id===member.id)return true;
 const company=fold(member.company_name), p=phone(member.profile_phone);
 return Boolean(company&&(company===fold(item.company_name)||company===fold(item.business_name))||p&&(p===phone(item.profile_phone)||p===phone(item.contact_phone)));
}

export default {async fetch(request,env){
 const path=new URL(request.url).pathname;
 if(path!=='/api/listing-event'||request.method!=='POST')return env.ORIGINAL.fetch(request);
 const ua=request.headers.get('user-agent')||'';
 if(!ua||BOT.test(ua)||request.cf?.botManagement?.verifiedBot||request.headers.get('x-yv-test')==='1')return suppressed();
 let event;try{event=JSON.parse(await readBoundedText(request.clone(),2048))}catch{return env.ORIGINAL.fetch(request)}
 const id=String(event?.id??'');if(!ID.test(id))return env.ORIGINAL.fetch(request);
 try{if(await isInternal(request,id,env))return suppressed()}catch{return suppressed()}
 return env.ORIGINAL.fetch(request); // Existing HMAC and 30-minute dedup remain authoritative.
}};
