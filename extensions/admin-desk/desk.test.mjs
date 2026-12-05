import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {caseInfo,overview,changeCase} from './desk-data.mjs';
import {withDesk} from './router.mjs';
function fixture(){
  const sql=new DatabaseSync(':memory:');
  sql.exec(`CREATE TABLE users(id TEXT,display_name TEXT);
  CREATE TABLE listings(id TEXT,title TEXT,description TEXT,city TEXT,district TEXT,status TEXT,created_at INTEGER);
  CREATE TABLE v222_renewals(id TEXT,listing_id TEXT,status TEXT,submitted_at INTEGER);
  CREATE TABLE listing_reports(id TEXT,listing_id TEXT,reason TEXT,status TEXT,created_at INTEGER);
  CREATE TABLE job_requests(id TEXT,title TEXT,description TEXT,city TEXT,district TEXT,status TEXT,created_at INTEGER);
  CREATE TABLE lead_radar_leads(id TEXT,title TEXT,source_excerpt TEXT,organization TEXT,status TEXT,created_at INTEGER);
  CREATE TABLE support_tickets(id TEXT,summary_redacted TEXT,status TEXT,created_at INTEGER,updated_at INTEGER);
  CREATE TABLE admin_activity(id INTEGER PRIMARY KEY,actor_user_id TEXT,action TEXT,entity_type TEXT,entity_id TEXT,metadata_json TEXT,created_at INTEGER DEFAULT(unixepoch()));
  INSERT INTO support_tickets VALUES('s','Fotoğraf','open',1,1);INSERT INTO users VALUES('a','Test');
  INSERT INTO listings VALUES('l','Meram vinç','Açıklama','Konya','Meram','pending',2);
  INSERT INTO v222_renewals VALUES('p','l','pending',3);`);
  return {prepare(query){const stmt=sql.prepare(query);let args=[];return {bind(...params){args=params;return this;},first:()=>stmt.get(...args),all:()=>({results:stmt.all(...args)}),run:()=>({meta:{changes:stmt.run(...args).changes}}),batch(){return stmt.columns().length?this.all():this.run();}};},batch(stmts){sql.exec('BEGIN');try{const r=stmts.map(s=>s.batch());sql.exec('COMMIT');return r;}catch(e){sql.exec('ROLLBACK');throw e;}}};
}
const url=q=>new URL('https://example.test/admin/merkez/overview?'+q);
test('Sort, filter, search and page queues on the actual SQL',async()=>{
 const db=fixture(),all=await overview(db,url(''));assert.deepEqual(all.items.map(x=>x.kind),['payment','support','listing']);
 assert.equal((await overview(db,url('kind=listing&q=Meram'))).total,1);assert.equal((await overview(db,url('offset=25'))).items.length,0);
 await assert.rejects(overview(db,url('offset=-1')));assert.equal((await caseInfo(db,'payment','p')).body,'l');
});
test('Notes retry once and support decisions are atomic with their audit entries',async()=>{
 const db=fixture(),entry={kind:'support',id:'s',action:'note',note:'İncelendi',key:'a123456789123456789'};
 await changeCase(db,'a',entry);await changeCase(db,'a',entry);
 assert.equal((await caseInfo(db,'support','s')).events.length,1);
 await changeCase(db,'a',{kind:'support',id:'s',action:'reviewed',from:'open'});
 await assert.rejects(changeCase(db,'a',{kind:'support',id:'s',action:'closed',from:'open'}));
 await changeCase(db,'a',{kind:'support',id:'s',action:'closed',from:'reviewed'});
 assert.equal((await caseInfo(db,'support','s')).events.length,3);assert.equal((await overview(db,url('kind=support'))).total,0);
});
const original="  const admin = location.pathname;\n  const root = document.querySelector('#v222-renewals');\n  const endpoint = admin ? 'a':'b';\n  function addPaymentDetails(){}\n'/assets/v222-renewals.css?v=3'";
function worker(authorized){
 return withDesk({fetch:()=>new Response('other')},{member:{client:original,css:'',panel:'<section>Ödeme</section>'},assets:{html:'merkez'},adminAccess:async()=>authorized?{admin:{id:'a'}}:{response:new Response(null,{status:403})},terms:()=>({price:299,regular_price:2999,payment:{iban:'ÖRNEK'}})});
}
test('All private resources use existing admin guard, reject cross-origin writes',async()=>{
 for(const path of ['','/case','/payment','/payment-data','/overview','/panel.js'])assert.equal((await worker(false).fetch(new Request('https://example.test/admin/merkez'+path),{})).status,403);
 const req=new Request('https://example.test/admin/merkez/case',{method:'POST',headers:{origin:'https://other.test'}});
 assert.equal((await worker(true).fetch(req,{})).status,403);
});
test('Member preview covers four states, no write endpoint',async()=>{
 for(const state of ['expired','pending','unavailable','active']){
   const u='https://example.test/admin/merkez/payment-data?state='+state;
   const d=await (await worker(true).fetch(new Request(u),{})).json();
   assert.equal(d.items.length,state==='active'?0:1);assert.equal(d.payment===null,state==='unavailable');
   if(state==='pending')assert.ok(d.items[0].ticket_id);
   assert.equal((await worker(true).fetch(new Request(u,{method:'POST'}),{})).status,405);
 }
});
