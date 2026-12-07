const ACTIVE=`(EXISTS(SELECT 1 FROM users u WHERE u.id=l.user_id AND u.role='admin') OR COALESCE(l.paid_until,0)>unixepoch() OR COALESCE(l.trial_expires_at,0)>unixepoch())`;
export async function onRequestGet({params,env}){
 const id=String(params.id||''),kind=String(params.kind||'');
 if(!/^[A-Za-z0-9_-]{8,80}$/.test(id)||!['call','whatsapp'].includes(kind)||!env.DB)return new Response('İletişim bağlantısı bulunamadı.',{status:404});
 try{
  const row=await env.DB.prepare(`SELECT l.contact_phone FROM listings l JOIN roadside_business_profiles p ON p.listing_id=l.id AND p.google_maps_url=l.google_maps_url
   WHERE l.id=? AND l.status='approved' AND COALESCE(l.service_category,l.category_detail,l.category) IN ('tow','mobile_tire') AND ${ACTIVE}`).bind(id).first();
  const digits=String(row?.contact_phone||'').replace(/\D/g,'');
  if(!row||digits.length<10||digits.length>15)return new Response('İletişim bilgisi bulunamadı.',{status:404});
  const trDigits=digits.startsWith('90')?digits:digits.startsWith('0')?'90'+digits.slice(1):'90'+digits;
  const destination=kind==='call'?'tel:+'+trDigits:'https://wa.me/'+trDigits;
  return new Response(null,{status:302,headers:{location:destination,'cache-control':'no-store','referrer-policy':'no-referrer','x-content-type-options':'nosniff'}});
 }catch{return new Response('İletişim bağlantısı şu anda kullanılamıyor.',{status:503})}
}
