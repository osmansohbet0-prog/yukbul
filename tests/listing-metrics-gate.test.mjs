import test from 'node:test';
import assert from 'node:assert/strict';
import {sqliteD1} from './fixtures/sqlite-d1.mjs';
import {digest} from '../functions/_lib/member.js';
import {onRequestPost as recordMetric} from '../functions/api/listing-event.js';
import gate from '../src/listing-metrics-gate.js';
test('global metrics gate excludes admin, owner, same firm, bot and test; repeats are not additional clicks',async()=>{
 const DB=sqliteD1(),forwarded=[];
 try{
 DB.sqlite.exec("INSERT INTO users(id,email,email_norm,role,company_name) VALUES('owner_gate','owner@example.test','owner@example.test','member','Örnek Vinç'),('staff_gate','staff@example.test','staff@example.test','member','Ornek Vinc'),('external_gate','external@example.test','external@example.test','member','Farklı Firma'),('admin_gate','admin@example.test','admin@example.test','admin',NULL)");
 DB.sqlite.exec("INSERT INTO listings(id,user_id,listing_type,category,title,description,city,district,contact_phone,status,created_at,trial_expires_at,business_name) VALUES('gate_listing_test','owner_gate','equipment','tow','Deneme çekici','Deneme açıklaması','Konya','Selçuklu','05551234567','approved',unixepoch(),unixepoch()+10000,'Örnek Vinç')");
 for(const [id,t] of [['owner_gate','owner-token'],['staff_gate','staff-token'],['external_gate','external-token']])await DB.prepare('INSERT INTO user_sessions(token_hash,user_id,expires_at) VALUES(?,?,unixepoch()+3600)').bind(await digest(t),id).run();
 await DB.prepare("INSERT INTO admin_sessions(token_hash,user_id,expires_at) VALUES(?,'admin_gate',unixepoch()+3600)").bind(await digest('admin-token')).run();
 const env={DB,METRICS_HASH_KEY:'fixture-key',ORIGINAL:{fetch:async req=>{forwarded.push(await req.clone().json());return recordMetric({request:req,env});}}};
 const event=async({cookie='',ua='YukVincAndroid',testFlag=false}={})=>gate.fetch(new Request('https://yukvinc.com.tr/api/listing-event',{method:'POST',headers:{'content-type':'application/json','origin':'https://yukvinc.com.tr','cf-connecting-ip':'192.0.2.1','user-agent':ua,...(cookie?{cookie}:{}),...(testFlag?{'x-yv-test':'1'}:{})},body:JSON.stringify({id:'gate_listing_test',kind:'phone'})}),env);
 for(const options of [{cookie:'__Host-yv_admin=admin-token'},{cookie:'__Host-yv_member=owner-token'},{cookie:'__Host-yv_member=staff-token'},{ua:'Googlebot'},{ua:'YukVinc-Release-Test'},{testFlag:true}]){
   const r=await event(options);assert.equal((await r.json()).measured,false);
 }
 assert.equal(forwarded.length,0);
 assert.equal((await event({cookie:'__Host-yv_member=external-token'})).status,200);
 assert.equal((await event({cookie:'__Host-yv_member=external-token'})).status,200);
 assert.equal(forwarded.length,2);
 assert.equal(DB.sqlite.prepare("SELECT count FROM listing_metrics_daily WHERE listing_id='gate_listing_test' AND kind='phone'").get().count,1);
 }finally{DB.sqlite.close()}
});
