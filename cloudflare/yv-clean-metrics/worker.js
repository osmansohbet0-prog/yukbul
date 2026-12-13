const DB_ERROR = "Ä°statistikler Åu anda alÄ±namÄ±yor.";
const COOKIE_ADMIN = "__Host-yv_admin";
const COOKIE_MEMBER = "__Host-yv_member";
function cookie(request,name) {
  const raw = request.headers.get("cookie") || "";
  const value = raw.split(";").map(x=>x.trim()).find(x=>x.startsWith(name+"="));
  try { return value ? decodeURIComponent(value.slice(name.length+1)) : ""; } catch { return ""; }
}
async function hash(token) {
  const digest=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(token));
  return [...new Uint8Array(digest)].map(x=>x.toString(16).padStart(2,"0")).join("");
}
function escapeHtml(value) {
  return String(value ?? "").replace(/[&<>"']/g,ch=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[ch]));
}
const headers={"content-type":"text/html; charset=utf-8","cache-control":"private, no-store","x-robots-tag":"noindex, nofollow"};
export default {async fetch(request,env) {
  const path=new URL(request.url).pathname;
  if(path!=="/hesabim/temiz-istatistikler/" && path!=="/hesabim/temiz-istatistikler") return new Response("Sayfa bulunamadÄ±.",{status:404});
  if(request.method!=="GET") return new Response("YÃ¶ntem desteklenmiyor.",{status:405});
  try {
    const now=Math.floor(Date.now()/1000);
    const a=cookie(request,COOKIE_ADMIN),m=cookie(request,COOKIE_MEMBER);
    const admin=a?await env.DB.prepare("SELECT u.id FROM admin_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='admin'").bind(await hash(a),now).first():null;
    const member=!admin&&m?await env.DB.prepare("SELECT u.id FROM user_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='member'").bind(await hash(m),now).first():null;
    if(!admin&&!member) return Response.redirect(new URL("/giris/",request.url),302);
    const cut=await env.DB.prepare("SELECT day,created_at FROM listing_metric_clean_cutover WHERE id=1").first();
    if(!cut) return new Response(DB_ERROR,{status:503,headers});
    const [listings,events,baselines]=await Promise.all([
      (admin?env.DB.prepare("SELECT id,title FROM listings WHERE status<>'deleted' ORDER BY created_at DESC LIMIT 500"):env.DB.prepare("SELECT id,title FROM listings WHERE status<>'deleted' AND user_id=? ORDER BY created_at DESC LIMIT 500").bind(member.id)).all(),
      env.DB.prepare("SELECT listing_id,day,kind,count FROM listing_metrics_daily WHERE day>=?").bind(cut.day).all(),
      env.DB.prepare("SELECT listing_id,kind,count FROM listing_metric_clean_baseline").all()
    ]);
    const base=new Map((baselines.results||[]).map(x=>[x.listing_id+"|"+x.kind,Number(x.count)||0]));
    const rows=new Map((listings.results||[]).map(x=>[x.id,{title:x.title,view:0,phone:0,whatsapp:0}]));
    for(const e of events.results||[]) {
      const row=rows.get(e.listing_id);
      if(!row||!["view","phone","whatsapp"].includes(e.kind)) continue;
      const old=e.day===cut.day?(base.get(e.listing_id+"|"+e.kind)||0):0;
      row[e.kind]+=Math.max(0,Number(e.count||0)-old);
    }
    const totals={view:0,phone:0,whatsapp:0};
    for(const row of rows.values())for(const k of Object.keys(totals))totals[k]+=row[k];
    const since=new Intl.DateTimeFormat("tr-TR",{dateStyle:"long",timeStyle:"short",timeZone:"Europe/Istanbul"}).format(new Date(cut.created_at*1000));
    const table=[...rows.values()].map(r=>"<tr><th scope='row'>"+escapeHtml(r.title)+"</th><td>"+r.view+"</td><td>"+r.phone+"</td><td>"+r.whatsapp+"</td></tr>").join("");
    const html="<!doctype html><html lang='tr'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><meta name='robots' content='noindex,nofollow'><title>Temiz ilan istatistikleri | YÃ¼kVinÃ§</title><style>body{margin:0;background:#f5f7f6;color:#172d35;font:16px system-ui,Arial,sans-serif}header{background:#172d35;color:white;padding:18px max(16px,calc((100% - 1080px)/2))}a{color:inherit}header a{color:white;margin-right:18px}main{max-width:1080px;margin:auto;padding:24px 16px}h1{font-size:1.75rem}.note{color:#526360}.cards{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px;margin:22px 0}.cards div{background:white;border:1px solid #ddd;border-radius:12px;padding:16px}.cards strong{display:block;font-size:1.75rem;color:#172d35}.cards span{font-size:.9rem}.table{overflow:auto;background:white;border-radius:12px}table{width:100%;border-collapse:collapse;text-align:left}th,td{padding:13px;border-bottom:1px solid #e6ebe8}th{min-width:190px}td{min-width:90px}tr:last-child th,tr:last-child td{border:0}@media(max-width:640px){.cards{gap:6px}.cards div{padding:10px}.cards strong{font-size:1.25rem}h1{font-size:1.35rem}}</style></head><body><header><a href='/'>YÃ¼kVinÃ§</a><a href='/hesabim/'>HesabÄ±m</a></header><main><h1>Temiz ilan istatistikleri</h1><p class='note'>"+escapeHtml(since)+" sonrasÄ± Â· YÃ¶netici ve ilan sahibinin kendi etkileÅimleri sayÄ±lmaz. Eski istatistikler HesabÄ±m bÃ¶lÃ¼mÃ¼nde korunur. Arama ve WhatsApp sayÄ±larÄ± buton tÄ±klamalarÄ±dÄ±r; gerÃ§ekleÅen gÃ¶rÃ¼Åmeyi gÃ¶stermez.</p><section class='cards'><div><strong>"+totals.view+"</strong><span>GÃ¶rÃ¼ntÃ¼lenme</span></div><div><strong>"+totals.phone+"</strong><span>Arama tÄ±klamasÄ±</span></div><div><strong>"+totals.whatsapp+"</strong><span>WhatsApp tÄ±klamasÄ±</span></div></section><div class='table'><table><thead><tr><th>Ä°lan</th><th>GÃ¶rÃ¼ntÃ¼leme</th><th>Arama</th><th>WhatsApp</th></tr></thead><tbody>"+(table||"<tr><td colspan='4'>HenÃ¼z ilan bulunmuyor.</td></tr>")+"</tbody></table></div></main></body></html>";
    return new Response(html,{headers});
  } catch { return new Response(DB_ERROR,{status:503,headers}); }
}};