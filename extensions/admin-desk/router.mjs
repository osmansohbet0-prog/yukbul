import {overview,caseInfo,changeCase,fault} from './desk-data.mjs';

export const root='/admin/merkez';
const scenarios=['expired','pending','unavailable','active'];
const headers={'cache-control':'private, no-store','x-content-type-options':'nosniff','x-robots-tag':'noindex, nofollow','referrer-policy':'same-origin'};
function send(text,type,status=200){
  const h={...headers,'content-type':type+'; charset=utf-8'};
  if(type==='text/html')h['content-security-policy']="default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; frame-src 'self'; frame-ancestors 'self'; base-uri 'none'; form-action 'none'";
  return new Response(text,{status,headers:h});
}
const json=(v,status=200)=>send(JSON.stringify(v),'application/json',status);
export function previewClient(original){
  const a=original.indexOf('  const admin = location.pathname'),b=original.indexOf('  const root = document.querySelector',a);
  const api=original.indexOf('  const endpoint = admin ?'),end=original.indexOf('  function addPaymentDetails',api);
  if(a<0||b<=a||api<=b||end<=api||!original.includes('/assets/v222-renewals.css?v=3'))throw Error('Üye ödeme bileşeni değişti. Önizleme uyarlamasını doğrulayın.');
  const reader=`  async function api(body) {
    if (body) throw new Error('Önizleme salt okunurdur.');
    const response=await fetch('/admin/merkez/payment-data'+location.search,{cache:'no-store'});
    if(!response.ok) throw new Error('Önizleme verileri alınamadı.');
    return response.json();
  }\n`;
  return (original.slice(0,a)+'  const admin = false;\n'+original.slice(b,api)+reader+original.slice(end))
    .replace('/assets/v222-renewals.css?v=3',root+'/uye.css')
    .replace("submit.type = 'button';","submit.type = 'button'; submit.disabled=true; submit.setAttribute('disabled',''); submit.setAttribute('aria-disabled','true'); submit.title='Önizleme';")
    .replace('list.append(items);',"items.inert=true; list.append(items);");
}
export function withDesk(base,deps){
  const frameClient=previewClient(deps.member.client);
  return {...base,async fetch(request,env,ctx){
    const url=new URL(request.url),path=url.pathname.replace(/\/$/,'');
    if(path!==root&&!path.startsWith(root+'/')){
      const response=await base.fetch(request,env,ctx);
      if(path!=='/admin'||request.method!=='GET'||!response.ok||!response.headers.get('content-type')?.includes('text/html'))return response;
      return new HTMLRewriter().on('#dashboard .admin-heading',{element(e){e.append('<a class="button" href="/admin/merkez/">Yönetim merkezini aç ↗</a>',{html:true});}})
        .on('body',{element(e){e.append('<script defer src="/admin/merkez/nav.js"></script>',{html:true});}}).transform(response);
    }
    try{
      // This static helper contains only a fixed tab allowlist and is needed on the login screen as well.
      if(path===root+'/nav.js'&&request.method==='GET')return send(deps.assets.nav,'application/javascript');
      const auth=await deps.adminAccess({request,env,ctx});
      if(auth.response)return auth.response;
      if(!auth.admin?.id)throw fault(403,'Yönetici oturumu gerekli.');
      if(request.method==='POST'){
        if(path!==root+'/case')throw fault(405,'Bu ekran salt okunurdur.');
        if(request.headers.get('origin')!==url.origin)throw fault(403,'Kaynak doğrulanamadı.');
        if(!request.headers.get('content-type')?.includes('application/json'))throw fault(415,'JSON gerekli.');
        const data=await request.json().catch(()=>null);
        if(!data||typeof data!=='object')throw fault(400,'Geçersiz istek.');
        return json(await changeCase(env.DB,auth.admin.id,data));
      }
      if(request.method!=='GET')throw fault(405,'Yöntem desteklenmiyor.');
      if(path===root)return send(deps.assets.html,'text/html');
      if(path===root+'/panel.js')return send(deps.assets.client,'application/javascript');
      if(path===root+'/panel.css')return send(deps.assets.css,'text/css');
      if(path===root+'/overview')return json({...await overview(env.DB,url),demo:!!deps.demo});
      if(path===root+'/case')return json(await caseInfo(env.DB,url.searchParams.get('kind'),url.searchParams.get('id')));
      if(path===root+'/uye.js')return send(frameClient,'application/javascript');
      if(path===root+'/uye.css')return send(deps.member.css+'\nbody{font:16px/1.5 system-ui;color:#173537;padding:12px;margin:0}.button{padding:8px 12px}.yv2-renewal-bank dd{overflow-wrap:anywhere}button:disabled{opacity:.6}','text/css');
      const scenario=url.searchParams.get('state')||'expired';
      if(!scenarios.includes(scenario))throw fault(400,'Geçersiz ödeme durumu.');
      if(path===root+'/payment'){
        const html=scenario==='active'?'<p>İlanın yayın süresi devam ediyor. Üyenin hesabında ödeme paneli gösterilmiyor.</p>':deps.member.panel;
        return send('<!doctype html><html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/admin/merkez/uye.css"><script defer src="/admin/merkez/uye.js"></script><title>Üye ödeme önizlemesi</title></head><body>'+html+'</body></html>','text/html');
      }
      if(path===root+'/payment-data'){
        const terms=deps.terms(env);
        return json({price:terms.price,regular_price:terms.regular_price,payment:scenario==='unavailable'?null:terms.payment,
          items:scenario==='active'?[]:[{id:'ORNEK-ILAN',title:'Örnek vinç ilanı',expires_at:1,ticket_id:scenario==='pending'?'ORNEK-HAVALE':null}]});
      }
      throw fault(404,'Sayfa bulunamadı.');
    }catch(e){if(!e.status)console.error('[admin-desk]',e.name);return json({error:e.status?e.message:'Panel bilgileri alınamadı.'},e.status||503);}
  }};
}
