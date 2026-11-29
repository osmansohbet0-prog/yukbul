export const kinds = ['payment','listing','support','report','job','radar'];
const queue = `WITH queue(kind,id,title,detail,related,created,priority) AS (
 SELECT * FROM (
   SELECT 'payment',r.id,l.title,'Bekleyen havale',l.id,r.submitted_at,1 FROM v222_renewals r JOIN listings l ON l.id=r.listing_id WHERE r.status='pending'
   UNION ALL SELECT 'listing',id,title,coalesce(city,'') || ' / ' || coalesce(district,''),id,created_at,3 FROM listings WHERE status='pending'
 )
 UNION ALL SELECT 'support',id,summary_redacted,CASE status WHEN 'reviewed' THEN 'İncelemede' ELSE 'Yeni destek talebi' END,id,created_at,2 FROM support_tickets WHERE status IN ('open','reviewed')
 UNION ALL SELECT 'report',r.id,coalesce(l.title,'İlan şikâyeti'),r.reason,r.listing_id,r.created_at,2 FROM listing_reports r LEFT JOIN listings l ON l.id=r.listing_id WHERE r.status='open'
 UNION ALL SELECT 'job',id,title,coalesce(city,'') || ' / ' || coalesce(district,''),id,created_at,3 FROM job_requests WHERE status='pending'
 UNION ALL SELECT 'radar',id,title,coalesce(organization,''),id,created_at,4 FROM lead_radar_leads WHERE status='review'
) `;
const entity = {
  payment: ['v222_renewals','payment'], listing: ['listings','listing'], support: ['support_tickets','support'],
  report: ['listing_reports','report'], job: ['job_requests','job'], radar: ['lead_radar_leads','radar']
};
export function fault(status,message){return Object.assign(new Error(message),{status});}
export async function overview(db,url){
  const kind=url.searchParams.get('kind')||'', term=(url.searchParams.get('q')||'').trim().slice(0,120);
  if(kind && !kinds.includes(kind)) throw fault(400,'Geçersiz kayıt türü.');
  const offset=Number(url.searchParams.get('offset')||0);
  if(!Number.isSafeInteger(offset)||offset<0)throw fault(400,'Geçersiz sayfa.');
  const where=" WHERE (?='' OR kind=?) AND (?='' OR instr(lower(title || ' ' || detail || ' ' || id),lower(?))>0)";
  const bindings=[kind,kind,term,term];
  const [counts, page, total, recent]=await db.batch([
    db.prepare(queue+'SELECT kind,COUNT(*) n FROM queue GROUP BY kind'),
    db.prepare(queue+'SELECT * FROM queue'+where+' ORDER BY priority,created,id,kind LIMIT 25 OFFSET ?').bind(...bindings,offset),
    db.prepare(queue+'SELECT COUNT(*) n FROM queue'+where).bind(...bindings),
    db.prepare("SELECT id,action,entity_type,entity_id,created_at FROM admin_activity ORDER BY id DESC LIMIT 20")
  ]);
  return {counts:Object.fromEntries(counts.results.map(x=>[x.kind,x.n])),items:page.results,total:total.results[0].n,activity:recent.results,asOf:Date.now()};
}
export async function caseInfo(db,kind,id){
  if(!Object.hasOwn(entity,kind)||typeof id!=='string'||!id.length||id.length>120)throw fault(400,'Geçersiz kayıt.');
  const [table,type]=entity[kind];
  const source = {
    listing:"title,description AS body,status", job:"title,description AS body,status",
    payment:"(SELECT title FROM listings WHERE id=v222_renewals.listing_id) AS title, listing_id AS body,status",
    support:"'Destek talebi' AS title,summary_redacted AS body,status", report:"'İlan şikâyeti' AS title,reason AS body,status",
    radar:"title,coalesce(source_excerpt,organization,'') AS body,status"
  }[kind];
  const row=await db.prepare('SELECT '+source+' FROM '+table+' WHERE id=?').bind(id).first();
  if(!row)throw fault(404,'Kayıt bulunamadı.');
  const events=await db.prepare("SELECT a.action,a.created_at,CASE WHEN a.action='desk.note' THEN json_extract(a.metadata_json,'$.note') END note,coalesce(nullif(u.display_name,''),'Yönetim') actor FROM admin_activity a LEFT JOIN users u ON u.id=a.actor_user_id WHERE a.entity_type=? AND a.entity_id=? ORDER BY a.id DESC LIMIT 30").bind(type,id).all();
  return {...row,events:events.results};
}
export async function changeCase(db,actor,input){
  const {kind,id,action}=input;
  await caseInfo(db,kind,id);
  if(action==='note'){
    const note=String(input.note||'').trim(),key=String(input.key||'');
    if(!note||note.length>600||!/^[a-z0-9-]{16,60}$/i.test(key))throw fault(400,'1–600 karakterlik not ve işlem kimliği gerekli.');
    await db.prepare("INSERT INTO admin_activity(actor_user_id,action,entity_type,entity_id,metadata_json) SELECT ?,'desk.note',?,?,? WHERE NOT EXISTS(SELECT 1 FROM admin_activity WHERE actor_user_id=? AND action='desk.note' AND entity_type=? AND entity_id=? AND json_extract(metadata_json,'$.key')=?)")
      .bind(actor,kind,id,JSON.stringify({note,key}),actor,kind,id,key).run();
  }else if(kind==='support'&&['reviewed','closed'].includes(action)){
    const from=input.from;
    if(!['open','reviewed'].includes(from)||from===action)throw fault(409,'Talebin durumunu yenileyin.');
    const [result]=await db.batch([
      db.prepare('UPDATE support_tickets SET status=?,updated_at=unixepoch() WHERE id=? AND status=?').bind(action,id,from),
      db.prepare("INSERT INTO admin_activity(actor_user_id,action,entity_type,entity_id,metadata_json) SELECT ?,?,'support',?,? WHERE changes()=1").bind(actor,'desk.support.'+action,id,JSON.stringify({from,to:action}))
    ]);
    if(!result.meta.changes)throw fault(409,'Talep başka bir işlemle güncellendi.');
  }else throw fault(400,'Geçersiz işlem.');
  return {ok:true};
}
