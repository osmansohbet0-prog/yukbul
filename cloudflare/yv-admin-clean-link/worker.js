export default { async fetch(request, env) {
  const path = new URL(request.url).pathname;
  const response = await env.ORIGINAL.fetch(request);
  if (request.method !== "GET" || path !== "/admin/" || response.status !== 200 ||
      !(response.headers.get("content-type") || "").includes("text/html")) return response;
  const link = '<p><a class="button secondary" href="/hesabim/temiz-istatistikler/">Temiz ilan istatistikleri ↗</a></p><p><a class="button secondary" href="/indir/android/YukVinc.apk">Android uygulamasını indir</a></p><p><a class="button secondary" href="/admin/ilan-videolari/">İlan videolarını incele</a></p>';
  return new HTMLRewriter().on("#panel-usage .admin-panel-head", {
    element(el) { el.append(link, { html: true }); }
  }).transform(response);
}};