(() => {
  'use strict';
  const $=id=>document.getElementById(id), base='/admin/merkez';
  const labels={payment:'Havale',listing:'İlan',support:'Destek',report:'Şikâyet',job:'İş talebi',radar:'İhale adayı'};
  const sections={isler:'İş kutusu',odeme:'Üye ödeme ekranı',gecmis:'İşlem geçmişi',araclar:'Yönetim araçları'};
  const tools=[
    ['İlan yönetimi','İlan oluşturma, düzenleme ve yayın kararları','listings'],
    ['Yenileme ve yayın süresi','Havale onayı ve ücretsiz yeniden yayınlama','listing-checks'],
    ['Firma rehberi','Firma kayıtları ve iletişim seçenekleri','directory'],
    ['Üye yönetimi','Üyelik ve hesap durumu','users'],
    ['Şikâyet yönetimi','Bildirimleri inceleme ve karar verme','reports'],
    ['Site ayarları','Mevcut görünüm ve içerik ayarları','design'],
    ['Kullanım raporları','Ziyaretler ve ilan etkileşimleri','usage'],
    ['İş talepleri ve teklifler','İş ve teklif kararları','/admin/is-teklifleri/'],
    ['İş Radarı','İhaleler ve yayın sırası','/admin/radar/'],
    ['Radar kaynakları','Duyuru kaynaklarının yönetimi','/admin/radar/kaynaklar/']
  ];
  const state={offset:0,kind:'',q:'',total:0,serial:0,selected:null,demo:false,confirm:null,caseSerial:0};
  const make=(tag,text,cls)=>{const el=document.createElement(tag);if(text!==undefined)el.textContent=text;if(cls)el.className=cls;return el;};
  function button(text,fn,cls){const b=make('button',text,cls);b.type='button';b.addEventListener('click',fn);return b;}
  const fmt=time=>new Date(time*1000).toLocaleString('tr-TR',{timeZone:'Europe/Istanbul',day:'2-digit',month:'2-digit',hour:'2-digit',minute:'2-digit'});
  const messages={'desk.note':'Yönetici notu eklendi','desk.support.reviewed':'Destek talebi incelemeye alındı','desk.support.closed':'Destek talebi kapatıldı','listing.status.update':'İlan durumu değişti','listing.create':'İlan oluşturuldu','listing.update':'İlan düzenlendi','listing.delete':'İlan silindi'};
  const empty=(target,msg)=>target.append(make('p',msg,'empty'));
  async function request(url,method='GET',body){
    const r=await fetch(url,{method,credentials:'same-origin',cache:'no-store',headers:body?{'Content-Type':'application/json'}:{},body:body?JSON.stringify(body):undefined});
    const d=await r.json().catch(()=>({}));
    if(!r.ok)throw Error(d.error||(r.status===401||r.status===403?'Yönetici oturumunuzu yenileyin.':'Veriler alınamadı.'));
    return d;
  }
  function showTool(target,label,description,route){
    const href=route.startsWith('/')?route:'/admin/?bolum='+route;
    const link=make('a');link.href=href;link.append(make('strong',label),make('small',description));
    target.append(link);
  }
  function showHistory(target,entries){
    target.replaceChildren();
    if(!entries.length)empty(target,'Henüz kayıt yok.');
    for(const e of entries){
      const row=make('div',undefined,'event'),info=make('div');
      info.append(make('strong',messages[e.action]||e.action),make('small',e.actor||[e.entity_type,e.entity_id].filter(Boolean).join(' · ')));
      row.append(info,make('small',fmt(e.created_at)));if(e.note)row.append(make('p',e.note));target.append(row);
    }
  }
  function render(data){
    state.total=data.total;state.demo=data.demo;
    $('env-tag').textContent=data.demo?'Örnek veriler · Tarayıcı önizlemesi':'Yönetici oturumu';
    if(data.demo)for(const a of $('tools').querySelectorAll('a')){a.removeAttribute('href');a.title='Bu araç yetkili sitede açılır.';}
    $('nav-count').textContent=Object.values(data.counts).reduce((a,n)=>a+Number(n),0);
    $('cards').replaceChildren();
    for(const [key,label] of [['payment','Bekleyen havale'],['listing','İlan onayı'],['support','Açık destek'],['report','Açık şikâyet']]){
      const b=button('',()=>{state.kind=key;$('filter').value=key;state.offset=0;load();},'metric');
      b.append(make('span',label),make('strong',data.counts[key]||0));$('cards').append(b);
    }
    $('queue').replaceChildren();
    for(const item of data.items){
      const row=make('article',undefined,'queue-row'),info=make('div');
      info.append(make('strong',item.title||'Başlıksız kayıt'),make('small',item.detail+' · '+fmt(item.created)));
      row.append(make('span',labels[item.kind],'pill '+item.kind),info,button('İncele',()=>openCase(item),'row-open'));$('queue').append(row);
    }
    if(!data.items.length)empty($('queue'),state.q||state.kind?'Bu filtrelerle kayıt bulunamadı.':'Bekleyen iş yok.');
    $('total').textContent=data.total+' kayıt';$('range').textContent=data.total?(state.offset+1)+'–'+Math.min(state.offset+25,data.total)+' / '+data.total:'0 kayıt';
    $('prev').disabled=!state.offset;$('next').disabled=state.offset+25>=data.total;
    showHistory($('history'),data.activity);
    $('feedback').textContent='Son güncelleme '+fmt(Math.floor(data.asOf/1000))+' · Türkiye saati';
  }
  async function load(){
    const n=++state.serial;
    try{
      const q=new URLSearchParams({kind:state.kind,q:state.q,offset:state.offset});
      const data=await request(base+'/overview?'+q);
      if(n!==state.serial)return;
      if(state.offset&&state.offset>=data.total){state.offset=Math.max(0,Math.floor((data.total-1)/25)*25);return load();}
      render(data);
    }catch(e){if(n===state.serial)$('feedback').textContent=e.message+' Yenile ile tekrar deneyin.';}
  }
  const dialog=$('record');
  function cancel(){state.confirm=null;$('confirm-area').hidden=true;$('reason').value='';}
  function action(label,details,execute,reason=false){
    $('actions').append(button(label,()=>{
      $('confirm-text').textContent=details;$('reason-label').hidden=!reason;$('confirm-area').hidden=false;
      state.confirm={execute,reason};$('confirm-go').focus();
    }));
  }
  function openManage(row){
    const t={radar:'/admin/radar/',listing:'/admin/?bolum=listings',job:'/admin/is-teklifleri/',report:'/admin/?bolum=reports',payment:'/admin/?bolum=listing-checks'}[row.kind];
    if(t&&!state.demo){const a=make('a','İlgili yönetim bölümünü aç');a.href=t;$('actions').append(a);}
  }
  function setupActions(row,detail){
    const id=row.id;
    const call=(url,method,body)=>request(url,method,body);
    if(row.kind==='payment'&&detail.status==='pending')action('Havaleyi onayla','Bankada havalenin ulaştığını kontrol ettim. Onay, bu üyeye ait koşulları karşılayan süresi dolmuş ilanları 30 gün yeniler.',()=>call('/admin/api/renewals','POST',{id:row.related,ticket:id,action:'approve'}));
    if(row.kind==='listing'&&detail.status==='pending'){
      action('İlanı yayınla','Bu ilan incelemeden geçerek yayına alınacak.',()=>call('/api/admin-listings','PATCH',{id,status:'approved',note:''}));
      action('İlanı reddet','İlan sahibine gösterilecek ret gerekçesini yazın.',note=>call('/api/admin-listings','PATCH',{id,status:'rejected',note}),true);
    }
    if(row.kind==='job'&&detail.status==='pending'){
      for(const [label,status] of [['İş talebini yayınla','open'],['İş talebini reddet','rejected']])action(label,'Kararın gerekçesini yazın.',reason=>call('/api/admin-job-requests','PATCH',{id,status,reason}),true);
    }
    if(row.kind==='report'&&detail.status==='open'){
      action('İncelendi','Şikâyet incelemesi tamamlanacak.',()=>call('/api/admin-reports','PATCH',{id,status:'reviewed'}));
      action('Geçersiz olarak kapat','Şikâyet geçersiz olarak kapatılacak.',()=>call('/api/admin-reports','PATCH',{id,status:'dismissed'}));
    }
    if(row.kind==='support'&&detail.status!=='closed'){
      for(const [label,to] of [['İncelemeye al','reviewed'],['Talebi kapat','closed']]){
        if(detail.status!==to)action(label,label+' işlemi geçmişe kaydedilecek.',()=>call(base+'/case','POST',{kind:row.kind,id,action:to,from:detail.status}));
      }
    }
    openManage(row);
  }
  async function openCase(row,reset=true){
    const serial=++state.caseSerial;state.selected=row;cancel();
    $('case-kind').textContent=labels[row.kind];$('case-title').textContent=row.title;
    $('case-ref').textContent='Kayıt '+row.id;$('case-body').textContent='Yükleniyor…';$('actions').replaceChildren();$('case-history').replaceChildren();
    if(reset){$('note').value='';$('case-msg').textContent='';}if(!dialog.open)dialog.showModal();
    try{
      const data=await request(base+'/case?'+new URLSearchParams({kind:row.kind,id:row.id}));
      if(serial!==state.caseSerial||!dialog.open)return;
      $('case-body').textContent=data.body||row.detail;$('case-title').textContent=data.title||row.title;
      showHistory($('case-history'),data.events);setupActions(row,data);
    }catch(e){if(serial===state.caseSerial)$('case-msg').textContent=e.message;}
  }
  let busy=false,noteKey='';
  async function save(fn,msg){
    if(busy)return;busy=true;
    const row=state.selected;$('confirm-go').disabled=true;$('note-form').querySelector('button').disabled=true;
    try{await fn();if(dialog.open&&state.selected===row){$('case-msg').textContent=msg;await openCase(row,false);}await load();}
    catch(e){$('case-msg').textContent=e.message;}
    finally{busy=false;$('confirm-go').disabled=false;$('note-form').querySelector('button').disabled=false;}
  }
  $('confirm-go').onclick=()=>{const c=state.confirm;if(!c)return;const val=$('reason').value.trim();if(c.reason&&!val){$('case-msg').textContent='Karar gerekçesini yazın.';return;}save(()=>c.execute(val),'Karar kaydedildi.');};
  $('confirm-cancel').onclick=cancel;$('close-case').onclick=()=>dialog.close();
  dialog.addEventListener('close',()=>{state.caseSerial++;noteKey='';});
  $('note').oninput=()=>{noteKey='';};
  $('note-form').onsubmit=e=>{e.preventDefault();const r=state.selected,note=$('note').value.trim();if(!note)return;noteKey ||= crypto.randomUUID();save(async()=>{await request(base+'/case','POST',{kind:r.kind,id:r.id,action:'note',note,key:noteKey});$('note').value='';noteKey='';},'Yönetici notu kaydedildi.');};
  for(const [k,v] of Object.entries(labels))$('filter').append(new Option(v,k));
  for(const t of tools)showTool($('tools'),...t);
  let timer;$('search').oninput=()=>{clearTimeout(timer);timer=setTimeout(()=>{state.q=$('search').value.trim();state.offset=0;load();},200);};
  $('filter').onchange=()=>{state.kind=$('filter').value;state.offset=0;load();};
  $('prev').onclick=()=>{state.offset-=25;load();};$('next').onclick=()=>{state.offset+=25;load();};
  $('refresh').onclick=load;$('scenario').onchange=()=>{$('frame').src=base+'/payment?state='+$('scenario').value;};
  function navigate(){const k=Object.hasOwn(sections,location.hash.slice(1))?location.hash.slice(1):'isler';for(const name of Object.keys(sections))$(name).hidden=name!==k;
    document.querySelectorAll('[data-page]').forEach(a=>{if(a.dataset.page===k)a.setAttribute('aria-current','page');else a.removeAttribute('aria-current');});$('page-title').textContent=sections[k];
    if(k==='odeme'&&!$('frame').getAttribute('src'))$('scenario').onchange();
  }
  window.addEventListener('hashchange',navigate);navigate();load();
  setInterval(()=>{if(!document.hidden&&!dialog.open)load();},60000);
})();
