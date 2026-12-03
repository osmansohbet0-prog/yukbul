import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/roadside-worker.js';
import {sqliteD1} from './fixtures/sqlite-d1.mjs';
import {digest} from '../functions/_lib/member.js';
import {onRequestPost as recordMetric} from '../functions/api/listing-event.js';
test('contact links redirect safely; only external human clicks reach metrics gate',async()=>{
 const DB=sqliteD1(),events=[];
 try{
 DB.sqlite.exec("INSERT INTO users(id,email,email_norm,role,company_name) VALUES ('owner_test','owner@example.test','owner@example.test','member','Örnek Vinç'),('same_test','same@example.test','same@example.test','member','Ornek Vinc'),('external_test','other@example.test','other@example.test','member','Başka Firma')");
 DB.sqlite.exec("INSERT INTO listings(id,user_id,listing_type,category,title,description,city,district,contact_phone,status,created_at,trial_expires_at,business_name) VALUES('listing_contact_test','owner_test','equipment','tow','Deneme çekici','Deneme açıklaması','Konya','Selçuklu','05551234567','approved',unixepoch(),unixepoch()+10000,'Örnek Vinç')");
 for(const [id,t] of [['owner_test','owner-token'],['same_test','same-token'],['external_test','external-token']]) await DB.prepare('INSERT INTO user_sessions(token_hash,user_id,expires_at) VALUES(?,?,unixepoch()+3600)').bind(await digest(t),id).run();
 DB.sqlite.exec("INSERT INTO users(id,email,email_norm,role) VALUES ('admin_test','admin@example.test','admin@example.test','admin')");
 await DB.prepare("INSERT INTO admin_sessions(token_hash,user_id,expires_at) VALUES(?,'admin_test',unixepoch()+3600)").bind(await digest('admin-token')).run();
 const env={DB,METRICS_HASH_KEY:'fixture-metrics-key',METRICS:{fetch:async req=>{events.push(await req.clone().json());return recordMetric({request:req,env});}}};
 const request=async(action='call',token='',ua='YukVincAndroid',method='GET')=>{
   const pending=[];const h={'user-agent':ua,'cf-connecting-ip':'192.0.2.1',...(token?{cookie:(token==='admin-token'?'__Host-yv_admin=':'__Host-yv_member=')+token}:{})};
   const r=await worker.fetch(new Request('https://yukvinc.com.tr/api/listing-contact/listing_contact_test/'+action,{method,headers:h}),env,{waitUntil(p){pending.push(p)}});await Promise.all(pending);return r;
 };
 const call=await request('call','external-token');assert.equal(call.status,302);assert.equal(call.headers.get('location'),'tel:+905551234567');
 const wa=await request('whatsapp','external-token');assert.equal(wa.headers.get('location'),'https://wa.me/905551234567');
 assert.deepEqual(events.map(e=>e.kind),['phone','whatsapp']);
 assert.equal((await request('call','external-token')).status,302);
 assert.equal(DB.sqlite.prepare("SELECT count FROM listing_metrics_daily WHERE listing_id='listing_contact_test' AND kind='phone'").get().count,1);
 assert.equal((await request('call','admin-token')).status,302);
 assert.equal((await request('call','owner-token')).status,302);
 assert.equal((await request('call','same-token')).status,302);
 assert.equal((await request('call','','Smoke-Test-Bot')).status,302);
 assert.equal((await request('call','','YukVincAndroid','HEAD')).status,302);
 assert.equal(events.length,3);
 DB.sqlite.exec("UPDATE listings SET member_paused_at=unixepoch() WHERE id='listing_contact_test'");
 assert.equal((await request()).status,404);
 assert.equal(events.length,3);
 }finally{DB.sqlite.close()}
});
