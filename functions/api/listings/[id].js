import {reviewByRules,saveRuleReview} from '../../_lib/moderation.js';
import {json,fail,readMemberJson,requireMember,currentMember,randomId,limited} from '../../_lib/member.js';
import {currentAdmin} from '../../_lib/core.js';
import {listingError,listingFailure} from '../../_lib/listing-errors.js';
import {validateListing,contentHash,moderation,replacePhotos,validatePhotoPayloads,reviewListingInBackground,findNearDuplicate,redactForAI} from '../../_lib/listings.js';
export async function onRequestGet({params,request,env}){const id=String(params.id||'');if(!/^[A-Za-z0-9_-]{8,80}$/.test(id)||!env.DB)return fail('İlan bulunamadı.',404);const user=await currentMember(request,env);const row=await env.DB.prepare("SELECT id,(SELECT source FROM listing_directory directory_public WHERE directory_public.listing_id=listings.id) AS public_source,EXISTS(SELECT 1 FROM users listing_owner WHERE listing_owner.id=listings.user_id AND listing_owner.role='admin') AS owner_is_admin,user_id,listing_type,COALESCE(service_category,category_detail,category) AS category,title,description,city,district,address,price_amount,price_unit,contact_phone,status,created_at,trial_expires_at,paid_until,package_tier,business_name FROM listings WHERE id=? AND status<>'deleted'").bind(id).first();if(!row)return fail('İlan bulunamadı.',404);const owner=row.user_id===user?.id||Boolean(await currentAdmin(request,env));const now=Math.floor(Date.now()/1000),expired=!row.owner_is_admin&&row.category!=='operator'&&Number(row.paid_until||0)<=now&&Number(row.trial_expires_at||0)<=now;if((row.status!=='approved'||expired)&&!owner)return fail('İlan bulunamadı.',404);const{results:photos=[]}=await env.DB.prepare('SELECT id FROM listing_photos WHERE listing_id=? ORDER BY sort_order').bind(id).all();const listing={...row,package_tier:row.package_tier||'standard'};delete listing.user_id;delete listing.owner_is_admin;if(!owner){delete listing.address;delete listing.contact_phone}return json({listing,photos:photos.map(x=>`/api/listing-photo/${x.id}`)})}
function isPhotoOnlyApprovedUpdate(old,item,x,kind){
 const clean=value=>String(value??'').trim()||null;
 const priceUnit=x.price_unit==='arayiniz'?'arayiniz':item.price_amount==null?null:clean(x.price_unit);
 const oldAmount=old.price_amount==null?null:Number(old.price_amount);
 return old.status==='approved'
  && old.listing_type===kind
  && old.category===item.category
  && clean(old.title)===clean(item.title)
  && clean(old.description)===clean(item.description)
  && clean(old.city)===clean(item.city)
  && clean(old.district)===clean(item.district)
  && clean(old.address)===clean(item.address)
  && oldAmount===item.price_amount
  && old.price_unit===priceUnit
  && clean(old.contact_phone)===clean(item.contact_phone)
  && clean(old.business_name)===clean(item.business_name);
}
export async function onRequestPatch(context){
 try{
  const a=await requireMember(context);
  if(a.response){const status=a.response.status;return listingError(status===401?'AUTH_REQUIRED':status===503?'DB_BINDING_MISSING':'VALIDATION_FAILED',context.request,status)}
  const id=String(context.params.id||''),d=await readMemberJson(context.request,20000000),x=d.listing||{};
  const old=await context.env.DB.prepare('SELECT id,status,listing_type,COALESCE(service_category,category_detail,category) AS category,title,description,city,district,address,price_amount,price_unit,contact_phone,business_name FROM listings WHERE id=? AND user_id=?').bind(id,a.member.id).first();
  if(d.action==='appeal'){
   if(!old||!['flagged','rejected','pending'].includes(old.status))return fail('İtiraz için ilan bulunamadı.',404);
   const note=String(d.message||'').trim();if(note.length<10||note.length>1000)return fail('İtirazınız 10–1000 karakter olmalı.');
   if(await limited(context.env,context.request,'report',3,3600))return fail('Lütfen daha sonra tekrar deneyin.',429);
   await context.env.DB.prepare('INSERT INTO listing_appeals(id,listing_id,user_id,message_redacted) VALUES(?,?,?,?)').bind(randomId(16),id,a.member.id,redactForAI(note)).run();
   return json({ok:true,message:'İtirazın yöneticiye iletildi.'});
  }
  if(!old||!['pending','rejected','flagged','approved'].includes(old.status))return fail('Yalnızca kendi yayında olmayan ilanını düzenleyebilirsin.',404);
  const err=validateListing(x);if(err)return fail(err);
  if(d.photos!==undefined)validatePhotoPayloads(d.photos);
  if(d.privacy_ok!==true)return fail('İletişim bilgilerinin ilan detayında yayımlanmasına onay vermelisin.',400);
  const kind=x.category==='operator'?'operator_job':'equipment';
  const item={...x,listing_type:kind,price_amount:kind==='operator_job'||x.price_amount===''?null:(x.price_amount==null?null:Number(x.price_amount))};
  const photoOnly=Array.isArray(d.photos)&&isPhotoOnlyApprovedUpdate(old,item,x,kind);
  if(photoOnly&&!d.photos.length)return fail('En az bir fotoğraf bırakmalısın.',400);
  const hash=await contentHash(item);
  if(!photoOnly){
   const dupe=await context.env.DB.prepare("SELECT id FROM listings WHERE content_hash=? AND id<>? AND status<>'deleted' AND created_at>?").bind(hash,id,Math.floor(Date.now()/1000)-90*86400).first();
   if(dupe)return fail('Aynı içerikle yakın zamanda ilan verilmiş.',409);
   const near=await findNearDuplicate(context.env.DB,a.member.id,item,id);
   if(near){
    try{await context.env.DB.prepare("INSERT INTO admin_activity(actor_user_id,action,entity_type,entity_id,metadata_json) VALUES(NULL,'ai.listing.duplicate_blocked','listing',?,?)").bind(near.id,JSON.stringify({title:String(x.title||'').slice(0,120),city:String(x.city||'').slice(0,80),reason:'Benzer ilan eşleşmesi nedeniyle tekrar ilan düzenlemesi engellendi.'})).run()}catch{}
    return fail('Bu düzenleme son 90 gündeki aynı konum ve benzer içerikli başka bir ilanına çok benziyor.',409);
   }
  }
  const rules=photoOnly?{flagged:false,reasons:[],comparison:{warning:false}}:await reviewByRules(context.env.DB,{...item,id},a.member.id);
  const flags=rules.reasons.map(r=>r.reason),status=photoOnly?'approved':rules.flagged?'flagged':'pending';
  await context.env.DB.prepare('UPDATE listings SET listing_type=?,category=?,category_detail=?,service_category=?,title=?,description=?,city=?,district=?,address=?,price_amount=?,price_unit=?,contact_phone=?,business_name=?,status=?,moderation_note=?,content_hash=?,updated_at=unixepoch() WHERE id=? AND user_id=?').bind(kind,item.category==='mobile_tire'?'tow':item.category==='manlift'?'machine':item.category,item.category==='manlift'?'manlift':null,item.category==='mobile_tire'?'mobile_tire':null,item.title.trim(),item.description.trim(),item.city.trim(),item.district.trim(),String(item.address||'').trim()||null,item.price_amount,item.price_unit==='arayiniz'?'arayiniz':item.price_amount==null?null:String(item.price_unit||'').trim()||null,String(item.contact_phone||'').trim()||null,String(item.business_name||'').trim()||null,status,photoOnly?(old.moderation_note||null):flags.length?flags.join(' · '):null,hash,id,a.member.id).run();
  if(Array.isArray(d.photos))await replacePhotos(context.env.DB,id,d.photos);
  if(photoOnly){
   await context.env.DB.prepare("INSERT INTO admin_activity(actor_user_id,action,entity_type,entity_id,metadata_json) VALUES(?,?,?,?,?)").bind(a.member.id,'listing.photos.member_updated','listing',id,JSON.stringify({photo_count:d.photos.length,approval_skipped:true})).run();
  }else await saveRuleReview(context.env.DB,id,rules);
  const reviewItem=photoOnly?{...item,_photo_update_only:true}:item;
  const review=reviewListingInBackground(context.env,id,a.member.id,reviewItem);
  if(context.ctx?.waitUntil)context.ctx.waitUntil(review);else await review;
  return json({ok:true,status,price_warning:rules.comparison.warning,message:photoOnly?'Fotoğraflar anında güncellendi; ilan yayında kaldı.':status==='flagged'?'İlanın tekrar incelemeye alındı.':'Değişiklikler onay bekliyor.'});
 }catch(e){return listingFailure(e,context.request,'listing-edit',500)}
}
export async function onRequestDelete(context){const a=await requireMember(context);if(a.response){const status=a.response.status;return listingError(status===401?'AUTH_REQUIRED':status===503?'DB_BINDING_MISSING':'VALIDATION_FAILED',context.request,status)}try{const id=String(context.params.id||''),r=await context.env.DB.prepare("UPDATE listings SET status='deleted',updated_at=unixepoch() WHERE id=? AND user_id=? AND status<>'deleted'").bind(id,a.member.id).run();return r.meta?.changes?json({ok:true}):fail('İlan bulunamadı.',404)}catch(error){return listingFailure(error,context.request,'listing-delete',500)}}
