// KROVA Sezon 1: sikke kazanma (doğrulanmış km) ve H3 res 9 altıgen alma.
// Supabase edge fonksiyonu "territory" (verify_jwt: true) — 8 Aralık 2026 dökümü.
import { createClient } from "npm:@supabase/supabase-js@2";
import * as h3 from "npm:h3-js@4.1.0";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const RES = 9, PARENT = 6;
const SEASON_START = Date.parse("2026-11-29T00:00:00Z") / 1000;
// tür → sikke ağırlığı ve kabul edilen en yüksek hız (m/s)
const RULES: Record<string, { w: number; max: number }> = {
  walk: { w: 1, max: 3.6 }, hike: { w: 1, max: 3.6 }, run: { w: 1, max: 7.5 }, bike: { w: 0.5, max: 20 },
};

const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
function hav(a: number, b: number, c: number, d: number) {
  const r = Math.PI / 180, x = Math.sin((c - a) * r / 2) ** 2 + Math.cos(a * r) * Math.cos(c * r) * Math.sin((d - b) * r / 2) ** 2;
  return 2 * 6371008.8 * Math.asin(Math.min(1, Math.sqrt(x)));
}
const dec = (hex: string) => BigInt("0x" + hex).toString();

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  const admin = createClient(URL_, SERVICE, { auth: { persistSession: false } });
  const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: { user } } = await admin.auth.getUser(jwt);
  if (!user) return json({ error: "auth" }, 401);
  let body: any; try { body = await req.json(); } catch { return json({ error: "body" }, 400); }

  if (body.action === "award") {
    const rule = RULES[body.kind];
    const id = String(body.activity_id || "").slice(0, 80);
    const pts: number[][] = Array.isArray(body.points) ? body.points : [];
    if (!rule || !id) return json({ ok: true, km: 0, skipped: "kind" });
    if (pts.length < 10 || pts.length > 30000) return json({ ok: true, km: 0, skipped: "points" });
    const now = Date.now() / 1000;
    if (pts[0][0] < SEASON_START || pts[pts.length - 1][0] > now + 600 || pts[0][0] < now - 30 * 86400) return json({ ok: true, km: 0, skipped: "time" });
    let good = 0, bad = 0;
    for (let i = 1; i < pts.length; i++) {
      const [t0, la0, lo0] = pts[i - 1], [t1, la1, lo1] = pts[i];
      const dt = t1 - t0;
      if (!(dt > 0) || ![la0, lo0, la1, lo1].every(Number.isFinite)) { bad++; continue; }
      const d = hav(la0, lo0, la1, lo1);
      if (dt > 180) continue;                    // sinyal boşluğu: sayılmaz
      if (d / dt > rule.max) { bad += d; continue; } // türüne göre imkânsız hız
      good += d;
    }
    if (good + bad > 0 && bad / (good + bad) > 0.25) return json({ ok: true, km: 0, skipped: "speed" });
    const { data, error } = await admin.rpc("wallet_award_internal", { p_uid: user.id, p_activity: id, p_kind: body.kind, p_km: Math.round(good) / 1000, p_weight: rule.w });
    if (error) return json({ error: error.message }, 500);
    return json(data);
  }

  if (body.action === "claim") {
    const hex = String(body.cell || "").toLowerCase();
    if (!h3.isValidCell(hex) || h3.getResolution(hex) !== RES) return json({ error: "cell" }, 400);
    const parent = dec(h3.cellToParent(hex, PARENT));
    const neighbors = h3.gridDisk(hex, 1).filter((n) => n !== hex).map(dec);
    const { data, error } = await admin.rpc("territory_claim_internal", { p_uid: user.id, p_cell: dec(hex), p_parent: parent, p_neighbors: neighbors });
    if (error) return json({ error: error.message }, 500);
    return json(data);
  }
  return json({ error: "action" }, 400);
});
