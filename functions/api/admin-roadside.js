import {json,fail,readJson,requireAdmin,audit} from '../_lib/core.js';
import {normalizeGoogleMapsProfileUrl} from '../_lib/listings.js';

const ACTIVE=`(EXISTS(SELECT 1 FROM users u WHERE u.id=l.user_id AND u.role='admin') OR COALESCE(l.paid_until,0)>unixepoch() OR COALESCE(l.trial_expires_at,0)>unixepoch())`;
const validId=id=>/^[A-Za-z0-9_-]{8,80}$/.test(String(id||''));
export async function onRequestGet(context){
 const auth=await requireAdmin(context);if(auth.response)return auth.response;
 try{
  const {results=[]}=await context.env.DB.prepare(`SELECT l.id,l.title,l.business_name,l.city,l.district,l.status,
   COALESCE(l.service_category,l.category_detail,l.category) AS category,l.google_maps_url,
   p.google_maps_url AS verified_maps_url,p.latitude,p.longitude,p.verified_at,
   CASE WHEN l.status='approved' AND ${ACTIVE} THEN 1 ELSE 0 END AS eligible
   FROM listings l LEFT JOIN roadside_business_profiles p ON p.listing_id=l.id
   WHERE l.status<>'deleted' AND COALESCE(l.service_category,l.category_detail,l.category) IN ('tow','mobile_tire')
   ORDER BY l.created_at DESC LIMIT 300`).all();
  return json({items:results});
 }catch{return fail('Yol yardım ilanları alınamadı.',503)}
}
export async function onRequestPost(context){
 const auth=await requireAdmin(context);if(auth.response)return auth.response;
 let d;try{d=await readJson(context.request,4096)}catch{return fail('İstek gövdesi geçersiz.')}
 const id=String(d.listing_id||'');if(!validId(id))return fail('İlan seçimi geçersiz.');
 try{
  if(d.action==='remove'){
   await context.env.DB.prepare('DELETE FROM roadside_business_profiles WHERE listing_id=?').bind(id).run();
   await audit(context.env,auth.admin.id,'roadside.google_profile.remove','listing',id,{});
   return json({ok:true});
  }
  if(d.action!=='save')return fail('İşlem türü geçersiz.');
  const latitude=Number(d.latitude),longitude=Number(d.longitude);
  if(!Number.isFinite(latitude)||latitude < -90||latitude>90||!Number.isFinite(longitude)||longitude < -180||longitude>180)return fail('Enlem ve boylam aralığını kontrol edin.');
  const listing=await context.env.DB.prepare(`SELECT l.id,l.city,l.district,l.status,l.google_maps_url,
    COALESCE(l.service_category,l.category_detail,l.category) AS category
    FROM listings l WHERE l.id=? AND l.status='approved'
    AND COALESCE(l.service_category,l.category_detail,l.category) IN ('tow','mobile_tire') AND ${ACTIVE}`).bind(id).first();
  if(!listing)return fail('Yalnızca yayındaki ve etkin yol yardım ilanları doğrulanabilir.',409);
  const link=normalizeGoogleMapsProfileUrl(listing.google_maps_url);
  if(!link)return fail('İlana geçerli bir Google Haritalar işletme profil bağlantısı eklenmeli.',409);
  await context.env.DB.prepare(`INSERT INTO roadside_business_profiles(listing_id,google_maps_url,latitude,longitude,verified_by,verified_at,updated_at)
   VALUES(?,?,?,?,?,unixepoch(),unixepoch())
   ON CONFLICT(listing_id) DO UPDATE SET google_maps_url=excluded.google_maps_url,latitude=excluded.latitude,longitude=excluded.longitude,
    verified_by=excluded.verified_by,verified_at=unixepoch(),updated_at=unixepoch()`).bind(id,link,latitude,longitude,auth.admin.id).run();
  await audit(context.env,auth.admin.id,'roadside.google_profile.verify','listing',id,{city:listing.city,district:listing.district,latitude,longitude});
  return json({ok:true});
 }catch{return fail('Google Haritalar profili kaydedilemedi.',503)}
}
