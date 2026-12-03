import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {sqliteD1} from './fixtures/sqlite-d1.mjs';
import {digest} from '../functions/_lib/member.js';
import {onRequestGet,onRequestPost} from '../functions/api/roadside/position.js';

async function setup(){
 const DB=sqliteD1();
 DB.sqlite.exec("INSERT INTO users(id,email,email_norm,role) VALUES('member_123456','member@example.test','member@example.test','member'),('other_123456','other@example.test','other@example.test','member')");
 await DB.prepare('INSERT INTO user_sessions(token_hash,user_id,expires_at) VALUES(?,\'member_123456\',unixepoch()+3600)').bind(await digest('member-session')).run();
 DB.sqlite.exec("INSERT INTO listings(id,user_id,listing_type,category,title,description,city,district,contact_phone,status,created_at) VALUES ('tow_1234567890','member_123456','equipment','tow','Konya çekici','Yol yardım çekici hizmeti','Konya','Selçuklu','05551234567','approved',unixepoch()),('crane_123456789','member_123456','equipment','crane','Vinç kiralama','Şehir içi vinç','Konya','Meram','05551234567','approved',unixepoch()),('pendingtow_12345','other_123456','equipment','tow','Bekleyen çekici','Onay bekliyor','Konya','Karatay','05551234567','pending',unixepoch())");
 DB.sqlite.exec('UPDATE listings SET trial_expires_at=unixepoch()+86400');
 return{DB};
}
function ctx(env,{body,member=true,query='',path='/api/roadside/position'}={}){
 return{env,params:{},ctx:{waitUntil(){}},request:new Request('https://yukvinc.com.tr'+path+query,{
  method:body?'POST':'GET',
  headers:{origin:'https://yukvinc.com.tr','content-type':'application/json',
   ...(member?{cookie:'__Host-yv_member=member-session'}:{})},
  ...(body?{body:JSON.stringify(body)}:{})})};
}

test('yol yardım konum paylaşımı: oturum ve ilan denetimi',async()=>{
 const env=await setup();try{
  const anon=await onRequestPost(ctx(env,{body:{latitude:39.9,longitude:32.85,share:true},member:false}));
  assert.equal(anon.status,401);
  env.DB.sqlite.exec("UPDATE listings SET status='pending' WHERE id='tow_1234567890'"); const ineligible=await onRequestPost(ctx(env,{body:{latitude:39.9,longitude:32.85,share:true},member:true}));
  assert.equal(ineligible.status,400);
  assert.match((await ineligible.json()).error,/yayında değil/);
  const other=await onRequestPost(ctx(env,{body:{latitude:39.9,longitude:32.85,share:true},member:true}));
  assert.equal(other.status,400);
 }finally{env.DB.sqlite.close()}
});

test('yol yardım konum paylaşımı: geçerli operatör kaydeder, durdurur, hız sınırı uygular',async()=>{
 const env=await setup();try{
  const saved=await onRequestPost(ctx(env,{body:{latitude:39.9,longitude:32.85,share:true,accuracy_meters:12}}));
  assert.equal(saved.status,200);
  const body=await saved.json();
  assert.equal(body.ok,true);
  assert.ok(body.expires_at>Math.floor(Date.now()/1000)+150,'paylaşım en az ~2 dakika geçerli olmalı');
  const row=env.DB.sqlite.prepare('SELECT * FROM roadside_operator_positions WHERE user_id=?').get('member_123456');
  assert.equal(row.listing_id,'tow_1234567890');
  assert.equal(row.latitude,39.9);
  assert.equal(row.accuracy_meters,12);

  const throttled=await onRequestPost(ctx(env,{body:{latitude:39.91,longitude:32.86,share:true}}));
  const throttledBody=await throttled.json();
  assert.equal(throttledBody.ok,true);
  assert.equal(throttledBody.expires_at,body.expires_at,'çok hızlı yenileme eski kaydı korur');
  assert.equal(env.DB.sqlite.prepare('SELECT latitude FROM roadside_operator_positions WHERE user_id=?').get('member_123456').latitude,39.9);

  const stopped=await onRequestPost(ctx(env,{body:{share:false}}));
  assert.equal(stopped.status,200);
  assert.equal((await stopped.json()).stopped,true);
  assert.equal(env.DB.sqlite.prepare('SELECT COUNT(*) c FROM roadside_operator_positions').get().c,0);
 }finally{env.DB.sqlite.close()}
});

test('yol yardım konum paylaşımı: geçersiz veri reddedilir',async()=>{
 const env=await setup();try{
  for(const bad of [{latitude:91,longitude:0},{latitude:0,longitude:-181},{latitude:'x',longitude:0},{latitude:39.9,longitude:32.85,accuracy_meters:9999}]){
   const r=await onRequestPost(ctx(env,{body:{...bad,share:true}}));
   assert.equal(r.status,400,JSON.stringify(bad));
  }
 }finally{env.DB.sqlite.close()}
});

test('yol yardım canlı listesi: mesafe, yarıçap, süre sonu ve sıralama',async()=>{
 const env=await setup();try{
  const now=Math.floor(Date.now()/1000);
  env.DB.sqlite.exec(`INSERT INTO roadside_operator_positions(user_id,listing_id,latitude,longitude,updated_at,expires_at) VALUES
   ('member_123456','tow_1234567890',39.95,32.90,${now-60},${now+3600}),
   ('other_123456','pendingtow_12345',39.96,32.91,${now-60},${now+3600})`);
  const expired=env.DB.sqlite.prepare('SELECT COUNT(*) c FROM roadside_operator_positions WHERE expires_at<=?').get(now).c;
  assert.equal(expired,0);

  const near=await onRequestGet(ctx(env,{query:'?latitude=39.9&longitude=32.85&radius_km=50'}));
  assert.equal(near.status,200);
  const items=(await near.json()).items;
  assert.equal(items.length,1,'süresi dolmuş ve onaysız ilanlar listelenmez');
  assert.equal(items[0].listing_id,'tow_1234567890');
  assert.equal(items[0].title,'Konya çekici');
  assert.equal(items[0].category,'tow');
  assert.ok(items[0].distance_km>0&&items[0].distance_km<15);
  assert.ok(!('latitude' in items[0])&&!('longitude' in items[0]),'ham koordinat dışarı sızdırılmaz');
  assert.ok(!('contact_phone' in items[0]),'telefon doğrulanmış iletişim ucundan paylaşılır');

  const outside=await onRequestGet(ctx(env,{query:'?latitude=41.0&longitude=28.0&radius_km=5'}));
  assert.equal(((await outside.json()).items).length,0,'yarıçap dışı gösterilmez');

  env.DB.sqlite.exec('UPDATE roadside_operator_positions SET updated_at=unixepoch()-181 WHERE user_id=\'member_123456\'');
  const stale=await onRequestGet(ctx(env,{query:'?latitude=39.9&longitude=32.85&radius_km=50'}));
  assert.equal((await stale.json()).items.length,0);
  const absent=await onRequestGet(ctx(env,{query:'?radius_km=50'}));
  assert.equal(absent.status,400);
  const invalid=await onRequestGet(ctx(env,{query:'?latitude=999&longitude=0'}));
  assert.equal(invalid.status,400);
 }finally{env.DB.sqlite.close()}
});

test('roadside konum uçları worker rotasına kayıtlı',()=>{
 const src=readFileSync(new URL('../src/worker.js',import.meta.url),'utf8');
 assert.match(src,/roadside\/position/);
});



test('web nearby and Android share the same operator rows through Worker routing',async()=>{
 const {default:worker}=await import('../src/worker.js');
 const env=await setup();try{
  env.DB.sqlite.exec("UPDATE listings SET trial_expires_at=unixepoch()+86400 WHERE id='tow_1234567890'");
  const run=(opts)=>worker.fetch(ctx(env,opts).request,env,{waitUntil(){}});
  const shared=await run({body:{latitude:39.90,longitude:32.85,share:true}});
  assert.equal(shared.status,200);
  const android=await run({query:'?latitude=39.90&longitude=32.85&radius_km=50'});
  assert.equal(android.status,200);
  assert.equal((await android.json()).items[0].listing_id,'tow_1234567890');
  const web=await run({path:'/api/ai/nearby',body:{latitude:39.90,longitude:32.85,radius_km:50}});
  assert.equal(web.status,200);
  assert.equal((await web.json()).items[0].id,'tow_1234567890');
  const stopped=await run({body:{share:false}});
  assert.equal(stopped.status,200);
  const after=await run({path:'/api/ai/nearby',body:{latitude:39.90,longitude:32.85,radius_km:50}});
  assert.equal((await after.json()).items.length,0);
 }finally{env.DB.sqlite.close()}
});

test('paused or expired operator listings never become live',async()=>{
 const env=await setup();try{
  const body={latitude:39.9,longitude:32.85,share:true};
  const r=await onRequestPost(ctx(env,{body})); assert.equal(r.status,200);
  env.DB.sqlite.exec("UPDATE listings SET member_paused_at=unixepoch() WHERE id='tow_1234567890'");
  assert.equal((await (await onRequestGet(ctx(env,{query:'?latitude=39.9&longitude=32.85'}))).json()).items.length,0);
  assert.equal((await onRequestPost(ctx(env,{body}))).status,400);
  env.DB.sqlite.exec("UPDATE listings SET member_paused_at=NULL,trial_expires_at=unixepoch()-1,paid_until=NULL WHERE id='tow_1234567890'");
  assert.equal((await onRequestPost(ctx(env,{body}))).status,400);
 }finally{env.DB.sqlite.close()}
});
