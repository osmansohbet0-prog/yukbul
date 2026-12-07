import {json,fail,readJson,isAllowedOrigin} from '../../_lib/core.js';

const ACTIVE=`(EXISTS(SELECT 1 FROM users u WHERE u.id=l.user_id AND u.role='admin') OR COALESCE(l.paid_until,0)>unixepoch() OR COALESCE(l.trial_expires_at,0)>unixepoch())`;
const rad=n=>n*Math.PI/180;
function haversine(aLat,aLon,bLat,bLon){
 const dLat=rad(bLat-aLat),dLon=rad(bLon-aLon);
 const q=Math.sin(dLat/2)**2+Math.cos(rad(aLat))*Math.cos(rad(bLat))*Math.sin(dLon/2)**2;
 return 6371*2*Math.atan2(Math.sqrt(q),Math.sqrt(1-q));
}
export async function onRequestPost({request,env}){
 if(!isAllowedOrigin(request))return fail('İstek kaynağı doğrulanamadı.',403);
 if(!env.DB)return fail('Veritabanı kullanılamıyor.',503);
 let d;try{d=await readJson(request,2048)}catch{return fail('Konum isteği geçersiz.')}
 const latitude=Number(d.latitude),longitude=Number(d.longitude),radius=Number(d.radius_km??100),service=String(d.service||'all');
 if(!Number.isFinite(latitude)||latitude < -90||latitude>90||!Number.isFinite(longitude)||longitude < -180||longitude>180)return fail('Konum bilgisi geçersiz.');
 if(!Number.isFinite(radius)||radius<1||radius>250||!['all','tow','mobile_tire'].includes(service))return fail('Arama filtresi geçersiz.');
 const latDelta=radius/110.574,cos=Math.max(0.05,Math.cos(rad(latitude))),lonDelta=Math.min(180,radius/(111.32*cos));
 const services=service==='all'?['tow','mobile_tire']:[service];
 try{
  const sql=`SELECT l.id,l.title,l.business_name,l.city,l.district,COALESCE(l.service_category,l.category_detail,l.category) AS category,p.latitude,p.longitude,p.google_maps_url
   FROM listings l JOIN roadside_business_profiles p ON p.listing_id=l.id AND p.google_maps_url=l.google_maps_url
   WHERE l.status='approved' AND COALESCE(l.service_category,l.category_detail,l.category) IN (${services.map(()=>'?').join(',')})
   AND ${ACTIVE} AND p.latitude BETWEEN ? AND ? AND p.longitude BETWEEN ? AND ?
   ORDER BY l.created_at DESC LIMIT 1000`;
  const {results=[]}=await env.DB.prepare(sql).bind(...services,Math.max(-90,latitude-latDelta),Math.min(90,latitude+latDelta),Math.max(-180,longitude-lonDelta),Math.min(180,longitude+lonDelta)).all();
  const items=results.map(row=>({...row,distance_km:haversine(latitude,longitude,Number(row.latitude),Number(row.longitude))}))
   .filter(row=>row.distance_km<=radius).sort((a,b)=>a.distance_km-b.distance_km).slice(0,8)
   .map(row=>({id:row.id,title:row.title,business_name:row.business_name||'',city:row.city,district:row.district,category:row.category,
    latitude:Number(row.latitude),longitude:Number(row.longitude),google_maps_url:row.google_maps_url,distance_km:Math.round(row.distance_km*10)/10,
    detail_url:'/ilan/'+encodeURIComponent(row.id),call_url:'/api/roadside/contact/'+encodeURIComponent(row.id)+'/call',
    whatsapp_url:'/api/roadside/contact/'+encodeURIComponent(row.id)+'/whatsapp'}));
  return json({items,radius_km:radius,service,stored:false});
 }catch{return fail('Yakın yol yardım ilanları şu anda alınamadı.',503)}
}
