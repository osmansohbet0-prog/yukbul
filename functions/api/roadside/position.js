import {json,fail,readJson,isAllowedOrigin} from '../../_lib/core.js';
import {currentMember} from '../../_lib/member.js';
const number=value=>value===null||value===undefined||typeof value==="boolean"||String(value).trim()===""?NaN:Number(value);
const haversine=(a,b)=>{const r=Math.PI/180,dLat=(b.latitude-a.latitude)*r,dLon=(b.longitude-a.longitude)*r,h=Math.sin(dLat/2)**2+Math.cos(a.latitude*r)*Math.cos(b.latitude*r)*Math.sin(dLon/2)**2;return 12742*Math.asin(Math.sqrt(h))};
const POSITION_TTL_SECONDS=180;
const MIN_REFRESH_SECONDS=20;

export async function freshRoadsideRows(db, now=Math.floor(Date.now()/1000)) {
  const{results:rows=[]}=await db.prepare("SELECT p.listing_id,p.latitude,p.longitude,p.updated_at,p.expires_at,l.title,l.city,l.district,COALESCE(l.service_category,l.category_detail,l.category) AS category FROM roadside_operator_positions p JOIN listings l ON l.id=p.listing_id WHERE p.expires_at>? AND p.updated_at>? AND l.user_id=p.user_id AND EXISTS (SELECT 1 FROM users u WHERE u.id=p.user_id AND u.active=1 AND u.role=\'member\') AND l.status='approved' AND l.member_paused_at IS NULL AND (l.trial_expires_at>unixepoch() OR l.paid_until>unixepoch()) AND COALESCE(l.service_category,l.category_detail,l.category) IN ('tow','mobile_tire') LIMIT 200").bind(now,now-180).all();
  return rows;
}
export async function onRequestGet({request,env}){
 if(!isAllowedOrigin(request))return fail('Kaynak doğrulanamadı.',403);
 if(!env.DB)return fail('Yol yardım konumları şu anda kullanılamıyor.',503);
 try{
  const url=new URL(request.url);
  const lat=number(url.searchParams.get('latitude')),lon=number(url.searchParams.get('longitude'));
  const radius=Math.min(Math.max(number(url.searchParams.get('radius_km'))||50,1),200);
  if(!Number.isFinite(lat)||!Number.isFinite(lon)||lat<-90||lat>90||lon<-180||lon>180)return fail('Konum verisi geçersiz.');
  const now=Math.floor(Date.now()/1000);
  const rows=await freshRoadsideRows(env.DB,now);
  const items=rows.map(x=>({...x,distance_km:Math.round(haversine({latitude:lat,longitude:lon},x))})).filter(x=>x.distance_km<=radius).sort((a,b)=>a.distance_km-b.distance_km).slice(0,30).map(({latitude,longitude,accuracy_meters,...item})=>item);
  return json({items});
 }catch{return fail('Yol yardım konumları alınamadı.',503)}
}

export async function onRequestPost({request,env}){
 if(!isAllowedOrigin(request))return fail('Kaynak doğrulanamadı.',403);
 if(!env.DB)return fail('Yol yardım konum paylaşımı şu anda kullanılamıyor.',503);
 try{
  const member=await currentMember(request,env);
  if(!member)return fail('Konum paylaşımı için önce hesabına giriş yap.',401);
  const d=await readJson(request,256);
  if(typeof d.share!=="boolean")return fail("Paylaşım tercihi gerekli."); const share=d.share;
  const now=Math.floor(Date.now()/1000);
  if(!share){
   await env.DB.prepare('DELETE FROM roadside_operator_positions WHERE user_id=?').bind(member.id).run();
   return json({ok:true,stopped:true});
  }
  const lat=number(d.latitude),lon=number(d.longitude),accuracy=number(d.accuracy_meters);
  if(!Number.isFinite(lat)||!Number.isFinite(lon)||lat<-90||lat>90||lon<-180||lon>180)return fail('Konum verisi geçersiz.');
  if(d.accuracy_meters!=null&&(!Number.isFinite(accuracy)||accuracy<0||accuracy>5000))return fail('Konum hassasiyeti geçersiz.');
  const listing=await env.DB.prepare("SELECT id FROM listings WHERE user_id=? AND status='approved' AND member_paused_at IS NULL AND (trial_expires_at>unixepoch() OR paid_until>unixepoch()) AND COALESCE(service_category,category_detail,category) IN ('tow','mobile_tire') ORDER BY created_at DESC LIMIT 1").bind(member.id).first();
  if(!listing)return fail('Çekici veya mobil lastikçi ilanın yayında değil.');
  const existing=await env.DB.prepare('SELECT updated_at,expires_at FROM roadside_operator_positions WHERE user_id=?').bind(member.id).first();
  if(existing&&now-existing.updated_at<MIN_REFRESH_SECONDS)return json({ok:true,expires_at:existing.expires_at});
  const expires=now+POSITION_TTL_SECONDS;
  await env.DB.prepare('INSERT INTO roadside_operator_positions(user_id,listing_id,latitude,longitude,accuracy_meters,updated_at,expires_at) VALUES(?,?,?,?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET listing_id=excluded.listing_id,latitude=excluded.latitude,longitude=excluded.longitude,accuracy_meters=excluded.accuracy_meters,updated_at=excluded.updated_at,expires_at=excluded.expires_at').bind(member.id,listing.id,Math.round(lat*100)/100,Math.round(lon*100)/100,d.accuracy_meters!=null?accuracy:null,now,expires).run();
  await env.DB.prepare('DELETE FROM roadside_operator_positions WHERE expires_at<?').bind(now).run();
  return json({ok:true,expires_at:expires});
 }catch{return fail('Konum paylaşımı kaydedilemedi.',503)}
}
