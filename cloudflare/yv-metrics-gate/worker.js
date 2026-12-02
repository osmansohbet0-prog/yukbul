const ADMIN_COOKIE = "__Host-yv_admin";
const MEMBER_COOKIE = "__Host-yv_member";
const LISTING_ID = /^[A-Za-z0-9_-]{8,80}$/;

function readCookie(request, name) {
  const header = request.headers.get("cookie") || "";
  const item = header.split(";").map((part) => part.trim()).find((part) => part.startsWith(name + "="));
  if (!item) return "";
  try { return decodeURIComponent(item.slice(name.length + 1)); } catch { return ""; }
}

async function sha256Hex(value) {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(bytes)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function suppressed() {
  return new Response(JSON.stringify({ ok: true, measured: false }), {
    status: 200,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" }
  });
}

async function isInternal(request, listingId, env) {
  const adminToken = readCookie(request, ADMIN_COOKIE);
  const memberToken = readCookie(request, MEMBER_COOKIE);
  if (!adminToken && !memberToken) return false;

  const now = Math.floor(Date.now() / 1000);
  const checks = [];
  if (adminToken) {
    checks.push(env.DB.prepare("SELECT u.id FROM admin_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='admin'").bind(await sha256Hex(adminToken), now).first());
  } else {
    checks.push(Promise.resolve(null));
  }
  if (memberToken) {
    checks.push(env.DB.prepare("SELECT u.id FROM user_sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1 AND u.role='member'").bind(await sha256Hex(memberToken), now).first());
    checks.push(env.DB.prepare("SELECT user_id FROM listings WHERE id=?").bind(listingId).first());
  } else {
    checks.push(Promise.resolve(null), Promise.resolve(null));
  }
  const [admin, member, listing] = await Promise.all(checks);
  return Boolean(admin || (member && listing?.user_id != null && String(member.id) === String(listing.user_id)));
}

async function forwardMetric(request, env, listingId) {
  try {
    if (await isInternal(request, listingId, env)) return suppressed();
  } catch {
    // Fail closed when an authenticated account cannot be verified.
    return suppressed();
  }
  return env.ORIGINAL.fetch(request);
}

export default { async fetch(request, env) {
  const url = new URL(request.url);
  if (url.pathname !== "/api/listing-event" || request.method !== "POST") return env.ORIGINAL.fetch(request);
  let event;
  try {
    const raw = await request.clone().text();
    if (raw.length > 2048) return env.ORIGINAL.fetch(request);
    event = JSON.parse(raw);
  } catch { return env.ORIGINAL.fetch(request); }
  const listingId = String(event?.id ?? "");
  if (!LISTING_ID.test(listingId)) return env.ORIGINAL.fetch(request);
  return forwardMetric(request, env, listingId);
}};