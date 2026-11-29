// Browser-local example data. Included only by the standalone demonstration Worker.
(() => {
  'use strict';
  const realFetch=window.fetch.bind(window),key='yukvinc-desk-demo-1';
  const now=()=>Math.floor(Date.now()/1000);
  const seed=[
    ['payment','Örnek Vinç · 35 ton','Bekleyen havale','pending'],
    ['support','Fotoğraf yüklemesi hakkında','Firma, ilan fotoğrafının incelenmesini istiyor.','open'],
    ['report','Örnek sepetli platform','İlan bilgisi için düzeltme talebi','open'],
    ['listing','Kiralık vinç · Meram','Konya / Meram','pending'],
    ['job','Depo için forklift talebi','Ankara / Sincan','pending'],
    ['radar','Örnek iş makinesi kiralama duyurusu','Örnek belediye','review']
  ];
  const initial=()=>({items:seed.map(([kind,title,detail,status],i)=>({kind,id:'ornek-'+(i+100),title,detail,status,created:now()-(i+1)*700,related:'ilan-'+i,events:[]})),activity:[]});
  let data;try{data=JSON.parse(sessionStorage.getItem(key))||initial();}catch{data=initial();}
  const response=(v,status=200)=>Response.json(v,{status});
  const write=()=>{try{sessionStorage.setItem(key,JSON.stringify(data));}catch{}};
  window.fetch=async function(input,init={}){
    const url=new URL(input,location.href),p=url.pathname;
    if(url.origin!==location.origin)return realFetch(input,init);
    const body=init.body?JSON.parse(init.body):{},method=init.method||'GET';
    if(p==='/admin/merkez/overview'){
      const open=data.items.filter(x=>!x.done),kind=url.searchParams.get('kind'),q=(url.searchParams.get('q')||'').toLocaleLowerCase('tr'),offset=Number(url.searchParams.get('offset'));
      const items=open.filter(x=>(!kind||x.kind===kind)&&[x.title,x.detail,x.id].join(' ').toLocaleLowerCase('tr').includes(q));
      const counts={};for(const x of open)counts[x.kind]=(counts[x.kind]||0)+1;
      return response({demo:true,items:items.slice(offset,offset+25),total:items.length,counts,activity:data.activity.slice(0,20),asOf:Date.now()});
    }
    if(p==='/admin/merkez/case'&&method==='GET'){
      const row=data.items.find(x=>x.id===url.searchParams.get('id')&&x.kind===url.searchParams.get('kind'));
      return row?response({...row,body:row.detail}):response({error:'Kayıt bulunamadı.'},404);
    }
    if(!['/admin/merkez/case','/admin/api/renewals','/api/admin-listings','/api/admin-job-requests','/api/admin-reports'].includes(p))return realFetch(input,init);
    const row=data.items.find(x=>x.id===(body.ticket||body.id));
    if(!row)return response({error:'Örnek kayıt bulunamadı.'},404);
    let action,note;
    if(body.action==='note'){if(row.events.some(e=>e.key===body.key))return response({ok:true});action='desk.note';note=body.note;}
    else{
      if(row.done||(body.from&&body.from!==row.status))return response({error:'Örnek kayıt zaten güncellendi.'},409);
      row.status=body.status||body.action;row.done=!(row.kind==='support'&&row.status==='reviewed');
      action=row.kind==='support'?'desk.support.'+row.status:'Örnek karar kaydedildi';
    }
    const entry={action,note,key:body.key,created_at:now(),entity_type:row.kind,entity_id:row.id,actor:'Örnek yönetici'};
    row.events.unshift(entry);data.activity.unshift(entry);write();return response({ok:true});
  };
})();
