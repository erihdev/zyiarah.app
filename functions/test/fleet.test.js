"use strict";

// سائقو المؤسّسةِ إلى جانبِ مواصلات — تشغيل: node test/fleet.test.js (ضمن npm test).
//
// ═══ ما يحرسه ═══
//
// (أ) السياسةُ: مَن يُطلَبُ منه أوّلاً ومَن البديل، والافتراضُ هو السلوكُ القائم.
// (ب) العرضُ: بلا بياناتِ العميلةِ ولا اسمِ العاملة، وبلا سائقٍ ⇒ الشريكُ فوراً.
// (ج) القبولُ: الأوّلُ يَفوزُ وحدَه، وبياناتُ العميلةِ تُنسَخُ عندَه لا قبلَه.
// (د) الحركةُ والموقعُ: للسائقِ صاحبِ الرحلةِ وحدَه، وبالترتيب، وفي وقتِها.
// (هـ) المكنسة: تحويلٌ بعدَ المهلة، وتنبيهٌ مرّةً، وسائقٌ أُوقِفَ تُعادُ رحلتُه.
// (و) سباقُ القبولِ مع كتابةِ الإنشاء، وإلغاءٌ أثناءَ الإنشاء.

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const transport = require("../transport");
const fleet = require("../fleet");
const drivers = require("../drivers");

let passed = 0;
const tests = [];
const t = (name, fn) => tests.push([name, fn]);

/**
 * Firestore مزيّفٌ **يُرشّحُ المساواةَ** ويَرمي على قراءةٍ بعدَ كتابةٍ داخلَ
 * المعاملة (وهو ما تَفعلُه Firestore الحقيقيّة).
 * @param {object} seed
 * @return {object}
 */
function fakeDb(seed) {
  const store = new Map(Object.entries(seed).map(([k, v]) => [k, structuredCloneish(v)]));
  const apply = (p, obj) => {
    if (!store.has(p)) throw new Error("NOT_FOUND " + p);
    for (const [k, v] of Object.entries(obj)) {
      const ks = k.split(".");
      let cur = store.get(p);
      for (const x of ks.slice(0, -1)) cur = cur[x] = cur[x] || {};
      cur[ks[ks.length - 1]] = v;
    }
  };
  const snap = (p) => ({exists: store.has(p), id: p.split("/")[1], data: () => store.get(p)});
  const ref = (p) => ({path: p, get: async () => snap(p), update: async (o) => apply(p, o),
    set: async (o) => store.set(p, {...o})});
  const col = (c, filters = []) => ({
    doc: (id) => ref(`${c}/${id}`),
    where: (f, op, v) => {
      assert.strictEqual(op, "==");
      return col(c, [...filters, [f, v]]);
    },
    limit: () => col(c, filters),
    get: async () => ({docs: [...store.keys()].filter((k) => k.startsWith(c + "/") &&
      filters.every(([f, v]) => store.get(k)[f] === v)).map(snap)}),
  });
  return {store, collection: (c) => col(c), runTransaction: async (fn) => {
    let wrote = false;
    return fn({
      get: async (r) => {
        assert.ok(!wrote, "قراءةٌ بعدَ كتابةٍ داخلَ المعاملة");
        return snap(r.path);
      },
      update: (r, o) => {
        wrote = true;
        apply(r.path, o);
      },
    });
  }};
}
/**
 * @param {*} v
 * @return {*} نسخةٌ تُبقي الطوابعَ كما هي
 */
function structuredCloneish(v) {
  if (!v || typeof v !== "object" || v instanceof Date) return v;
  return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, structuredCloneish(x)]));
}

const NOW = new Date("2026-12-26T06:00:00Z");
const MIN = 60e3;
const CFG = transport.normalizeConfig({enabled: true, dispatch_policy: "own_first",
  hq_location: {latitude: 17.1, longitude: 42.6}, hq_label: "المقر", lead_minutes: 45});
const ORDER = {code: "A-1", status: "scheduled", is_paid: true, client_name: "نورة",
  client_phone: "0555", driver_id: "pool_worker_1", driver_name: "فاطمة", final_amount: 230,
  zone_name: "صبيا", location: {latitude: 17.2, longitude: 42.7},
  service_date: new Date(NOW.getTime() + 2 * 60 * MIN), hours_contracted: 4};
const DRIVERS = {
  "drivers/d1": {role: "driver", name: "سالم", phone: "0501", is_active: true}, "users/d1": {role: "driver"},
  "drivers/d2": {role: "driver", name: "علي", phone: "0502"}, "users/d2": {role: "driver"},
  // موقوفٌ، وبلا حساب، وعاملةٌ: لا يَصلُهم شيء.
  "drivers/d3": {role: "driver", is_suspended: true}, "users/d3": {role: "driver"},
  "drivers/ghost": {role: "driver"},
  "drivers/w1": {role: "worker"}, "users/w1": {role: "worker"},
};
const RIDE = "transport_rides/o1_outbound_1";
/**
 * @param {object} [cfg]
 * @return {object} شريكٌ مزيّف
 */
function partner(cfg) {
  const calls = [];
  return {name: "mowasalat", cfg: {}, calls, api: {
    createRide: async (_c, r) => {
      calls.push(["create", r.reference]);
      return (cfg && cfg.create) || {ok: true, httpStatus: 201, rideId: "m1", status: "requested", result: {}};
    },
    cancelRide: async (_c, id) => {
      calls.push(["cancel", id]);
      return {ok: true};
    }}};
}
/**
 * @param {object} seed
 * @param {object} [o] {partner, now, cfg}
 * @return {object}
 */
function env(seed, o = {}) {
  const db = fakeDb(seed);
  const pushes = [];
  const queuePush = async (...a) => pushes.push(a);
  const mk = (now, own) => ({cfg: o.cfg || CFG, provider: own, fallback: o.partner || null,
    partner: o.partner || null, own, providers: {fleet: own, mowasalat: o.partner || null},
    queuePush, now, GeoPoint: function(a, b) {
      this.latitude = a; this.longitude = b;
    }});
  const deps = (now = NOW) => mk(now, fleet.fleetProvider(db, {queuePush, now}));
  return {db, pushes, deps, order: () => db.store.get("orders/o1"), ride: () => db.store.get(RIDE),
    leg: () => db.store.get("orders/o1").transport.outbound,
    act: (uid, action, extra, now) => fleet.updateRide(db,
        {uid, rideId: "o1_outbound_1", action, ...extra}, deps(now))};
}
const offered = async (o) => {
  const e = env({"orders/o1": ORDER, ...DRIVERS}, o);
  await transport.requestLeg(e.db, "o1", "outbound", false, e.deps());
  return e;
};

t("(أ١) الافتراضُ الشريكُ وحدَه، والقيمُ الفاسدةُ تَقعُ على الافتراض", () => {
  const c = transport.normalizeConfig({dispatch_policy: "x", own_accept_minutes: 0});
  assert.strictEqual(c.dispatchPolicy, "partner_only");
  assert.strictEqual(c.ownAcceptMinutes, 10);
  assert.strictEqual(transport.normalizeConfig({own_accept_minutes: 25}).ownAcceptMinutes, 25);
});

t("(أ٢) كلُّ سياسةٍ: الأوّلُ والبديلُ، والخريطةُ تَحملُ الثلاثةَ للإلغاء", () => {
  const own = {name: "fleet"};
  const r = (p, key) => transport.resolveProviders({...CFG, baseUrl: "https://x", dispatchPolicy: p}, {apiKey: key}, own);
  const names = (x) => [x.provider && x.provider.name, x.fallback && x.fallback.name];
  assert.deepStrictEqual(names(r("partner_only", "k")), ["mowasalat", null]);
  assert.deepStrictEqual(names(r("own_first", "k")), ["fleet", "mowasalat"]);
  assert.deepStrictEqual(names(r("own_first", "")), ["fleet", null], "بلا مفتاحِ مواصلاتٍ يَعملُ سائقونا");
  assert.deepStrictEqual(names(r("own_only", "k")), ["fleet", null]);
  assert.deepStrictEqual(Object.keys(r("partner_only", "k").providers).sort(), ["fleet", "mowasalat", "simulator"]);
});

t("(أ٣) سائقُ النقلِ لا يَدخلُ السعةَ، والعاملةُ لا تَقبلُ رحلة", () => {
  const d = {role: "driver"};
  assert.strictEqual(drivers.isActiveTransportDriver(d, {role: "driver"}), true);
  assert.strictEqual(drivers.isAssignableDriver(d, {role: "driver"}), false);
  assert.strictEqual(drivers.isActiveTransportDriver({}, {role: "worker"}), false);
  assert.strictEqual(drivers.isActiveTransportDriver(d, null), false);
  assert.strictEqual(drivers.isActiveTransportDriver({is_active: false}, {role: "driver"}), false);
});

t("(ب١) العرضُ يَصلُ السائقين النشطين وحدَهم، بلا بياناتِ عميلةٍ ولا عاملةٍ ولا مبلغ", async () => {
  const e = await offered();
  assert.strictEqual(e.leg().provider, "fleet");
  assert.strictEqual(e.leg().state, "requested");
  assert.strictEqual(e.ride().status, "offered");
  assert.strictEqual(e.ride().zone_name, "صبيا");
  assert.deepStrictEqual(e.pushes.map((p) => p[0]).sort(), ["d1", "d2"]);
  const blob = JSON.stringify([e.ride(), e.pushes]);
  for (const secret of ["نورة", "0555", "فاطمة", "230", "17.2"]) {
    assert.ok(!blob.includes(secret), `العرضُ يَكشفُ ${secret}`);
  }
});

t("(ب٢) لا سائقَ نشطاً ⇒ الشريكُ فوراً بجيلٍ جديد؛ وبلا شريكٍ ⇒ فشلٌ وتنبيه", async () => {
  const p = partner();
  const e = env({"orders/o1": ORDER}, {partner: p});
  await transport.requestLeg(e.db, "o1", "outbound", false, e.deps());
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]]);
  assert.strictEqual(e.leg().provider, "mowasalat");
  assert.strictEqual(e.pushes.length, 0);
  const e2 = env({"orders/o1": ORDER});
  const r = await transport.requestLeg(e2.db, "o1", "outbound", false, e2.deps());
  assert.strictEqual(r.outcome, "failed");
  assert.strictEqual(e2.pushes[0][0], "ADMIN_BROADCAST");
});

t("(ج١) سائقان يَقبلان: الأوّلُ يَفوزُ، والثاني يُقالُ له، وبياناتُ العميلةِ تُنسَخُ الآن", async () => {
  const e = await offered();
  assert.deepStrictEqual(await e.act("d1", "accept"), {ok: true, status: "accepted"});
  assert.deepStrictEqual(await e.act("d2", "accept"), {ok: false, reason: "taken"});
  assert.strictEqual(e.ride().driver_uid, "d1");
  assert.strictEqual(e.ride().client_phone, "0555");
  assert.strictEqual(e.ride().dropoff.lat, 17.2);
  assert.strictEqual(e.ride().pickup.label, "المقر");
  assert.strictEqual(e.leg().state, "accepted");
  assert.strictEqual(e.leg().driver.name, "سالم");
  assert.ok(!JSON.stringify(e.ride()).includes("فاطمة"));
});

t("(ج٢) موقوفٌ وعاملةٌ وغريبٌ ⇒ رفضٌ بلا كتابة", async () => {
  const e = await offered();
  for (const u of ["d3", "ghost", "w1", "client"]) {
    assert.deepStrictEqual(await e.act(u, "accept"), {ok: false, reason: "not_driver"}, u);
  }
  assert.strictEqual(e.ride().status, "offered");
  assert.strictEqual((await fleet.updateRide(e.db, {uid: "d1", rideId: "nope", action: "accept"}, e.deps())).reason, "not_found");
});

t("(د١) الذهابُ كاملاً: قبولٌ ⇒ انطلاقٌ ⇒ موقعٌ حيٌّ ⇒ وصول، والطلبُ يَتحرّكُ معه", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  assert.strictEqual((await e.act("d1", "location", {location: {lat: 17.1, lng: 42.6}})).reason, "wrong_state",
      "لا موقعَ قبلَ الانطلاق");
  assert.strictEqual((await e.act("d2", "driving")).reason, "not_yours");
  assert.strictEqual((await e.act("d1", "completed")).reason, "wrong_state");
  assert.ok((await e.act("d1", "driving")).ok);
  assert.strictEqual(e.order().status, "on_the_way");
  const later = new Date(NOW.getTime() + 5 * MIN);
  assert.ok((await e.act("d1", "location", {location: {lat: 17.15, lng: 42.65}}, later)).ok);
  assert.strictEqual(e.order().driver_location.latitude, 17.15);
  assert.strictEqual(e.order().last_location_update, later, "شاشةُ العميلةِ تَقرأُ وقتَ التحديث");
  assert.strictEqual((await e.act("d2", "location", {location: {lat: 1, lng: 1}})).reason, "not_yours");
  assert.strictEqual((await e.act("d1", "location", {location: {lat: 95, lng: 1}})).reason, "bad_location");
  assert.ok((await e.act("d1", "completed")).ok);
  assert.strictEqual(e.order().status, "in_progress");
  assert.strictEqual(e.ride().status, "completed");
  assert.strictEqual((await e.act("d1", "location", {location: {lat: 1, lng: 1}})).ok, false, "لا موقعَ بعدَ الوصول");
});

t("(د٢) لا انطلاقَ قبلَ الموعدِ بأكثرَ من ثلاثِ ساعات", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  const early = new Date(NOW.getTime() - 5 * 60 * MIN);
  assert.strictEqual((await e.act("d1", "driving", {}, early)).reason, "too_early");
  assert.strictEqual(e.order().status, "scheduled");
});

t("(د٣) العودةُ: انطلاقٌ ⇒ وصولٌ لبابِ العميلة ⇒ إنهاء، ولا موقعَ للعميلة", async () => {
  const e = env({"orders/o1": {...ORDER, status: "completed"}, ...DRIVERS});
  await transport.requestLeg(e.db, "o1", "return", false, e.deps());
  const act = (a, x) => fleet.updateRide(e.db, {uid: "d1", rideId: "o1_return_1", action: a, ...x}, e.deps());
  for (const a of ["accept", "driving"]) assert.ok((await act(a)).ok, a);
  assert.strictEqual((await act("location", {location: {lat: 1, lng: 1}})).reason, "wrong_state");
  assert.strictEqual((await act("completed")).reason, "wrong_state");
  for (const a of ["arrived", "completed"]) assert.ok((await act(a)).ok, a);
  assert.strictEqual(e.order().driver_location, undefined);
  assert.strictEqual(e.order().transport.return.state, "completed");
  assert.strictEqual(e.order().status, "completed");
});

t("(د٤) الاعتذارُ يُعيدُ العرضَ بجيلٍ جديدٍ ويُبلّغُ الإدارة؛ ولا اعتذارَ بعدَ الانطلاق", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  e.pushes.length = 0;
  assert.ok((await e.act("d1", "release")).ok);
  assert.strictEqual(e.ride().status, "cancelled");
  assert.strictEqual(e.db.store.get("transport_rides/o1_outbound_2").status, "offered");
  assert.strictEqual(e.leg().gen, 2);
  assert.ok(e.pushes.some((p) => p[0] === "ADMIN_BROADCAST"));
  assert.ok(!e.pushes.some((p) => p[3] === "ride_cancelled"), "المعتذرُ لا يُبلَّغُ بإلغاءِ رحلتِه");
  const e2 = await offered();
  await e2.act("d1", "accept");
  await e2.act("d1", "driving");
  assert.strictEqual((await e2.act("d1", "release")).reason, "wrong_state");
});

t("(د٥) إلغاءُ الطلبِ يُلغي الرحلةَ عندَ **مزوّدِها** ويُبلّغُ سائقَها، ولو صارت السياسةُ للشريكِ وحدَه", async () => {
  const p = partner();
  const e = await offered({partner: p});
  await e.act("d1", "accept");
  const before = structuredCloneish(e.order());
  e.order().status = "cancelled";
  const d = e.deps();
  await transport.handleOrderChange(e.db, {orderId: "o1", before, after: e.order()},
      {...d, provider: p, fallback: null});
  assert.strictEqual(e.ride().status, "cancelled");
  assert.deepStrictEqual(p.calls, [], "رحلةُ سائقِنا لا تُلغى عندَ مواصلات");
  assert.ok(e.pushes.some((x) => x[0] === "d1" && x[3] === "ride_cancelled"));
  assert.strictEqual((await e.act("d1", "driving")).reason, "gone");
});

t("(هـ١) قبلَ المهلةِ لا شيء، وبعدَها تُحوَّلُ إلى الشريكِ ويُغلَقُ العرض", async () => {
  const p = partner();
  const e = await offered({partner: p});
  const at = (m) => e.deps(new Date(NOW.getTime() + m * MIN));
  assert.strictEqual((await fleet.sweepRides(e.db, at(9))).handedOver, 0);
  assert.strictEqual((await fleet.sweepRides(e.db, at(10))).handedOver, 1);
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]]);
  assert.strictEqual(e.leg().provider, "mowasalat");
  assert.strictEqual(e.ride().status, "cancelled");
  assert.deepStrictEqual(await e.act("d1", "accept"), {ok: false, reason: "gone"});
  assert.strictEqual((await fleet.sweepRides(e.db, at(15))).handedOver, 0);
});

t("(هـ٢) رحلةٌ قُبِلت لا تُحوَّل، ولو سبقَ القبولُ معاملةَ التحويلِ بلحظة", async () => {
  const p = partner();
  const e = await offered({partner: p});
  await e.act("d1", "accept");
  // عرضٌ بائتٌ تَراه المكنسةُ وقد قُبِلت الساق.
  e.ride().status = "offered";
  const r = await transport.requestLeg(e.db, "o1", "outbound", true, {...e.deps(), provider: p},
      (cur) => cur.state === "requested");
  assert.strictEqual(r.outcome, "noop");
  assert.deepStrictEqual(p.calls, []);
});

t("(هـ٣) بلا شريكٍ: تنبيهٌ واحدٌ والعرضُ باقٍ؛ وبعدَ فواتِ الموعدِ بستِّ ساعاتٍ فشلٌ صريح", async () => {
  const e = await offered();
  const at = (m) => e.deps(new Date(NOW.getTime() + m * MIN));
  e.pushes.length = 0;
  assert.strictEqual((await fleet.sweepRides(e.db, at(11))).alerted, 1);
  assert.strictEqual((await fleet.sweepRides(e.db, at(16))).alerted, 0);
  assert.strictEqual(e.pushes.length, 1);
  assert.strictEqual(e.ride().status, "offered");
  assert.strictEqual((await fleet.sweepRides(e.db, at(9 * 60))).closed, 1);
  assert.strictEqual(e.leg().state, "failed");
  assert.strictEqual(e.ride().status, "cancelled");
});

t("(هـ٤) سائقٌ أُوقِفَ بعدَ القبول ⇒ تُعادُ رحلتُه؛ وسائقٌ لم يَنطلق في وقتِه ⇒ تنبيهٌ واحد", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  e.db.store.get("drivers/d1").is_active = false;
  assert.strictEqual((await fleet.sweepRides(e.db, e.deps())).reoffered, 1);
  assert.strictEqual(e.leg().gen, 2);
  assert.strictEqual(e.db.store.get("transport_rides/o1_outbound_2").status, "offered");

  const e2 = await offered();
  await e2.act("d1", "accept");
  const late = e2.deps(new Date(NOW.getTime() + (75 + 16) * MIN));
  assert.strictEqual((await fleet.sweepRides(e2.db, late)).alerted, 1);
  assert.strictEqual((await fleet.sweepRides(e2.db, late)).alerted, 0);
});

t("(هـ٥) عرضٌ لا يَنتظرُه طلبُه (حُذِفَ أو تَغيّرَ جيلُه) ⇒ يُغلَق", async () => {
  const e = await offered();
  e.leg().gen = 5;
  assert.strictEqual((await fleet.sweepRides(e.db, e.deps())).closed, 1);
  assert.strictEqual(e.ride().status, "cancelled");
});

t("(و١) سائقٌ قَبِلَ قبلَ أن تُثبَّتَ نتيجةُ الإنشاء ⇒ لا رجوعَ إلى requested", async () => {
  const e = env({"orders/o1": ORDER, ...DRIVERS});
  const d = e.deps();
  const real = d.provider.api.createRide;
  d.provider.api.createRide = async (c, r) => {
    const res = await real(c, r);
    assert.ok((await e.act("d1", "accept")).ok);
    return res;
  };
  await transport.requestLeg(e.db, "o1", "outbound", false, d);
  assert.strictEqual(e.leg().state, "accepted");
  assert.strictEqual(e.leg().driver.name, "سالم");
  assert.strictEqual(e.leg().provider_ride_id, "o1_outbound_1");
});

t("(و٢) أُلغيَ الطلبُ ونحن ننتظرُ الشريكَ ⇒ الرحلةُ التي أُنشئت تُلغى عندَه", async () => {
  const p = partner();
  const e = env({"orders/o1": ORDER});
  const d = {...e.deps(), provider: p, providers: {mowasalat: p}};
  const real = p.api.createRide;
  p.api.createRide = async (c, r) => {
    await transport.cancelLegs(e.db, "o1", ["outbound"], d);
    return real(c, r);
  };
  const r = await transport.requestLeg(e.db, "o1", "outbound", false, d);
  assert.strictEqual(r.outcome, "superseded");
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:1"], ["cancel", "m1"]]);
  assert.strictEqual(e.leg().state, "cancelled");
});

t("(و٣) حدثٌ موقَّعٌ من مواصلات لا يَمَسُّ رحلةَ سائقِنا", async () => {
  const e = await offered();
  const r = await transport.applyRideEvent(e.db, {reference: "o1:outbound:1", rideId: "o1_outbound_1",
    status: "driving"}, {...e.deps(), providerName: "mowasalat"});
  assert.deepStrictEqual(r, {applied: false, reason: "provider_mismatch"});
});

t("(ز) المصدر: المكنسةُ والنداءُ موصولان، والمجموعةُ لا يَكتبُها عميل", () => {
  const idx = fs.readFileSync(path.join(__dirname, "../index.js"), "utf8");
  assert.ok(idx.includes("fleet.sweepRides(db"));
  assert.ok(idx.includes("fleet.updateRide(db"));
  assert.ok(idx.includes("uid: request.auth.uid, rideId"), "هويّةُ السائقِ من الجلسةِ لا من الطلب");
  const rules = fs.readFileSync(path.join(__dirname, "../../firestore.rules"), "utf8");
  const block = rules.slice(rules.indexOf("match /transport_rides/"));
  assert.ok(block.length < rules.length && /allow write: if false;/.test(block.slice(0, 1200)));
});

(async () => {
  for (const [name, fn] of tests) {
    try {
      await fn();
      console.log("  ok -", name);
      passed++;
    } catch (e) {
      console.error("  NOT OK -", name, "\n   ", e.stack);
      process.exitCode = 1;
    }
  }
  console.log(`\nfleet tests: ${passed} passed`);
})();
