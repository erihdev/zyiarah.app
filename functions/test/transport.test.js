"use strict";

// نقلُ العاملاتِ عبر مواصلات — تشغيل: node test/transport.test.js (ضمن npm test).
//
// ═══ ما يحرسه ═══
//
// (أ) القرارُ الصِّرف `decide`: متى تُطلَبُ رحلةُ ذهابٍ، ومتى عودةٍ، ومتى
//     تُلغى — جدولٌ على التغيُّرِ قبلَ/بعدَ، بلا Firestore.
// (ب) الحجزُ الذرّيُّ `claimLeg`: مُشغّلٌ يُعادُ إطلاقُه على كتابتِنا نفسِها
//     لا يَطلبُ الرحلةَ مرّتَين، و`replace` يَزيدُ الجيلَ ويُلغي السابقة.
// (ج) الفشلُ يُكتَبُ **ويُنبَّهُ عنه** — لا دفنَ صامتاً (قاعدةُ المستودع).
// (د) الويب هوك: حدثُ جيلٍ قديمٍ يُهمَل، وحدثٌ أدنى رتبةً لا يَرجِعُ بالحالة،
//     ورحلةٌ بمعرّفٍ آخرَ تُهمَل.
// (هـ) المكنسةُ: رحلةٌ لم تُقبَل والموعدُ قريبٌ ⇒ تنبيهٌ واحدٌ لا أكثر.
// (و) المصدر: الوحدةُ تَستقبلُ `db` ولا تَستوردُه؛ المدّةُ من `slots.js`؛
//     ولا عنوانَ لمواصلات ولا ترويسةَ مصادقةٍ خارجَ `mowasalat_api.js`.
// (ز) `mowasalat_api`: التوقيعُ يَفشلُ مُغلَقاً، والتحليلُ متسامح، ولا رميَ
//     على حالةِ HTTP، و404 عندَ الإلغاءِ يُقرَأُ «أُلغيت».
// (ط) التحويلُ بالإبقاء (`keepPrevious`): البديلةُ تُطلَبُ أوّلاً، والسابقةُ
//     تنتهي **مَردودةً أو ملغاةً** — لا كلاهما ولا لا شيء — والجيلُ لا يُعاد.
// (ي) ما حولَه: عنوانٌ ليس https كغيابِه، وطلبٌ حُذِفَ تُلغى رحلتُه، ونصُّ
//     «تعذّر الإلغاء» من مزوّدِ الرحلة، و`legNeeded` جدولاً.
//
// العقدُ مع مواصلات **افتراضيٌّ** حتى تَصِلَ وثائقُهم؛ ما يُثبَّتُ هنا هو
// سلوكُنا نحن حيالَ أيِّ ردّ، لا شكلُ ردِّهم.

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const transport = require("../transport");
const mowasalat = require("../mowasalat_api");

const ROOT = path.join(__dirname, "..");

let passed = 0;
const asyncTests = [];
/**
 * @param {string} name اسم الفحص
 * @param {Function} fn جسم الفحص
 */
function t(name, fn) {
  try {
    const r = fn();
    if (r && typeof r.then === "function") throw new Error("استعمل tAsync");
    console.log("  ok -", name);
    passed++;
  } catch (e) {
    console.error("  NOT OK -", name, "\n   ", e.message);
    process.exitCode = 1;
  }
}
/**
 * @param {string} name اسم الفحص
 * @param {Function} fn جسم الفحص (async)
 */
function tAsync(name, fn) {
  asyncTests.push([name, fn]);
}

// ══════════════ Firestore مزيّف (على نسق refund_engine.test.js) ══════════════
/**
 * @param {object} seed مستندات أوّلية {"orders/o1": {...}}
 * @return {object}
 */
function fakeDb(seed) {
  const store = new Map();
  // نسخٌ عميقٌ يُبقي كائناتِ الطوابعِ (ذاتَ toMillis) كما هي — JSON يُسقطُ الدوالّ.
  const clone = (v) => {
    if (!v || typeof v !== "object") return v;
    if (typeof v.toMillis === "function") return v;
    if (Array.isArray(v)) return v.map(clone);
    const o = {};
    for (const [k, x] of Object.entries(v)) if (x !== undefined) o[k] = clone(x);
    return o;
  };
  for (const [k, v] of Object.entries(seed || {})) store.set(k, clone(v));
  const writes = [];
  const setDotted = (obj, key, val) => {
    const ks = key.split(".");
    let cur = obj;
    for (let i = 0; i < ks.length - 1; i++) {
      if (!cur[ks[i]] || typeof cur[ks[i]] !== "object") cur[ks[i]] = {};
      cur = cur[ks[i]];
    }
    cur[ks[ks.length - 1]] = val;
  };
  const apply = (p, obj) => {
    if (!store.has(p)) store.set(p, {});
    const d = store.get(p);
    for (const [k, v] of Object.entries(obj)) setDotted(d, k, v);
  };
  const snapOf = (p) => {
    const d = store.get(p);
    return {exists: d !== undefined, id: p.split("/").pop(), data: () => d};
  };
  const mkRef = (p) => ({
    path: p, id: p.split("/").pop(),
    get: async () => snapOf(p),
    update: async (obj) => {
      writes.push({path: p, obj});
      apply(p, obj);
    },
  });
  const col = (c) => ({
    doc: (id) => mkRef(`${c}/${id}`),
    where: () => col(c),
    limit: () => col(c),
    get: async () => ({docs: [...store.keys()].filter((k) => k.startsWith(c + "/"))
        .map((k) => ({id: k.split("/").pop(), data: () => store.get(k)}))}),
  });
  return {
    _store: store, _writes: writes,
    collection: col,
    runTransaction: async (fn) => fn({
      get: async (ref) => snapOf(ref.path),
      update: (ref, obj) => {
        writes.push({path: ref.path, obj});
        apply(ref.path, obj);
      },
    }),
  };
}

/** @return {Function} طابورٌ مزيّفٌ يُسجّل */
function fakePush() {
  const calls = [];
  const fn = async (...a) => {
    calls.push(a);
  };
  fn.calls = calls;
  return fn;
}

/**
 * @param {object} cfg {create, cancel}
 * @return {object} مزوّدٌ مزيّف
 */
function fakeProvider(cfg) {
  const calls = [];
  return {
    name: "fake", cfg: {}, calls,
    api: {
      createRide: async (_c, req) => {
        calls.push(["create", req.reference]);
        if (cfg && cfg.createThrows) throw new Error("ECONNRESET");
        return (cfg && cfg.create) ||
          {ok: true, httpStatus: 201, rideId: "r_1", status: "requested", result: {}};
      },
      cancelRide: async (_c, id) => {
        calls.push(["cancel", id]);
        return (cfg && cfg.cancel) || {ok: true, httpStatus: 200, status: "cancelled", result: {}};
      },
      getRide: async () => ({ok: true, httpStatus: 200, status: null, result: {}}),
    },
  };
}

const NOW = new Date("2026-11-01T06:00:00Z"); // 09:00 الرياض
const ts = (ms) => ({toMillis: () => ms, toDate: () => new Date(ms)});
const TOMORROW = NOW.getTime() + 24 * 3600e3;
const CFG = {enabled: true, provider: "mowasalat", leadMinutes: 45, baseUrl: "https://x",
  hq: {lat: 17.15, lng: 42.62, label: "مقر زيارة"}};
const BASE = {
  code: "A-1", status: "scheduled", is_paid: true, client_id: "c1", client_name: "نورة",
  driver_id: "w1", driver_name: "فاطمة", driver_phone: "0501112222",
  location: {latitude: 17.2, longitude: 42.7}, service_date: ts(TOMORROW), hours_contracted: 4,
};
const deps = (p, q) => ({cfg: CFG, provider: p, queuePush: q, now: NOW});

// ═════════════════════════ (أ) القرار الصِّرف ═════════════════════════

t("(أ١) إسنادُ عاملةٍ لطلبٍ مدفوعٍ ذي موعدٍ ⇒ طلبُ ذهاب", () => {
  const before = {...BASE, driver_id: null, status: "pending"};
  assert.deepStrictEqual(transport.decide(before, BASE, NOW.getTime()),
      [{type: "request", leg: "outbound", replace: false}]);
});

t("(أ٢) غيرُ مدفوعٍ أو بلا موعدٍ أو موعدٌ مضى ⇒ لا شيء", () => {
  assert.deepStrictEqual(transport.decide({}, {...BASE, is_paid: false}, NOW.getTime()), []);
  assert.deepStrictEqual(transport.decide({}, {...BASE, service_date: null}, NOW.getTime()), []);
  assert.deepStrictEqual(transport.decide({}, {...BASE, service_date: ts(NOW.getTime() - 1)},
      NOW.getTime()), []);
});

t("(أ٣) كتابتُنا نحن (ذهابٌ حيٌّ موجود) لا تُعيدُ الطلب — لا رحلةَ مرّتَين", () => {
  const withOut = {...BASE, transport: {outbound: {state: "requested", gen: 1}}};
  assert.deepStrictEqual(transport.decide(withOut, withOut, NOW.getTime()), []);
});

t("(أ٤) تغيُّرُ الموعدِ أو العاملةِ على ذهابٍ حيٍّ ⇒ استبدال", () => {
  const withOut = {...BASE, transport: {outbound: {state: "accepted", gen: 1}}};
  assert.deepStrictEqual(transport.decide(withOut, {...withOut, service_date: ts(TOMORROW + 3600e3)},
      NOW.getTime()), [{type: "request", leg: "outbound", replace: true}]);
  assert.deepStrictEqual(transport.decide(withOut, {...withOut, driver_id: "w2"}, NOW.getTime()),
      [{type: "request", leg: "outbound", replace: true}]);
});

t("(أ٥) ذهابٌ فشل ثمّ تَغيّرَ الموعدُ ⇒ جيلٌ جديد؛ وبلا تغيُّرٍ ⇒ لا تكرارَ للفشل", () => {
  const failed = {...BASE, transport: {outbound: {state: "failed", gen: 1}}};
  assert.deepStrictEqual(transport.decide(failed, failed, NOW.getTime()), []);
  assert.deepStrictEqual(transport.decide(failed, {...failed, service_date: ts(TOMORROW + 1)},
      NOW.getTime()), [{type: "request", leg: "outbound", replace: false}]);
});

t("(أ٦) بعدَ التحرّك (on_the_way/in_progress) لا ذهابَ جديداً", () => {
  for (const st of ["on_the_way", "in_progress"]) {
    assert.deepStrictEqual(transport.decide(BASE, {...BASE, status: st}, NOW.getTime()), []);
  }
});

t("(أ٧) إنجازٌ ⇒ عودةٌ واحدة، ولا ثانيةَ إن وُجدت", () => {
  const done = {...BASE, status: "completed"};
  assert.deepStrictEqual(transport.decide({...BASE, status: "in_progress"}, done, NOW.getTime()),
      [{type: "request", leg: "return", replace: false}]);
  const withRet = {...done, transport: {return: {state: "requested", gen: 1}}};
  assert.deepStrictEqual(transport.decide({...BASE, status: "in_progress"}, withRet, NOW.getTime()), []);
  // إنجازٌ بلا عاملةٍ (خدمةٌ إداريّة) ⇒ لا عودة.
  assert.deepStrictEqual(transport.decide({...BASE, status: "in_progress", driver_id: null},
      {...done, driver_id: null}, NOW.getTime()), []);
});

t("(أ٨) إلغاءُ الطلبِ أو فكُّ الإسنادِ أو حذفُه ⇒ إلغاءُ الحيِّ فقط", () => {
  const live = {...BASE, transport: {outbound: {state: "accepted", gen: 2},
    return: {state: "cancelled", gen: 1}}};
  assert.deepStrictEqual(transport.decide(live, {...live, status: "cancelled"}, NOW.getTime()),
      [{type: "cancel", legs: ["outbound"]}]);
  assert.deepStrictEqual(transport.decide(live, {...live, driver_id: null, status: "pending"},
      NOW.getTime()), [{type: "cancel", legs: ["outbound"]}]);
  assert.deepStrictEqual(transport.decide(live, null, NOW.getTime()),
      [{type: "cancel", legs: ["outbound"]}]);
  // ولا شيءَ حيٌّ ⇒ لا نداءَ أصلاً.
  assert.deepStrictEqual(transport.decide(BASE, {...BASE, status: "cancelled"}, NOW.getTime()), []);
});

t("(أ٩) الإعداداتُ: غيابُ المستندِ أو enabled≠true ⇒ معطَّل، ومواصلات بلا مفتاحٍ ⇒ null لا محاكٍ", () => {
  assert.strictEqual(transport.normalizeConfig(null).enabled, false);
  assert.strictEqual(transport.normalizeConfig({enabled: "yes"}).enabled, false);
  const c = transport.normalizeConfig({enabled: true, hq_location: {latitude: 1, longitude: 2},
    lead_minutes: "30", api_base_url: "https://api.x"});
  assert.deepStrictEqual(c.hq, {lat: 1, lng: 2, label: "مقر المؤسسة"});
  assert.strictEqual(c.leadMinutes, 30);
  assert.strictEqual(transport.normalizeConfig({lead_minutes: -5}).leadMinutes,
      transport.DEFAULT_LEAD_MINUTES);
  assert.strictEqual(transport.selectProvider(c, {}), null);
  assert.strictEqual(transport.selectProvider(c, {apiKey: "k"}).name, "mowasalat");
  assert.strictEqual(transport.selectProvider({...c, provider: "simulator"}, {}).name, "simulator");
});

t("(أ١٠) طلبُ الرحلة: الذهابُ من المقرِّ قبلَ الموعدِ بمهلةٍ، والعودةُ من العميلةِ الآن، والراكبُ عددٌ لا اسم", () => {
  const out = transport.buildRideRequest(BASE, CFG, "outbound", 3, "o1", NOW.getTime());
  assert.strictEqual(out.reference, "o1:outbound:3");
  assert.deepStrictEqual(out.pickup, CFG.hq);
  assert.strictEqual(out.dropoff.lat, 17.2);
  assert.strictEqual(out.pickupMs, TOMORROW - 45 * 60e3);
  // قرارُ المالك: لا اسمَ ولا جوّالَ للعاملة يَخرجُ — العددُ وحدَه.
  assert.strictEqual(out.passengerCount, 1);
  assert.ok(!("passenger" in out), "لا حقلَ راكبةٍ بالاسم");
  const blob = JSON.stringify(out);
  assert.ok(!blob.includes("فاطمة") && !blob.includes("0501112222"),
      "اسمُ العاملةِ وجوّالُها لا يَظهرانِ في أيِّ حقل");
  const two = transport.buildRideRequest({...BASE, service_meta: {crewCount: 2}},
      CFG, "outbound", 1, "o1", NOW.getTime());
  assert.strictEqual(two.passengerCount, 2);
  assert.ok(two.notes.includes("2 عاملات"));
  const ret = transport.buildRideRequest(BASE, CFG, "return", 1, "o1", NOW.getTime());
  assert.strictEqual(ret.pickup.lat, 17.2);
  assert.deepStrictEqual(ret.dropoff, CFG.hq);
  assert.strictEqual(ret.pickupMs, NOW.getTime());
  assert.strictEqual(transport.buildRideRequest(BASE, {...CFG, hq: null}, "outbound", 1, "o1", 0), null);
  assert.strictEqual(transport.buildRideRequest({...BASE, location: null}, CFG, "outbound", 1, "o1", 0), null);
});

t("(أ١١) عددُ العاملات: crewCount للباقات، workers للمناسبات، worker_count بالساعة، وكلُّ فاسدٍ ⇒ ١", () => {
  assert.strictEqual(transport.workerCount({service_meta: {crewCount: 3}}), 3);
  assert.strictEqual(transport.workerCount({service_meta: {crewCount: "2"}}), 2);
  assert.strictEqual(transport.workerCount({service_meta: {workers: 5}}), 5);
  assert.strictEqual(transport.workerCount({worker_count: 2}), 2, "الحجزُ بالساعة");
  assert.strictEqual(transport.workerCount({service_meta: {crewCount: 3}, worker_count: 1}), 3,
      "اختيارُ الكوادرِ يَتقدّمُ على الحقلِ العامّ");
  assert.strictEqual(transport.workerCount({service_meta: {crewCount: 0}, worker_count: 2}), 2,
      "الفاسدُ يُتخطّى إلى التالي لا إلى ١ مباشرة");
  for (const bad of [0, -1, 2.5, "x", null, 999]) {
    assert.strictEqual(transport.workerCount({service_meta: {crewCount: bad}}), 1, String(bad));
  }
  assert.strictEqual(transport.workerCount({}), 1);
  assert.strictEqual(transport.workerCount(null), 1);
});

// ═════════════════════ (ب)(ج) المسارُ الكاملُ على db مزيّف ═════════════════════

tAsync("(ب١) الإسنادُ يَطلبُ الذهابَ مرّةً واحدةً ولو أُعيدَ إطلاقُ المُشغّل", async () => {
  const db = fakeDb({"orders/o1": BASE});
  const p = fakeProvider();
  const q = fakePush();
  const before = {...BASE, driver_id: null, status: "pending"};
  const r1 = await transport.handleOrderChange(db, {orderId: "o1", before, after: BASE}, deps(p, q));
  assert.strictEqual(r1[0].outcome, "requested");
  const leg = db._store.get("orders/o1").transport.outbound;
  assert.strictEqual(leg.state, "requested");
  assert.strictEqual(leg.gen, 1);
  assert.strictEqual(leg.provider_ride_id, "r_1");
  assert.strictEqual(leg.reference, "o1:outbound:1");
  // إعادةُ الإطلاقِ على الوثيقةِ بعدَ كتابتِنا — بنفسِ قبلَ/بعدَ الإسناد كما قد يَصِلُ متأخّراً.
  const after2 = db._store.get("orders/o1");
  const r2 = await transport.handleOrderChange(db, {orderId: "o1", before, after: after2}, deps(p, q));
  assert.deepStrictEqual(r2, []);
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:1"]], "طُلبت الرحلةُ مرّتَين");
});

tAsync("(ب٢) حجزٌ متسابقٌ: claimLeg الثانيةُ على ساقٍ حيّةٍ تُعيدُ null", async () => {
  const db = fakeDb({"orders/o1": {...BASE, transport: {outbound: {state: "requesting", gen: 1}}}});
  assert.strictEqual(await transport.claimLeg(db, "o1", "outbound", false, "fake", NOW), null);
  const c = await transport.claimLeg(db, "o1", "outbound", true, "fake", NOW);
  assert.strictEqual(c.gen, 2);
});

tAsync("(ب٣) تغيُّرُ الموعدِ على ذهابٍ مقبولٍ ⇒ إلغاءُ القديمةِ عندَ المزوّدِ ثمّ جيلٌ ٢", async () => {
  const seeded = {...BASE, transport: {outbound: {state: "accepted", gen: 1, provider_ride_id: "r_old"}}};
  const db = fakeDb({"orders/o1": seeded});
  const p = fakeProvider({create: {ok: true, httpStatus: 201, rideId: "r_new", status: "requested", result: {}}});
  const q = fakePush();
  const after = {...seeded, service_date: ts(TOMORROW + 7200e3)};
  db._store.get("orders/o1").service_date = after.service_date;
  await transport.handleOrderChange(db, {orderId: "o1", before: seeded, after}, deps(p, q));
  assert.deepStrictEqual(p.calls, [["cancel", "r_old"], ["create", "o1:outbound:2"]]);
  const leg = db._store.get("orders/o1").transport.outbound;
  assert.strictEqual(leg.gen, 2);
  assert.strictEqual(leg.provider_ride_id, "r_new");
});

tAsync("(ج١) رفضُ المزوّدِ ⇒ failed مكتوبةٌ **وتنبيهٌ إداريٌّ** — لا دفنَ صامتاً", async () => {
  const db = fakeDb({"orders/o1": BASE});
  const p = fakeProvider({create: {ok: false, httpStatus: 422, rideId: null, status: null,
    result: {message: "no coverage"}}});
  const q = fakePush();
  const r = await transport.handleOrderChange(db, {orderId: "o1",
    before: {...BASE, driver_id: null, status: "pending"}, after: BASE}, deps(p, q));
  assert.strictEqual(r[0].outcome, "failed");
  const leg = db._store.get("orders/o1").transport.outbound;
  assert.strictEqual(leg.state, "failed");
  assert.ok(leg.error.includes("422"));
  assert.strictEqual(q.calls.length, 1);
  assert.strictEqual(q.calls[0][0], "ADMIN_BROADCAST");
  assert.deepStrictEqual(q.calls[0][5], transport.ADMIN_ROLES);
  assert.ok(q.calls[0][2].includes("A-1"), "التنبيهُ لا يُسمّي الطلب");
});

tAsync("(ج٢) خطأُ شبكةٍ عندَ الإنشاء ⇒ failed لا استثناءً خارجاً من المُشغّل", async () => {
  const db = fakeDb({"orders/o1": BASE});
  const p = fakeProvider({createThrows: true});
  const q = fakePush();
  const r = await transport.handleOrderChange(db, {orderId: "o1",
    before: {...BASE, driver_id: null, status: "pending"}, after: BASE}, deps(p, q));
  assert.strictEqual(r[0].outcome, "failed");
  assert.ok(db._store.get("orders/o1").transport.outbound.error.includes("ECONNRESET"));
  assert.strictEqual(q.calls.length, 1);
});

tAsync("(ج٣) بلا مقرٍّ في الإعدادات ⇒ failed بسببٍ مقروءٍ وتنبيه، ولا نداءَ للمزوّد", async () => {
  const db = fakeDb({"orders/o1": BASE});
  const p = fakeProvider();
  const q = fakePush();
  await transport.handleOrderChange(db, {orderId: "o1",
    before: {...BASE, driver_id: null, status: "pending"}, after: BASE},
  {...deps(p, q), cfg: {...CFG, hq: null}});
  assert.strictEqual(db._store.get("orders/o1").transport.outbound.state, "failed");
  assert.ok(db._store.get("orders/o1").transport.outbound.error.includes("مقر"));
  assert.deepStrictEqual(p.calls, []);
  assert.strictEqual(q.calls.length, 1);
});

tAsync("(ج٤) معطَّلٌ أو بلا مزوّدٍ ⇒ لا كتابةَ على الطلبِ إطلاقاً", async () => {
  const db = fakeDb({"orders/o1": BASE});
  const q = fakePush();
  const r = await transport.handleOrderChange(db, {orderId: "o1",
    before: {...BASE, driver_id: null, status: "pending"}, after: BASE},
  {cfg: {...CFG, enabled: false}, provider: fakeProvider(), queuePush: q, now: NOW});
  assert.strictEqual(r[0].outcome, "disabled");
  assert.deepStrictEqual(db._writes, []);
  const r2 = await transport.handleOrderChange(db, {orderId: "o1",
    before: {...BASE, driver_id: null, status: "pending"}, after: BASE},
  {cfg: CFG, provider: null, queuePush: q, now: NOW});
  assert.strictEqual(r2[0].outcome, "disabled");
  assert.deepStrictEqual(db._writes, []);
});

tAsync("(ج٥) الإنجازُ يَطلبُ العودةَ من بيتِ العميلةِ إلى المقرِّ الآن", async () => {
  const done = {...BASE, status: "completed", transport: {outbound: {state: "completed", gen: 1}}};
  const db = fakeDb({"orders/o1": done});
  const p = fakeProvider();
  const q = fakePush();
  await transport.handleOrderChange(db, {orderId: "o1", before: {...BASE, status: "in_progress"},
    after: done}, deps(p, q));
  assert.deepStrictEqual(p.calls, [["create", "o1:return:1"]]);
  assert.strictEqual(db._store.get("orders/o1").transport.return.state, "requested");
});

tAsync("(ج٦) إلغاءُ الطلبِ يُلغي الرحلةَ الحيّةَ عندَ المزوّدِ ويَكتبُ cancelled؛ وفشلُ الإبلاغِ يُنبَّهُ عنه", async () => {
  const live = {...BASE, transport: {outbound: {state: "accepted", gen: 1, provider_ride_id: "r_1"}}};
  const db = fakeDb({"orders/o1": {...live, status: "cancelled"}});
  const p = fakeProvider();
  const q = fakePush();
  await transport.handleOrderChange(db, {orderId: "o1", before: live,
    after: {...live, status: "cancelled"}}, deps(p, q));
  assert.deepStrictEqual(p.calls, [["cancel", "r_1"]]);
  assert.strictEqual(db._store.get("orders/o1").transport.outbound.state, "cancelled");
  assert.strictEqual(q.calls.length, 0);

  const db2 = fakeDb({"orders/o2": {...live, status: "cancelled"}});
  const p2 = fakeProvider({cancel: {ok: false, httpStatus: 500, status: null, result: {}}});
  const q2 = fakePush();
  await transport.handleOrderChange(db2, {orderId: "o2", before: live,
    after: {...live, status: "cancelled"}}, deps(p2, q2));
  assert.strictEqual(db2._store.get("orders/o2").transport.outbound.state, "cancelled");
  assert.strictEqual(q2.calls.length, 1);
});

tAsync("(ج٧) المحاكي يَقبلُ فوراً بسائقٍ وهميٍّ ولا يَلمسُ شبكة", async () => {
  const db = fakeDb({"orders/o1": BASE});
  const q = fakePush();
  const prov = transport.selectProvider({...CFG, provider: "simulator"}, {});
  await transport.handleOrderChange(db, {orderId: "o1",
    before: {...BASE, driver_id: null, status: "pending"}, after: BASE},
  {cfg: CFG, provider: prov, queuePush: q, now: NOW});
  const leg = db._store.get("orders/o1").transport.outbound;
  assert.strictEqual(leg.state, "accepted");
  assert.ok(leg.provider_ride_id.startsWith("sim_"));
  assert.strictEqual(leg.driver.name, "سائق تجريبي");
});

// ═════════════════════════════ (د) الويب هوك ═════════════════════════════

const seededLive = () => ({...BASE, transport: {outbound: {state: "requested", gen: 2,
  provider_ride_id: "r_1", reference: "o1:outbound:2"}}});

tAsync("(د١) حدثُ قبولٍ يَكتبُ الحالةَ والسائقَ ويُبلِّغُ العاملة", async () => {
  const db = fakeDb({"orders/o1": seededLive()});
  const q = fakePush();
  const r = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "accepted", driver: {name: "سالم", phone: "0509", plate: "أ ب ج 123"}, etaMinutes: 12},
  {queuePush: q, now: NOW});
  assert.strictEqual(r.applied, true);
  const leg = db._store.get("orders/o1").transport.outbound;
  assert.strictEqual(leg.state, "accepted");
  assert.strictEqual(leg.driver.name, "سالم");
  assert.strictEqual(leg.eta_minutes, 12);
  assert.strictEqual(q.calls.length, 1);
  assert.strictEqual(q.calls[0][0], "w1", "البلاغُ لحسابِ العاملةِ نفسِها");
});

tAsync("(د٢) جيلٌ قديمٌ، ورحلةٌ بمعرّفٍ آخر، ومرجعٌ معطوبٌ ⇒ تُهمَلُ بلا كتابة", async () => {
  const db = fakeDb({"orders/o1": seededLive()});
  const q = fakePush();
  for (const ev of [
    {rideId: "r_1", reference: "o1:outbound:1", status: "accepted"},
    {rideId: "r_other", reference: "o1:outbound:2", status: "accepted"},
    {rideId: "r_1", reference: "o1:outbound", status: "accepted"},
    {rideId: "r_1", reference: "o1:sideways:2", status: "accepted"},
    {rideId: "r_1", reference: "o1:outbound:2", status: null},
    {rideId: "r_1", reference: "nope:outbound:2", status: "accepted"},
  ]) {
    const r = await transport.applyRideEvent(db, ev, {queuePush: q, now: NOW});
    assert.strictEqual(r.applied, false, JSON.stringify(ev));
  }
  assert.deepStrictEqual(db._writes, []);
  assert.strictEqual(db._store.get("orders/o1").transport.outbound.state, "requested");
});

tAsync("(د٣) حدثٌ أدنى رتبةً لا يَرجِعُ بالحالة، والنهائيُّ لا يُكتَبُ فوقَه", async () => {
  const s = seededLive();
  s.transport.outbound.state = "arrived";
  const db = fakeDb({"orders/o1": s});
  const q = fakePush();
  const r = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "accepted"}, {queuePush: q, now: NOW});
  assert.deepStrictEqual(r, {applied: false, reason: "regress"});
  const r2 = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "completed"}, {queuePush: q, now: NOW});
  assert.strictEqual(r2.applied, true);
  const r3 = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "cancelled"}, {queuePush: q, now: NOW});
  assert.deepStrictEqual(r3, {applied: false, reason: "already_final"});
});

tAsync("(د٤) إلغاءٌ من جهةِ المزوّدِ ⇒ تنبيهٌ إداريٌّ", async () => {
  const db = fakeDb({"orders/o1": seededLive()});
  const q = fakePush();
  await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "cancelled"}, {queuePush: q, now: NOW});
  assert.strictEqual(db._store.get("orders/o1").transport.outbound.state, "cancelled");
  assert.strictEqual(q.calls.length, 1);
  assert.strictEqual(q.calls[0][0], "ADMIN_BROADCAST");
});

// ═════════════════════════════ (هـ) المكنسة ═════════════════════════════

tAsync("(هـ١) ذهابٌ لم يُقبَل والموعدُ خلالَ ساعةٍ ⇒ تنبيهٌ واحدٌ؛ والبعيدُ والمقبولُ لا", async () => {
  const soon = NOW.getTime() + 40 * 60e3;
  const db = fakeDb({
    "orders/a": {...BASE, service_date: ts(soon),
      transport: {outbound: {state: "requested", gen: 1, pickup_at: ts(soon - 45 * 60e3)}}},
    "orders/b": {...BASE, service_date: ts(soon + 5 * 3600e3),
      transport: {outbound: {state: "requested", gen: 1, pickup_at: ts(soon + 4 * 3600e3)}}},
    "orders/c": {...BASE, service_date: ts(soon),
      transport: {outbound: {state: "accepted", gen: 1, pickup_at: ts(soon)}}},
  });
  const q = fakePush();
  const Timestamp = {fromDate: (d) => ts(d.getTime())};
  const n1 = await transport.sweepUnacceptedRides(db, {queuePush: q, now: NOW, Timestamp});
  assert.strictEqual(n1, 1);
  assert.strictEqual(q.calls[0][4].orderId, "a");
  const n2 = await transport.sweepUnacceptedRides(db, {queuePush: q, now: NOW, Timestamp});
  assert.strictEqual(n2, 0, "تنبيهٌ ثانٍ عن الرحلةِ نفسِها");
});

// ═════════════════════════════ (و) المصدر ═════════════════════════════

/**
 * @param {string} src
 * @return {string} بلا أسطرِ التعليق
 */
function codeOf(src) {
  return src.split("\n").filter((l) => !/^\s*(\/\/|\/?\*)/.test(l)).join("\n");
}

t("(و١) الوحدةُ تَستقبلُ db ولا تَستوردُه، ولا تَكتبُ المدّةَ بيدِها", () => {
  const raw = fs.readFileSync(path.join(ROOT, "transport.js"), "utf8");
  const src = codeOf(raw);
  for (const bad of ["getFirestore(", "getApp(", "initializeApp("]) {
    assert.ok(!src.includes(bad), `transport.js يستدعي ${bad})`);
  }
  assert.ok(src.includes("slots.orderHours("), "المدّةُ تُقرأُ من slots.js");
  assert.ok(!/hours_contracted\s*\|\|\s*4/.test(src), "مدّةٌ مكتوبةٌ بيد");
});

t("(و٢) لا عنوانَ لمواصلات ولا ترويسةَ مصادقةٍ خارجَ mowasalat_api.js", () => {
  const files = fs.readdirSync(ROOT).filter((f) => f.endsWith(".js") && f !== "mowasalat_api.js");
  for (const f of files) {
    const src = codeOf(fs.readFileSync(path.join(ROOT, f), "utf8"));
    assert.ok(!/\/v1\/rides/.test(src), `${f} يَكتبُ مسارَ مواصلات بيدِه`);
  }
  const api = codeOf(fs.readFileSync(path.join(ROOT, "mowasalat_api.js"), "utf8"));
  assert.ok(api.includes("\"Authorization\": `Bearer ${apiKey}`"), "الترويسةُ تُبنى في موضعٍ واحد");
  assert.ok((api.match(/Authorization/g) || []).length === 1, "الترويسةُ مكتوبةٌ أكثرَ من مرّة");
});

t("(و٣) الحقنُ وحدَه: handleOrderChange وapplyRideEvent تأخذانِ db أوّلاً", () => {
  const src = fs.readFileSync(path.join(ROOT, "transport.js"), "utf8");
  assert.ok(src.includes("async function handleOrderChange(db,"));
  assert.ok(src.includes("async function applyRideEvent(db,"));
  assert.ok(src.includes("async function sweepUnacceptedRides(db,"));
});

// ═════════════════════════ (ز) mowasalat_api ═════════════════════════

t("(ز١) التوقيعُ يَفشلُ مُغلَقاً: بلا سرٍّ أو بلا ترويسةٍ أو بطولٍ مختلفٍ ⇒ رفض", () => {
  const crypto = require("crypto");
  const body = Buffer.from("{\"a\":1}");
  const good = crypto.createHmac("sha256", "s").update(body).digest("hex");
  assert.strictEqual(mowasalat.verifySignature("s", body, good), true);
  assert.strictEqual(mowasalat.verifySignature("s", body, good.toUpperCase()), true);
  assert.strictEqual(mowasalat.verifySignature("", body, good), false);
  assert.strictEqual(mowasalat.verifySignature("s", body, undefined), false);
  assert.strictEqual(mowasalat.verifySignature("s", body, "abc"), false);
  const flipped = (good[0] === "0" ? "1" : "0") + good.slice(1);
  assert.strictEqual(mowasalat.verifySignature("s", body, flipped), false);
  assert.strictEqual(mowasalat.verifySignature("other", body, good), false);
});

t("(ز٢) خريطةُ الحالات: المعروفُ يُطبَّع، والمجهولُ null لا حالةً عشوائيّة", () => {
  assert.strictEqual(mowasalat.normalizeStatus("DRIVER_ASSIGNED"), "accepted");
  assert.strictEqual(mowasalat.normalizeStatus(" arrived "), "arrived");
  assert.strictEqual(mowasalat.normalizeStatus("teleported"), null);
  assert.strictEqual(mowasalat.normalizeStatus(undefined), null);
  const ev = mowasalat.parseWebhookEvent({event: "ride.updated",
    ride: {id: 77, reference: "o:outbound:1", status: "en_route", eta_minutes: "9",
      driver: {name: "س", phone: "05", vehicle_plate: "ق 1"}}});
  assert.deepStrictEqual(ev, {rideId: "77", reference: "o:outbound:1", status: "driving",
    driver: {name: "س", phone: "05", plate: "ق 1"}, etaMinutes: 9, location: null});
  assert.strictEqual(mowasalat.parseWebhookEvent(null).reference, null);
  // الموقعُ بشكلَيه، وغيرُ الصالحِ (خارجَ المدى أو نصٌّ) يُسقَط لا يُكتَب.
  assert.deepStrictEqual(mowasalat.parseWebhookEvent({ride: {reference: "r", status: "arrived",
    location: {lat: "17.5", lng: 42.1}}}).location, {lat: 17.5, lng: 42.1});
  assert.deepStrictEqual(mowasalat.parseWebhookEvent({ride: {reference: "r", status: "arrived",
    driver: {location: {latitude: 17.5, longitude: 42.1}}}}).location, {lat: 17.5, lng: 42.1});
  assert.strictEqual(mowasalat.parseWebhookEvent({ride: {reference: "r", status: "arrived",
    location: {lat: 95, lng: 42.1}}}).location, null);
});

tAsync("(ز٣) لا رميَ على حالةِ HTTP، والتحليلُ متسامحٌ، و404 عندَ الإلغاءِ «أُلغيت»", async () => {
  const realFetch = global.fetch;
  const calls = [];
  try {
    global.fetch = async (url, opts) => {
      calls.push([url, opts]);
      if (url.endsWith("/cancel")) return {ok: false, status: 404, text: async () => "not json"};
      if (opts.method === "POST") return {ok: false, status: 503, text: async () => "<html>"};
      return {ok: true, status: 200, text: async () => JSON.stringify({status: "arrived"})};
    };
    const cfg = {baseUrl: "https://api.example/", apiKey: "K"};
    const c = await mowasalat.createRide(cfg, {reference: "r", pickup: {lat: 1, lng: 2, label: "a"},
      dropoff: {lat: 3, lng: 4, label: "b"}, pickupAt: "2026-01-01T00:00:00Z",
      passengerCount: 2});
    assert.deepStrictEqual({ok: c.ok, httpStatus: c.httpStatus, rideId: c.rideId}, {ok: false, httpStatus: 503, rideId: null});
    const sent = JSON.parse(calls[0][1].body);
    assert.strictEqual(sent.passenger_count, 2);
    assert.ok(!("passenger" in sent), "الجسمُ المُرسَلُ بلا راكبةٍ بالاسم");
    assert.strictEqual(calls[0][0], "https://api.example/v1/rides", "شرطةُ النهايةِ تُزال");
    assert.strictEqual(calls[0][1].headers.Authorization, "Bearer K");
    const x = await mowasalat.cancelRide(cfg, "id 1");
    assert.deepStrictEqual({ok: x.ok, status: x.status}, {ok: true, status: "cancelled"});
    assert.ok(calls[1][0].includes("/v1/rides/id%201/cancel"));
    const g = await mowasalat.getRide(cfg, "z");
    assert.strictEqual(g.status, "arrived");
    global.fetch = async () => {
      throw new Error("down");
    };
    const g2 = await mowasalat.getRide(cfg, "z");
    assert.deepStrictEqual({ok: g2.ok, status: g2.status}, {ok: false, status: null},
        "getRide يَبتلعُ خطأَ الشبكةِ كـ«لا نعرف»");
    await assert.rejects(() => mowasalat.createRide(cfg, {pickup: {}, dropoff: {}, passengerCount: 1}),
        /down/, "createRide يُمرّرُ خطأَ الشبكةِ ليُكتَبَ failed عندَ المُنادي");
  } finally {
    global.fetch = realFetch;
  }
});

tAsync("(ز٤) لكلِّ نداءٍ مهلة: مزوّدٌ معلَّقٌ لا يُعلِّقُ المُشغّلَ ولا المكنسة", async () => {
  const realFetch = global.fetch;
  const realTimeout = AbortSignal.timeout;
  const asked = [];
  const passed = [];
  try {
    AbortSignal.timeout = (ms) => {
      const signal = {ms};
      asked.push(signal);
      return signal;
    };
    global.fetch = async (_url, opts) => {
      passed.push(opts.signal);
      return {ok: true, status: 200, text: async () => "{}"};
    };
    const cfg = {baseUrl: "https://api.example", apiKey: "K"};
    await mowasalat.createRide(cfg, {reference: "r", pickup: {lat: 1, lng: 2, label: "a"},
      dropoff: {lat: 3, lng: 4, label: "b"}, pickupAt: "2026-01-01T00:00:00Z", passengerCount: 1});
    await mowasalat.cancelRide(cfg, "x");
    await mowasalat.getRide(cfg, "x");
    assert.strictEqual(asked.length, 3, "الطلبُ والإلغاءُ والاستعلام");
    for (let i = 0; i < 3; i++) {
      assert.strictEqual(asked[i].ms, mowasalat.REQUEST_TIMEOUT_MS, `النداء ${i + 1}`);
      assert.strictEqual(passed[i], asked[i], `النداء ${i + 1}: المهلةُ هي ما يُمرَّرُ إلى fetch`);
    }
    assert.ok(mowasalat.REQUEST_TIMEOUT_MS >= 5000 && mowasalat.REQUEST_TIMEOUT_MS <= 30000,
        "أقصرُ من ردٍّ عاديٍّ تُفشِلُ السليم، وأطولُ من ذلك لا تَحمي مكنسةً تَمرُّ على رحلاتٍ عدّة");
  } finally {
    global.fetch = realFetch;
    AbortSignal.timeout = realTimeout;
  }
});

// ═══════════ (ح) التطبيقُ هو المنسّق: الحالةُ من الرحلة، والإنجازُ بالوقت ═══════════

const GeoPointFake = function(lat, lng) {
  this.latitude = lat; this.longitude = lng;
};

tAsync("(ح١) انطلاقُ سيارةِ الذهابِ ⇒ on_the_way، ووصولُها ⇒ in_progress بطوابعِه وموقعِه", async () => {
  const db = fakeDb({"orders/o1": {...seededLive(), status: "scheduled"}});
  const q = fakePush();
  const r1 = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "driving", location: {lat: 17.3, lng: 42.6}}, {queuePush: q, now: NOW, GeoPoint: GeoPointFake});
  let o = db._store.get("orders/o1");
  assert.strictEqual(r1.orderStatusTo, "on_the_way");
  assert.strictEqual(o.status, "on_the_way");
  assert.strictEqual(o.on_the_way_at, NOW);
  assert.strictEqual(o.status_source, "transport");
  assert.deepStrictEqual([o.driver_location.latitude, o.driver_location.longitude], [17.3, 42.6]);
  const r2 = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "arrived"}, {queuePush: q, now: NOW, GeoPoint: GeoPointFake});
  o = db._store.get("orders/o1");
  assert.strictEqual(r2.orderStatusTo, "in_progress");
  assert.strictEqual(o.status, "in_progress");
  assert.strictEqual(o.arrived_at, NOW);
  assert.strictEqual(o.start_time, NOW);
});

tAsync("(ح٢) إلى الأمامِ فقط، ومن الذهابِ فقط: لا in_progress من completed، ولا أثرَ لرحلةِ العودة، ولا موقعَ بلا GeoPoint", async () => {
  // طلبٌ أُنجِزَ (بيدٍ أو بالوقت) ثمّ وصلَ حدثُ ذهابٍ متأخّر ⇒ الحالةُ لا تَرجِع.
  const db = fakeDb({"orders/o1": {...seededLive(), status: "completed"}});
  const q = fakePush();
  const r = await transport.applyRideEvent(db, {rideId: "r_1", reference: "o1:outbound:2",
    status: "arrived", location: {lat: 1, lng: 2}}, {queuePush: q, now: NOW});
  assert.strictEqual(r.applied, true, "الساقُ تُحدَّثُ");
  assert.strictEqual(r.orderStatusTo, null);
  const o = db._store.get("orders/o1");
  assert.strictEqual(o.status, "completed");
  assert.strictEqual(o.driver_location, undefined, "بلا GeoPoint مَحقونٍ لا يُكتَبُ موقعٌ");
  // رحلةُ العودةِ لا تُحرّكُ الحالةَ ولا تَكتبُ موقعاً.
  const db2 = fakeDb({"orders/o1": {...BASE, status: "completed", transport: {
    return: {state: "accepted", gen: 1, provider_ride_id: "r_9"}}}});
  const r2 = await transport.applyRideEvent(db2, {rideId: "r_9", reference: "o1:return:1",
    status: "driving", location: {lat: 1, lng: 2}}, {queuePush: q, now: NOW, GeoPoint: GeoPointFake});
  assert.strictEqual(r2.orderStatusTo, null);
  assert.strictEqual(db2._store.get("orders/o1").status, "completed");
  assert.strictEqual(db2._store.get("orders/o1").driver_location, undefined);
});

tAsync("(ح٣) الإنجازُ بالوقت: مدّةُ الطلبِ من الوصولِ ⇒ completed بمفتاحِ الجوائزِ وتحريرِ العاملة؛ وما لم يَحِن أو بلا رحلةٍ لا يُمَسّ", async () => {
  const h = 3600e3;
  const arrivedLeg = {outbound: {state: "arrived", gen: 1}};
  const db = fakeDb({
    // حانَ: وصلت قبلَ ٤ ساعاتٍ ودقيقة، والمدّةُ ٤.
    "orders/due": {...BASE, status: "in_progress", arrived_at: ts(NOW.getTime() - 4 * h - 60e3), transport: arrivedLeg},
    // لم يَحِن: وصلت قبلَ ساعة.
    "orders/early": {...BASE, status: "in_progress", arrived_at: ts(NOW.getTime() - h), transport: arrivedLeg},
    // سائقٌ بشريٌّ بلا رحلةٍ: خارجَ النطاقِ ولو مضت مدّتُه.
    "orders/human": {...BASE, status: "in_progress", arrived_at: ts(NOW.getTime() - 9 * h)},
    // رحلةٌ لم تَصِل (ما زالت في الطريق): لا إنجاز.
    "orders/driving": {...BASE, status: "in_progress", arrived_at: ts(NOW.getTime() - 9 * h),
      transport: {outbound: {state: "driving", gen: 1}}},
    // غيرُ مدفوعٍ: لا إنجازَ آليّاً لِما لا يَحقُّ له.
    "orders/unpaid": {...BASE, is_paid: false, status: "in_progress", arrived_at: ts(NOW.getTime() - 9 * h), transport: arrivedLeg},
    // مدّةٌ أطولُ (٨ ساعات) وصلت قبلَ ٥: لم يَحِن — المدّةُ من الطلبِ لا ثابتةٌ.
    "orders/long": {...BASE, hours_contracted: 8, status: "in_progress", arrived_at: ts(NOW.getTime() - 5 * h), transport: arrivedLeg},
    "drivers/w1": {current_order_id: "due", is_available: false},
  });
  const FieldValue = {increment: (n) => ({__inc: n})};
  const Timestamp = {fromDate: (d) => ts(d.getTime())};
  const n = await transport.sweepAutoComplete(db, {now: NOW, Timestamp, FieldValue});
  assert.strictEqual(n, 1);
  const o = db._store.get("orders/due");
  assert.strictEqual(o.status, "completed");
  assert.strictEqual(o.rewards_handled_by, "server", "مفتاحُ الجوائزِ وخصمِ الزيارة");
  assert.strictEqual(o.completed_by, transport.AUTO_COMPLETED_BY);
  assert.strictEqual(o.end_time, NOW);
  const w = db._store.get("drivers/w1");
  assert.strictEqual(w.current_order_id, null);
  assert.strictEqual(w.is_available, true);
  assert.deepStrictEqual(w.completed_orders_count, {__inc: 1});
  for (const id of ["early", "human", "driving", "unpaid", "long"]) {
    assert.strictEqual(db._store.get(`orders/${id}`).status, "in_progress", id);
  }
  // مرّةً ثانيةً: لا شيءَ يُعادُ إنجازُه.
  assert.strictEqual(await transport.sweepAutoComplete(db, {now: NOW, Timestamp, FieldValue}), 0);
});

tAsync("(ح٤) تحريرُ العاملةِ بحارسِ المِلكيّة: منشغلةٌ بطلبٍ آخرَ لا تُحرَّر، والعدّادُ يُزادُ على أيِّ حال", async () => {
  const db = fakeDb({
    "orders/due": {...BASE, status: "in_progress", arrived_at: ts(NOW.getTime() - 5 * 3600e3),
      transport: {outbound: {state: "completed", gen: 1}}},
    "drivers/w1": {current_order_id: "other", is_available: false},
  });
  const FieldValue = {increment: (n) => ({__inc: n})};
  await transport.sweepAutoComplete(db, {now: NOW, Timestamp: {}, FieldValue});
  assert.strictEqual(db._store.get("orders/due").status, "completed");
  const w = db._store.get("drivers/w1");
  assert.strictEqual(w.current_order_id, "other");
  assert.strictEqual(w.is_available, false);
  assert.deepStrictEqual(w.completed_orders_count, {__inc: 1});
});

t("(ح٥) المصدر: الإنجازُ الآليُّ موصولٌ بالمكنسةِ ومشروطٌ بالتفعيل، والويب هوك يَحقنُ GeoPoint، وجدولُ التقدّمِ إلى الأمامِ فقط", () => {
  const idx = codeOf(fs.readFileSync(path.join(ROOT, "index.js"), "utf8"));
  const i = idx.indexOf("exports.sweepTransportRides");
  const j = idx.indexOf("\nexports.", i + 10);
  const body = idx.slice(i, j);
  assert.ok(body.includes("transport.sweepAutoComplete("), "المكنسةُ لا تُنادي الإنجازَ الآليّ");
  assert.ok(body.includes("readConfig(") && body.indexOf("cfg.enabled") < body.indexOf("sweepAutoComplete("),
      "الإنجازُ الآليُّ بلا شرطِ التفعيل");
  assert.ok(body.includes("FieldValue"), "عدّادُ الإنجازِ بلا FieldValue");
  const w = idx.slice(idx.indexOf("exports.mowasalatWebhook"), idx.indexOf("\nexports.", idx.indexOf("exports.mowasalatWebhook") + 10));
  assert.ok(/applyRideEvent\([\s\S]*?GeoPoint/.test(w), "الويب هوك لا يَحقنُ GeoPoint فلا موقعَ للعميلة");
  // الجدول: لا حالةَ هدفٍ أدنى من مصدرِها، ومصادرُها حالاتٌ قبلَ الهدفِ وحدَها.
  const rank = {scheduled: 0, assigned: 0, accepted: 0, on_the_way: 1, in_progress: 2, completed: 3};
  for (const [k, v] of Object.entries(transport.ORDER_PROGRESS_BY_RIDE)) {
    assert.ok(["driving", "arrived", "completed"].includes(k));
    for (const f of v.from) assert.ok(rank[f] < rank[v.to], `${k}: ${f} → ${v.to} ليس تقدّماً`);
    assert.ok(!v.from.includes("completed") && !v.from.includes("cancelled"), `${k}: يُحرّكُ طلباً منتهياً`);
  }
  // `rewards_handled_by: "server"` هو ما يَقرؤه onOrderRewards — شاهدُ التعليل.
  assert.ok(idx.includes("after.rewards_handled_by !== \"server\""), "مفتاحُ الجوائزِ تغيّر — يُراجَعُ الإنجازُ الآليّ");
  const src = fs.readFileSync(path.join(ROOT, "transport.js"), "utf8");
  assert.ok(src.includes("async function sweepAutoComplete(db,"));
});

// ═══ (ط) التحويلُ بالإبقاء: البديلةُ أوّلاً، والسابقةُ مَردودةٌ أو ملغاة ═══
//
// التبديلُ المعتادُ يُلغي ثمّ يَطلب (ب٣). التحويلُ بعدَ مهلةِ القبولِ عكسُه:
// رحلةٌ قائمةٌ لم يَقبلها أحدٌ بعدُ خيرٌ من لا رحلة، فلا تُلغى حتى تَقومَ
// بديلتُها. وما يُثبَّتُ هنا أنّ السابقةَ تنتهي بإحدى اثنتَين دائماً.

/**
 * مزوّدانِ بسجلٍّ واحدٍ يُرى فيه ترتيبُ النداءاتِ بينَهما.
 * @param {object} [o] {own, partner}: لكلٍّ {create, createThrows, onCreate, cancel, hint}
 * @return {object}
 */
function twoProviders(o) {
  const log = [];
  const mk = (name, c) => ({
    name, label: name, cfg: {}, ...(c.hint ? {cancelFailedHint: c.hint} : {}),
    api: {
      createRide: async (_c, req) => {
        log.push([name, "create", req.reference]);
        if (c.onCreate) await c.onCreate(req);
        if (c.createThrows) throw new Error("ECONNRESET");
        return c.create ||
          {ok: true, httpStatus: 201, rideId: `${name}_new`, status: "requested", result: {}};
      },
      cancelRide: async (_c, id) => {
        log.push([name, "cancel", id]);
        return c.cancel || {ok: true, httpStatus: 200, status: "cancelled", result: {}};
      },
    },
  });
  const own = mk("fleet", (o && o.own) || {});
  const partner = mk("mowasalat", (o && o.partner) || {});
  return {log, own, partner, providers: {fleet: own, mowasalat: partner}};
}

const refused = (httpStatus, message) => ({ok: false, httpStatus, rideId: null, status: null,
  result: message ? {message} : {}});
const NOT_CANCELLED = {ok: false, httpStatus: 500, status: null, result: {}};
// رحلةُ ذهابٍ معروضةٌ على سائقينا لم يَقبلها أحد — ما يُحوَّلُ بعدَ المهلة.
const HELD = {state: "requested", gen: 1, provider: "fleet", reference: "o1:outbound:1",
  provider_ride_id: "o1_outbound_1", for_driver_id: "w1", for_service_ms: TOMORROW};
const heldOrder = (more) => ({...BASE, transport: {outbound: {...HELD}}, ...(more || {})});
const handOver = (db, two, q, more) => transport.requestLeg(db, "o1", "outbound", true,
    {...deps(two.partner, q), providers: two.providers, keepPrevious: true, ...(more || {})});
const outLeg = (db) => db._store.get("orders/o1").transport.outbound;
const CREATE_2 = ["mowasalat", "create", "o1:outbound:2"];
const DROP_HELD = ["fleet", "cancel", "o1_outbound_1"];

tAsync("(ط١) البديلةُ تُطلَبُ أوّلاً ثمّ تُلغى السابقةُ عندَ مزوّدِها هي — والساقُ للبديلة", async () => {
  const db = fakeDb({"orders/o1": heldOrder()});
  const two = twoProviders();
  const q = fakePush();
  assert.deepStrictEqual(await handOver(db, two, q), {outcome: "requested", gen: 2});
  assert.deepStrictEqual(two.log, [CREATE_2, DROP_HELD], "الترتيب: إنشاءٌ ثمّ إلغاء، لا العكس");
  const leg = outLeg(db);
  assert.deepStrictEqual(
      {state: leg.state, gen: leg.gen, provider: leg.provider, id: leg.provider_ride_id},
      {state: "requested", gen: 2, provider: "mowasalat", id: "mowasalat_new"});
  assert.strictEqual(q.calls.length, 0);

  // السابقةُ لم يَقبل مزوّدُها إلغاءَها: تنبيهٌ بنصِّه هو، والبديلةُ قائمة.
  const db2 = fakeDb({"orders/o1": heldOrder()});
  const two2 = twoProviders({own: {cancel: NOT_CANCELLED, hint: "أخبِر السائقَ هاتفيّاً."}});
  const q2 = fakePush();
  assert.strictEqual((await handOver(db2, two2, q2)).outcome, "requested");
  assert.strictEqual(outLeg(db2).provider_ride_id, "mowasalat_new");
  assert.strictEqual(q2.calls.length, 1);
  assert.strictEqual(q2.calls[0][1], "تعذّر إلغاء رحلة التوصيل 🚐");
  assert.strictEqual(q2.calls[0][2], "الطلب #A-1: تعذّر إلغاء رحلة الذهاب — أخبِر السائقَ هاتفيّاً.");
});

tAsync("(ط٢) تَعذّرت البديلة ⇒ الساقُ تُرَدُّ كما كانت (+gen_seq): لا إلغاءَ ولا failed ولا تنبيه", async () => {
  const rows = [
    // [ما جرى، ردُّ الشريك، الخطأُ المنقول، يُعادُ لاحقاً؟]
    ["شبكةٌ أو مهلة", {createThrows: true}, "ECONNRESET", true],
    ["ازدحام", {create: refused(429, "slow down")}, "slow down (HTTP 429)", true],
    ["عطلُ خادم", {create: refused(500)}, "رفض المزوّد (HTTP 500)", true],
    ["رفضٌ أدنى الخمسمئة", {create: refused(499, "closed")}, "closed (HTTP 499)", false],
    ["طلبٌ لا يُقبَل", {create: refused(422, "bad pickup")}, "bad pickup (HTTP 422)", false],
    ["مفتاحٌ خاطئ", {create: refused(401, "unauthorized")}, "unauthorized (HTTP 401)", false],
    ["رسالةٌ طويلة", {create: refused(400, "x".repeat(400))}, "x".repeat(300), false],
  ];
  for (const [what, partner, error, retryable] of rows) {
    const db = fakeDb({"orders/o1": heldOrder()});
    const two = twoProviders({partner});
    const q = fakePush();
    assert.deepStrictEqual(await handOver(db, two, q), {outcome: "kept", gen: 2, error, retryable}, what);
    assert.deepStrictEqual(outLeg(db), {...HELD, gen_seq: 2}, `${what}: الساقُ كما كانت`);
    assert.deepStrictEqual(two.log, [CREATE_2], `${what}: السابقةُ لا تُلغى`);
    assert.strictEqual(q.calls.length, 0, `${what}: الرحلةُ القائمةُ قائمة، فلا تنبيهَ فشل`);
  }
});

tAsync("(ط٣) لا سلسلةَ بدائلَ في وضعِ الإبقاء؛ وبلا إبقاءٍ يُحوَّلُ الطلبُ الأوّلُ فوراً", async () => {
  const db = fakeDb({"orders/o1": heldOrder()});
  const two = twoProviders({partner: {create: refused(503)}});
  const third = fakeProvider();
  const q = fakePush();
  assert.strictEqual((await handOver(db, two, q, {fallback: third})).outcome, "kept");
  assert.deepStrictEqual(third.calls, [], "رحلةٌ قائمةٌ لا تُستبدَلُ بتجربةِ ثالث");
  assert.deepStrictEqual(outLeg(db), {...HELD, gen_seq: 2});

  // المقابل: لا رحلةَ قائمةً تُحفَظ، فتعذُّرُ الأوّلِ يُحوِّلُ إلى البديلِ في النداءِ نفسِه.
  const db2 = fakeDb({"orders/o1": {...BASE}});
  const first = fakeProvider({create: refused(503)});
  const second = fakeProvider({create: {ok: true, httpStatus: 201, rideId: "s_1", status: "requested", result: {}}});
  second.name = "second";
  const r = await transport.requestLeg(db2, "o1", "outbound", false, {...deps(first, q), fallback: second});
  assert.deepStrictEqual(r, {outcome: "requested", gen: 2});
  assert.deepStrictEqual(second.calls, [["create", "o1:outbound:2"]]);
  assert.deepStrictEqual({p: outLeg(db2).provider, id: outLeg(db2).provider_ride_id}, {p: "second", id: "s_1"});
  assert.strictEqual(q.calls.length, 0, "تحويلٌ نجح ليس فشلاً يُنبَّهُ عنه");
});

tAsync("(ط٤) بلا مقرٍّ أو موقعٍ أو موعدٍ في وضعِ الإبقاء ⇒ تُرَدُّ الساقُ بسببٍ مقروءٍ لا يُعادُ، ولا نداءَ لمزوّد", async () => {
  const rows = [
    ["مقرّ", {cfg: {...CFG, hq: null}}, {}, "لا موقعَ مقرٍّ في الإعدادات"],
    ["موقع", {}, {location: null}, "الطلب بلا موقع"],
    ["موعد", {}, {service_date: null}, "الطلب بلا موعد"],
  ];
  for (const [what, depsMore, orderMore, error] of rows) {
    const db = fakeDb({"orders/o1": heldOrder(orderMore)});
    const two = twoProviders();
    const q = fakePush();
    assert.deepStrictEqual(await handOver(db, two, q, depsMore),
        {outcome: "kept", gen: 2, error, retryable: false}, what);
    assert.deepStrictEqual(two.log, [], what);
    assert.deepStrictEqual(outLeg(db), {...HELD, gen_seq: 2}, what);
    assert.strictEqual(q.calls.length, 0, what);
  }
});

tAsync("(ط٥) الجيلُ لا يُعادُ استعمالُه: بعدَ الردِّ يَأخذُ الحجزُ التالي ما فوقَ gen_seq", async () => {
  const db = fakeDb({"orders/o1": heldOrder()});
  const q = fakePush();
  assert.strictEqual((await handOver(db, twoProviders({partner: {create: refused(503)}}), q)).gen, 2);
  assert.strictEqual(outLeg(db).gen, 1, "الساقُ عادت إلى جيلِها");
  // المحاولةُ التالية: جيلٌ ٣ لا ٢ — حدثٌ متأخّرٌ من محاولةِ الجيلِ ٢ لا يُطابقُ رحلةً أخرى.
  const ok = twoProviders();
  assert.deepStrictEqual(await handOver(db, ok, q), {outcome: "requested", gen: 3});
  assert.deepStrictEqual(ok.log, [["mowasalat", "create", "o1:outbound:3"], DROP_HELD]);
  assert.strictEqual(outLeg(db).gen, 3);

  // الأعلى من الاثنَين هو المرجع، أيّاً كان الفارق.
  const db2 = fakeDb({"orders/o2": {...BASE, transport: {outbound: {...HELD, gen: 2, gen_seq: 7}}}});
  assert.strictEqual((await transport.claimLeg(db2, "o2", "outbound", true, "fake", NOW)).gen, 8);
  const db3 = fakeDb({"orders/o3": {...BASE, transport: {outbound: {...HELD, gen: 9, gen_seq: 4}}}});
  assert.strictEqual((await transport.claimLeg(db3, "o3", "outbound", true, "fake", NOW)).gen, 10);
  // وساقٌ كُتبت قبلَ هذا الحقل: gen + 1 كما كان.
  const db4 = fakeDb({"orders/o4": {...BASE, transport: {outbound: {state: "failed", gen: 4}}}});
  assert.strictEqual((await transport.claimLeg(db4, "o4", "outbound", false, "fake", NOW)).gen, 5);
});

tAsync("(ط٦) تَغيّرَ الطلبُ ونحن ننتظرُ بديلةً تَعذّرت: السابقةُ يتيمةٌ فتُلغى، ولا تُرَدُّ ساقٌ لم تَعُد مطلوبة", async () => {
  // (١) لم يَعُد الطلبُ يَنتظرُ رحلةً (أُلغي، أو فُكَّ إسنادُه) والساقُ ما زالت حجزَنا:
  //     تُكتَبُ cancelled — لا تُرَدُّ رحلةٌ حيّةٌ إلى طلبٍ كهذا.
  for (const [what, change] of [["إلغاء", {status: "cancelled"}], ["فكُّ إسناد", {driver_id: null}]]) {
    const db = fakeDb({"orders/o1": heldOrder()});
    const two = twoProviders({partner: {create: refused(503),
      onCreate: () => Object.assign(db._store.get("orders/o1"), change)}});
    const q = fakePush();
    assert.deepStrictEqual(await handOver(db, two, q), {outcome: "superseded", gen: 2}, what);
    assert.deepStrictEqual({state: outLeg(db).state, gen: outLeg(db).gen}, {state: "cancelled", gen: 2}, what);
    assert.deepStrictEqual(two.log, [CREATE_2, DROP_HELD], what);
    assert.strictEqual(q.calls.length, 0, what);
  }

  // (٢) الساقُ لم تَعُد حجزَنا (جيلٌ آخرُ حُجِز، أو أَلغاها مُشغّلُ الإلغاء): لا تُمَسّ،
  //     والسابقةُ لا يَعرفُها أحدٌ سوانا فتُلغى هنا.
  const others = [
    ["جيلٌ آخر", {state: "requesting", gen: 3, provider: "mowasalat", reference: "o1:outbound:3"}],
    ["أُلغيت", {state: "cancelled", gen: 2, provider: "mowasalat", reference: "o1:outbound:2"}],
  ];
  for (const [what, legNow] of others) {
    const db = fakeDb({"orders/o1": heldOrder()});
    const two = twoProviders({partner: {create: refused(503), onCreate: () => {
      db._store.get("orders/o1").transport.outbound = {...legNow};
    }}});
    const q = fakePush();
    assert.deepStrictEqual(await handOver(db, two, q), {outcome: "superseded", gen: 2}, what);
    assert.deepStrictEqual(outLeg(db), legNow, `${what}: ساقُ غيرِنا كما هي`);
    assert.deepStrictEqual(two.log, [CREATE_2, DROP_HELD], what);
  }

  // (٣) واليتيمةُ لم يَقبل مزوّدُها إلغاءَها: تنبيهٌ، لا سكوتٌ عن سيارةٍ بلا طلب.
  const db = fakeDb({"orders/o1": heldOrder()});
  const two = twoProviders({own: {cancel: NOT_CANCELLED},
    partner: {create: refused(503), onCreate: () => {
      db._store.get("orders/o1").status = "cancelled";
    }}});
  const q = fakePush();
  assert.strictEqual((await handOver(db, two, q)).outcome, "superseded");
  assert.strictEqual(q.calls.length, 1);
  assert.strictEqual(q.calls[0][2], "الطلب #A-1: لم يَقبل المزوّد إلغاء رحلة الذهاب — ألغِها يدويّاً.");
});

tAsync("(ط٧) قامت البديلةُ وقد أُلغيَ الطلبُ في الأثناء: تُلغى الاثنتان — لا سيارةَ لطلبٍ أُلغي", async () => {
  const cancelMeanwhile = (db) => () => {
    const o = db._store.get("orders/o1");
    o.status = "cancelled";
    o.transport.outbound.state = "cancelled";
  };
  const db = fakeDb({"orders/o1": heldOrder()});
  const two = twoProviders({partner: {onCreate: cancelMeanwhile(db)}});
  const q = fakePush();
  assert.deepStrictEqual(await handOver(db, two, q), {outcome: "superseded", gen: 2});
  assert.deepStrictEqual(two.log, [CREATE_2, DROP_HELD, ["mowasalat", "cancel", "mowasalat_new"]]);
  assert.strictEqual(outLeg(db).state, "cancelled");
  assert.ok(!("provider_ride_id" in outLeg(db)), "لا معرّفَ رحلةٍ يُكتَبُ على ساقٍ أُلغيت");
  assert.strictEqual(q.calls.length, 0);

  // والبديلةُ لم يَقبل مزوّدُها إلغاءَها: تنبيهٌ بنصِّ مزوّدِها (لا نصَّ له ⇒ العامّ).
  const db2 = fakeDb({"orders/o1": heldOrder()});
  const two2 = twoProviders({own: {hint: "أخبِر السائقَ هاتفيّاً."},
    partner: {onCreate: cancelMeanwhile(db2), cancel: NOT_CANCELLED}});
  const q2 = fakePush();
  assert.strictEqual((await handOver(db2, two2, q2)).outcome, "superseded");
  assert.strictEqual(q2.calls.length, 1);
  assert.strictEqual(q2.calls[0][2], "الطلب #A-1: لم يَقبل المزوّد إلغاء رحلة الذهاب — ألغِها يدويّاً.");
});

tAsync("(ط٨) الإبقاءُ بلا رحلةٍ قائمةٍ تُحفَظ ⇒ السلوكُ المعتاد: failed مكتوبةٌ وتنبيه", async () => {
  const rows = [
    ["ساقٌ فشلت", {state: "failed", gen: 1, provider: "fleet"}],
    ["ساقٌ أُلغيت ومعها معرّف", {state: "cancelled", gen: 1, provider: "fleet", provider_ride_id: "o1_outbound_1"}],
    ["حجزٌ بلا معرّفِ رحلة", {state: "requesting", gen: 1, provider: "fleet"}],
  ];
  for (const [what, prev] of rows) {
    const db = fakeDb({"orders/o1": {...BASE, transport: {outbound: prev}}});
    const two = twoProviders({partner: {create: refused(503)}});
    const q = fakePush();
    assert.deepStrictEqual(await handOver(db, two, q), {outcome: "failed", gen: 2}, what);
    assert.strictEqual(outLeg(db).state, "failed", what);
    assert.deepStrictEqual(two.log, [CREATE_2], what);
    assert.strictEqual(q.calls.length, 1, what);
  }
  // ولا ساقَ أصلاً: طلبٌ أوّلُ عاديّ.
  const db = fakeDb({"orders/o1": {...BASE}});
  const q = fakePush();
  assert.deepStrictEqual(await handOver(db, twoProviders({partner: {create: refused(503)}}), q),
      {outcome: "failed", gen: 1});
  assert.strictEqual(q.calls.length, 1);
});

// ═══ (ي) ما حولَ التحويل: العنوان، والطلبُ المحذوف، ونصُّ التنبيه، و`legNeeded` ═══

t("(ي١) عنوانٌ ليس https كغيابِه: لا مزوّدَ، فلا يَخرجُ المفتاحُ على قناةٍ مكشوفة", () => {
  const sel = (baseUrl) => transport.selectProvider({provider: "mowasalat", baseUrl}, {apiKey: "k"});
  for (const bad of ["http://api.x", "ftp://api.x", "api.x", "//api.x", "", undefined,
    "xhttps://api.x", "http://api.x/?next=https://"]) {
    assert.strictEqual(sel(bad), null, String(bad));
  }
  assert.deepStrictEqual(sel("https://api.x").cfg, {baseUrl: "https://api.x", apiKey: "k"});
  assert.strictEqual(sel("HTTPS://api.x").name, "mowasalat", "المخطَّطُ لا يُفرَّقُ بحالةِ الحرف");
  // المحاكي لا عنوانَ له ولا مفتاح.
  assert.strictEqual(transport.selectProvider({provider: "simulator", baseUrl: "http://x"}, {}).name, "simulator");
  // والمكنسةُ لا تَجدُ شريكاً تُحوِّلُ إليه — لا أنّها تُحوِّلُ إلى عنوانٍ مكشوف.
  const own = {name: "fleet", api: {}, cfg: {}};
  const r = transport.resolveProviders(
      {provider: "mowasalat", baseUrl: "http://api.x", dispatchPolicy: "own_first"}, {apiKey: "k"}, own);
  assert.deepStrictEqual([r.provider, r.fallback, r.partner, r.providers.mowasalat], [own, null, null, null]);
});

tAsync("(ي٢) حذفُ الطلبِ: رحلتُه الحيّةُ تُلغى عندَ مزوّدِها من آخرِ ما عُرِف عنه، ولا كتابةَ على مستندٍ زال", async () => {
  const live = {...BASE, transport: {
    outbound: {state: "accepted", gen: 1, provider: "fake", provider_ride_id: "r_1"},
    return: {state: "completed", gen: 1, provider: "fake", provider_ride_id: "r_0"}}};
  const db = fakeDb({});
  const p = fakeProvider();
  const q = fakePush();
  const done = await transport.handleOrderChange(db, {orderId: "o9", before: live, after: null}, deps(p, q));
  assert.deepStrictEqual(done, [{type: "cancel", legs: ["outbound"]}]);
  assert.deepStrictEqual(p.calls, [["cancel", "r_1"]], "الحيّةُ وحدَها، والمنتهيةُ لا تُمَسّ");
  assert.strictEqual(db._writes.length, 0);
  assert.ok(!db._store.has("orders/o9"), "كتابةٌ على مستندٍ محذوفٍ تَرمي أو تُعيدُ إنشاءَه");
  assert.strictEqual(q.calls.length, 0);

  // ومزوّدٌ لم يَقبل: تنبيهٌ برمزِ الطلبِ من آخرِ ما عُرِف عنه، ولا كتابةَ كذلك.
  const p2 = fakeProvider({cancel: NOT_CANCELLED});
  const q2 = fakePush();
  await transport.handleOrderChange(db, {orderId: "o9", before: live, after: null}, deps(p2, q2));
  assert.strictEqual(db._writes.length, 0);
  assert.strictEqual(q2.calls.length, 1);
  assert.ok(q2.calls[0][2].startsWith("الطلب #A-1: "), q2.calls[0][2]);
  assert.deepStrictEqual(q2.calls[0][4], {orderId: "o9", leg: "outbound"});

  // ومستندٌ زالَ ولا «قبلَ» له: لا شيءَ يُلغى ولا خطأ.
  const p3 = fakeProvider();
  await transport.cancelLegs(db, "o9", ["outbound", "return"], deps(p3, q), null);
  assert.deepStrictEqual(p3.calls, []);
});

tAsync("(ي٣) نصُّ «تعذّر الإلغاء» من مزوّدِ الرحلةِ نفسِها؛ وغيابُه، أو غيابُ المزوّد، ⇒ النصُّ العامّ", async () => {
  const two = twoProviders({own: {cancel: NOT_CANCELLED, hint: "أخبِر السائقَ هاتفيّاً."},
    partner: {cancel: NOT_CANCELLED}});
  const run = async (legName, legProvider, providers) => {
    const leg = {state: "accepted", gen: 1, provider: legProvider, provider_ride_id: "r_1"};
    const before = {...BASE, transport: {[legName]: leg}};
    const after = {...before, status: "cancelled"};
    const db = fakeDb({"orders/o1": after});
    const q = fakePush();
    await transport.handleOrderChange(db, {orderId: "o1", before, after},
        {...deps(providers.mowasalat || null, q), providers});
    assert.strictEqual(q.calls.length, 1, `${legName}/${legProvider}`);
    return {call: q.calls[0], leg: db._store.get("orders/o1").transport[legName]};
  };
  const a = await run("outbound", "fleet", two.providers);
  assert.deepStrictEqual([a.call[0], a.call[1], a.call[3]],
      ["ADMIN_BROADCAST", "تعذّر إلغاء رحلة التوصيل 🚐", "admin_transport_alert"]);
  assert.strictEqual(a.call[2], "الطلب #A-1: تعذّر إلغاء رحلة الذهاب — أخبِر السائقَ هاتفيّاً.");
  assert.deepStrictEqual(a.call[4], {orderId: "o1", leg: "outbound"});
  assert.deepStrictEqual(a.call[5], transport.ADMIN_ROLES);
  assert.deepStrictEqual({state: a.leg.state, error: a.leg.error},
      {state: "cancelled", error: "تعذّر إبلاغ المزوّد بالإلغاء"});

  const b = await run("outbound", "mowasalat", two.providers);
  assert.strictEqual(b.call[2], "الطلب #A-1: لم يَقبل المزوّد إلغاء رحلة الذهاب — ألغِها يدويّاً.");
  // مزوّدٌ لم يَعُد مهيّأً (مفتاحٌ أُزيل): لا نداءَ يُمكن، فتنبيهٌ بالنصِّ العامّ لا سكوت.
  const c = await run("outbound", "mowasalat", {fleet: two.own, mowasalat: null});
  assert.strictEqual(c.call[2], "الطلب #A-1: لم يَقبل المزوّد إلغاء رحلة الذهاب — ألغِها يدويّاً.");
  assert.strictEqual(c.leg.state, "cancelled");
  // والعودةُ تُسمّى باسمِها.
  const d = await run("return", "fleet", two.providers);
  assert.strictEqual(d.call[2], "الطلب #A-1: تعذّر إلغاء رحلة العودة — أخبِر السائقَ هاتفيّاً.");
  assert.deepStrictEqual(d.call[4], {orderId: "o1", leg: "return"});
});

t("(ي٤) هل ما زالت الساقُ مطلوبة؟ جدولٌ — و«الإلغاءُ» فيه هو «الإلغاءُ» في decide", () => {
  const o = (status, more) => ({status, driver_id: "w1", ...(more || {})});
  const rows = [
    // [الطلب، الذهاب، العودة]
    [null, "no", "no"],
    [o("cancelled"), "no", "no"],
    [o("scheduled", {driver_id: null}), "no", "no"],
    [o("completed", {driver_id: ""}), "no", "no"],
    [o("scheduled"), "yes", "hold"],
    [o("assigned"), "yes", "hold"],
    [o("accepted"), "yes", "hold"],
    [o("on_the_way"), "yes", "hold"],
    [o("in_progress"), "served", "hold"],
    [o("completed"), "served", "yes"],
    [o("pending"), "hold", "hold"],
    [o("under_review"), "hold", "hold"],
    [o(undefined), "hold", "hold"],
  ];
  for (const [order, out, ret] of rows) {
    const what = JSON.stringify(order);
    assert.strictEqual(transport.legNeeded(order, "outbound"), out, `ذهاب ${what}`);
    assert.strictEqual(transport.legNeeded(order, "return"), ret, `عودة ${what}`);
  }
  // ما يَراه decide إلغاءً هو ما تَراه legNeeded «لا»: تعريفٌ واحدٌ، لا اثنانِ يَفترقان
  // فتُلغى رحلةٌ هنا وتُرَدُّ هناك.
  const liveOut = {transport: {outbound: {state: "accepted", gen: 1, provider_ride_id: "r_1"}}};
  for (const status of ["cancelled", "canceled", "Cancelled", "rejected", "expired", "completed", "pending"]) {
    const acts = transport.decide({...BASE, ...liveOut}, {...BASE, ...liveOut, status}, NOW.getTime());
    assert.strictEqual(acts.some((a) => a.type === "cancel"),
        transport.legNeeded({...BASE, status}, "outbound") === "no", status);
  }
  assert.deepStrictEqual(transport.legPatch("return", {state: "cancelled", error: null}),
      {"transport.return.state": "cancelled", "transport.return.error": null});
});

(async () => {
  for (const [name, fn] of asyncTests) {
    try {
      await fn();
      console.log("  ok -", name);
      passed++;
    } catch (e) {
      console.error("  NOT OK -", name, "\n   ", e.message);
      process.exitCode = 1;
    }
  }
  console.log(`\ntransport tests: ${passed} passed`);
})();
