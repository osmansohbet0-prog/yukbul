import {readFile,writeFile} from 'node:fs/promises';
import {readAssets} from './integrate.mjs';
import {previewClient} from './router.mjs';

// Build a static GET-only Worker. It has no database, credentials, inherited
// Worker or runtime administration API. All example changes stay in the tab.
const [input,output]=process.argv.slice(2);
if(!input||!output)throw Error('node build-demo.mjs MEMBER_RENDERER_JSON DEMO_WORKER_MJS');
const member=JSON.parse(await readFile(input,'utf8')),assets=await readAssets();
const local=await readFile(new URL('./preview.js',import.meta.url),'utf8');
const root='/admin/merkez';
const frame=standby=>'<!doctype html><html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Örnek üye ekranı</title><link rel="stylesheet" href="'+root+'/uye.css"><script defer src="'+root+'/uye.js"></script></head><body>'+(standby?'<p>İlanın yayın süresi devam ediyor. Üyenin hesabında ödeme paneli gösterilmiyor.</p>':member.panel)+'</body></html>';
const files={
  [root+'/']:['text/html',assets.html.replace('<script defer','<script defer src="'+root+'/example.js"></script><script defer')],
  [root+'/panel.css']:['text/css',assets.css],[root+'/panel.js']:['application/javascript',assets.client],
  [root+'/example.js']:['application/javascript',local],[root+'/uye.css']:['text/css',member.css+'\nbody{font:16px/1.5 system-ui;padding:12px;color:#173537}button{padding:8px}.yv2-renewal-bank dd{overflow-wrap:anywhere}'],
  [root+'/uye.js']:['application/javascript',previewClient(member.client)],[root+'/payment']:['text/html',frame(false)],
  [root+'/payment-active']:['text/html',frame(true)]
};
const worker=`const files=`+JSON.stringify(files)+`;
export default {async fetch(req){
 const url=new URL(req.url),p=url.pathname,h={'x-content-type-options':'nosniff','cache-control':'no-store','x-robots-tag':'noindex,nofollow','referrer-policy':'no-referrer'};
 if(!['GET','HEAD'].includes(req.method))return new Response(null,{status:405,headers:h});
 if(p==='/'||p==='/admin/merkez')return Response.redirect(url.origin+'/admin/merkez/',302);
 const state=url.searchParams.get('state')||'expired';
 if(p==='/admin/merkez/payment-data'){
   const body={price:299,regular_price:2999,payment:state==='unavailable'?null:{recipient:'Örnek firma',iban:'ÖRNEK IBAN · ödeme yapılamaz'},items:state==='active'?[]:[{id:'ORNEK-ILAN',title:'Örnek vinç ilanı',expires_at:1,ticket_id:state==='pending'?'ORNEK':null}]};
   return new Response(req.method==='HEAD'?null:JSON.stringify(body),{headers:{...h,'content-type':'application/json'}});
 }
 const file=files[p==='/admin/merkez/payment'&&state==='active'?p+'-active':p];
 if(!file)return new Response('Bulunamadı',{status:404,headers:h});
 h['content-type']=file[0]+'; charset=utf-8';
 h['content-security-policy']="default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-src 'self'; frame-ancestors 'self'; form-action 'none'; base-uri 'none'";
 return new Response(req.method==='HEAD'?null:file[1],{headers:h});
}};`;
await writeFile(output,worker);
