export default { async fetch(request, env) {
  const path = new URL(request.url).pathname;
  const response = await env.ORIGINAL.fetch(request);
  if (request.method !== "GET" || path !== "/admin/" || response.status !== 200 ||
      !(response.headers.get("content-type") || "").includes("text/html")) return response;
  const link = '<div class="yv-admin-tools" style="display:flex;flex-wrap:wrap;gap:8px;max-width:100%"><a class="button secondary" href="/hesabim/temiz-istatistikler/">Temiz ilan istatistikleri ↗</a><a class="button secondary" href="/indir/android/YukVinc.apk">Android uygulamasını indir</a><a class="button secondary" href="/admin/ilan-videolari/">İlan videolarını incele</a></div>';
  return new HTMLRewriter().on("head", { element(el) { el.append('<style>#panel-usage .admin-panel-head{flex-wrap:wrap}</style>', { html: true }); } }).on("#panel-usage .admin-panel-head", {
    element(el) { el.append(link, { html: true }); }
  }).transform(response);
}};