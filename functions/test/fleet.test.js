"use strict";

// سائقو المؤسّسةِ إلى جانبِ مواصلات — تشغيل: node test/fleet.test.js (ضمن npm test).
//
// ═══ ما يحرسه ═══
//
// (أ) السياسةُ والهويّة: مَن يُطلَبُ منه أوّلاً ومَن البديل، ومَن هو «سائقُ نقل»
//     (نوعُ المستندِ **و**دورُ الحسابِ **و**النشاطُ معاً).
// (ب) العرضُ: بلا بياناتِ العميلةِ ولا اسمِ العاملة، وبلا سائقٍ ⇒ الشريكُ فوراً.
// (ج) القبولُ: الأوّلُ يَفوزُ وحدَه، وبياناتُ العميلةِ تُنسَخُ عندَه لا قبلَه، ولا
//     قبولَ لرحلةِ طلبٍ مضى.
// (د) الحركةُ والموقعُ والاعتذار: للسائقِ صاحبِ الرحلةِ وحدَه، وبالترتيب، وفي
//     وقتِها؛ والتكرارُ ليس خطأً؛ وبياناتُ العميلةِ تُمحى في كتابةِ الإغلاقِ نفسِها.
// (هـ) المكنسة: جدولُ الأحكامِ صفّاً صفّاً، ثمّ التحويلُ الذي يُبقي الرحلةَ حتى
//     تَقومَ بديلتُها، وما يَجري إن سبقَها سائقٌ أو إدارةٌ بلحظة.
// (و) سباقُ القبولِ مع كتابةِ الإنشاء، وإلغاءٌ أثناءَ الإنشاء.
// (ز) المصدر: التوصيلُ في index.js والقواعد.
//
// ═══ قاعدةُ البياناتِ الزائفة ═══
//
// اللقطةُ **نسخةٌ** لا المستندُ نفسُه، وكتاباتُ المعاملةِ تُؤجَّلُ حتى يَعودَ جسمُها،
// وتُعادُ المعاملةُ إن تَغيّرَ ما قرأته قبلَ التثبيت — كما في Firestore. بلا ذلك
// يَنجحُ اختبارُ سباقٍ لأنّ القارئَ يَرى كتابةَ غيرِه في الكائنِ الذي بيدِه، لا لأنّ
// الشفرةَ أعادت القراءةَ داخلَ المعاملة. و`hooks.beforeTxGet` يُدخِلُ فعلاً بينَ
// قراءتَين، وعليه تُبنى اختباراتُ التداخل؛ وكلٌّ منها يُثبِتُ أنّ فعلَه وقعَ فعلاً
// (`fired`) كي لا يَمرَّ أخضرَ إن تَغيّرَ عددُ القراءات.

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {FieldValue} = require("firebase-admin/firestore");
const transport = require("../transport");
const fleet = require("../fleet");
const drivers = require("../drivers");

let passed = 0;
const tests = [];
const t = (name, fn) => tests.push([name, fn]);

// تحذيراتُ الوحدتَين (سقوطٌ إلى البديل، تعذّرُ إلغاء) تُجمَعُ ولا تُطبَع.
const warns = [];
console.warn = (...a) => warns.push(a.join(" "));

const DELETE = FieldValue.delete();
const isDelete = (v) => !!v && typeof v === "object" && typeof v.isEqual === "function" && v.isEqual(DELETE);
const isPlain = (v) => !!v && typeof v === "object" &&
  (v.constructor === Object || Object.getPrototypeOf(v) === null);

/**
 * @param {*} v
 * @return {*} نسخةٌ عميقةٌ من الخرائطِ والقوائمِ والتواريخ؛ وما عداها كما هو
 */
function clone(v) {
  if (v instanceof Date) return new Date(v.getTime());
  if (Array.isArray(v)) return v.map(clone);
  if (!isPlain(v)) return v;
  const o = {};
  for (const [k, x] of Object.entries(v)) o[k] = clone(x);
  return o;
}

/**
 * ما يَرفضُه Firestore الحقيقيُّ يَرفضُه الزائف: قيمةٌ undefined أينما كانت
 * (لا `ignoreUndefinedProperties` في index.js)، وحذفُ حقلٍ من داخلِ خريطة.
 * @param {*} v
 * @param {string} where
 * @param {boolean} nested
 */
function assertStorable(v, where, nested) {
  assert.notStrictEqual(v, undefined, `قيمةٌ undefined في ${where}`);
  if (isDelete(v)) {
    assert.ok(!nested, `حذفُ حقلٍ من داخلِ خريطةٍ في ${where}`);
    return;
  }
  if (Array.isArray(v)) v.forEach((x, i) => assertStorable(x, `${where}[${i}]`, true));
  else if (isPlain(v)) for (const [k, x] of Object.entries(v)) assertStorable(x, `${where}.${k}`, true);
}

/**
 * @param {object} seed {"collection/id": data}
 * @return {object} db زائفة: collection/runTransaction، ومعها hooks وlog وpeek وdrop
 */
function fakeDb(seed) {
  const store = new Map();
  const ver = new Map();
  const log = [];
  const hooks = {beforeGet: null, beforeTxGet: null};
  const bump = (p) => ver.set(p, (ver.get(p) || 0) + 1);
  for (const [p, d] of Object.entries(seed || {})) store.set(p, clone(d));

  const write = (p, obj, kind) => {
    if (kind === "set") {
      assertStorable(obj, p, true);
      store.set(p, clone(obj));
    } else {
      if (!store.has(p)) throw new Error(`NOT_FOUND: ${p}`);
      const doc = store.get(p);
      for (const [key, v] of Object.entries(obj)) {
        assertStorable(v, `${p}:${key}`, false);
        const parts = key.split(".");
        let o = doc;
        for (const part of parts.slice(0, -1)) {
          if (!isPlain(o[part])) o[part] = {};
          o = o[part];
        }
        if (isDelete(v)) delete o[parts[parts.length - 1]];
        else o[parts[parts.length - 1]] = clone(v);
      }
    }
    bump(p);
    log.push([kind, p, Object.keys(obj)]);
  };
  const snap = (p) => {
    const exists = store.has(p);
    const copy = exists ? clone(store.get(p)) : undefined;
    return {exists, id: p.split("/")[1], ref: ref(p), data: () => (exists ? clone(copy) : undefined)};
  };
  const ref = (p) => ({
    path: p,
    id: p.split("/")[1],
    get: async () => {
      if (hooks.beforeGet) await hooks.beforeGet(p);
      return snap(p);
    },
    update: async (obj) => write(p, obj, "update"),
    set: async (obj) => write(p, obj, "set"),
  });
  const query = (c, filters, n) => ({
    doc: (id) => ref(`${c}/${id}`),
    where: (f, op, v) => {
      assert.ok(op === "==" || op === "in", `مرشِّحٌ لا يَدعمُه الزائف: ${op}`);
      if (op === "in") assert.ok(Array.isArray(v) && v.length > 0 && v.length <= 30, "in تَحتاجُ قائمةً غيرَ فارغة");
      return query(c, [...filters, [f, op, v]], n);
    },
    limit: (k) => query(c, filters, k),
    get: async () => {
      const docs = [...store.keys()].filter((p) => p.startsWith(`${c}/`)).sort()
          .filter((p) => filters.every(([f, op, v]) => {
            const x = store.get(p)[f];
            return op === "==" ? x === v : v.includes(x);
          }))
          .slice(0, n || undefined).map(snap);
      return {docs, size: docs.length, empty: docs.length === 0};
    },
  });
  const runTransaction = async (fn) => {
    for (let attempt = 0; attempt < 5; attempt++) {
      const reads = new Map();
      const writes = [];
      const out = await fn({
        get: async (r) => {
          assert.strictEqual(writes.length, 0, "قراءةٌ بعدَ كتابةٍ داخلَ المعاملة");
          if (hooks.beforeTxGet) await hooks.beforeTxGet(r.path);
          if (!reads.has(r.path)) reads.set(r.path, ver.get(r.path) || 0);
          return snap(r.path);
        },
        update: (r, obj) => {
          writes.push([r.path, obj, "update"]);
        },
        set: (r, obj) => {
          writes.push([r.path, obj, "set"]);
        },
      });
      if ([...reads].some(([p, v]) => (ver.get(p) || 0) !== v)) continue;
      for (const [p, , kind] of writes) {
        if (kind === "update" && !store.has(p)) throw new Error(`NOT_FOUND: ${p}`);
      }
      for (const [p, obj, kind] of writes) write(p, obj, kind);
      return out;
    }
    throw new Error("المعاملةُ لم تَستقرَّ بعدَ خمسِ محاولات");
  };
  return {
    collection: (c) => query(c, [], 0),
    runTransaction,
    hooks,
    log,
    peek: (p) => (store.has(p) ? clone(store.get(p)) : undefined),
    drop: (p) => {
      store.delete(p);
      bump(p);
    },
  };
}

/**
 * يُدخِلُ `fn` قبلَ القراءةِ رقم `n` للمسارِ داخلَ معاملة، مرّةً واحدة (يُطفئُ نفسَه
 * قبلَ أن يَعمل، فقراءاتُ `fn` نفسِها لا تُعيدُ إشعالَه).
 * @param {object} db
 * @param {string} pathName
 * @param {number} n
 * @param {Function} fn
 * @return {{fired:boolean}}
 */
function atTxRead(db, pathName, n, fn) {
  const state = {fired: false, seen: 0};
  db.hooks.beforeTxGet = async (p) => {
    if (p !== pathName || ++state.seen !== n) return;
    db.hooks.beforeTxGet = null;
    state.fired = true;
    await fn();
  };
  return state;
}

const NOW = new Date("2026-12-26T06:00:00Z");
const MIN = 60e3;
const at = (min) => new Date(NOW.getTime() + min * MIN);
const CFG = transport.normalizeConfig({enabled: true, dispatch_policy: "own_first",
  hq_location: {latitude: 17.1, longitude: 42.6}, hq_label: "المقر", lead_minutes: 45});
// الموعدُ بعدَ ساعتَين ⇒ الالتقاطُ (قبلَه بـ٤٥ دقيقة) عندَ الدقيقةِ ٧٥.
const PICKUP = 75;
const ORDER = {code: "A-1", status: "scheduled", is_paid: true, client_name: "نورة", client_phone: "0555",
  driver_id: "pool_worker_1", driver_name: "فاطمة", final_amount: 230, zone_name: "صبيا",
  location: {latitude: 17.2, longitude: 42.7}, service_date: at(120), hours_contracted: 4};
const man = (name, phone, more) => ({role: "driver", type: "driver", name, phone, is_active: true, ...more});
// كما يَكتبُهما مسارا الإنشاء: المستندُ يَحملُ `role` و`type` معاً، والحسابُ `role`.
const STAFF = {
  "drivers/d1": man("سالم", "0501"), "users/d1": {role: "driver"},
  "drivers/d2": man("علي", "0502"), "users/d2": {role: "driver"},
  "drivers/d3": man("موقوف", "0503", {is_suspended: true}), "users/d3": {role: "driver"},
  "drivers/d4": man("معطَّل", "0504", {is_active: false}), "users/d4": {role: "driver"},
  "drivers/ghost": man("بلا حساب", "0505"),
  "drivers/w1": man("عاملة", "0506", {role: "worker", type: "worker"}), "users/w1": {role: "worker"},
  // حسابٌ قديمٌ بلا تصنيف، ومستندٌ وحسابٌ يَختلفان: لا أحدَ منهم سائقُ نقل.
  "drivers/notype": {role: "driver", name: "بلا تصنيف", phone: "0507", is_active: true}, "users/notype": {role: "driver"},
  "drivers/mix1": man("مستندُه عاملة", "0508", {role: "worker", type: "worker"}), "users/mix1": {role: "driver"},
  "drivers/mix2": man("حسابُه عاملة", "0509"), "users/mix2": {role: "worker"},
};
const NO_DRIVERS = Object.fromEntries(Object.entries(STAFF).filter(([p]) => !/\/d[12]$/.test(p)));
const RIDE = "transport_rides/o1_outbound_1";
const ZERO = {handedOver: 0, alerted: 0, closed: 0, reoffered: 0};
const LOC = {location: {lat: 17.15, lng: 42.65}};

/**
 * @param {object} [cfg] {create: ردٌّ ثابتٌ بدلَ النجاح، onCreate: يُنادى قبلَ الرد}
 * @return {object} مزوّدٌ شريكٌ زائفٌ يُسجّلُ نداءاتِه
 */
function partner(cfg = {}) {
  const calls = [];
  let made = 0;
  return {name: "mowasalat", label: "مواصلات", cfg: {}, calls, api: {
    createRide: async (_c, r) => {
      calls.push(["create", r.reference]);
      if (cfg.onCreate) await cfg.onCreate(r);
      if (cfg.create) return cfg.create;
      made++;
      return {ok: true, httpStatus: 201, rideId: `m${made}`, status: "requested", result: {}};
    },
    cancelRide: async (_c, id) => {
      calls.push(["cancel", id]);
      return {ok: true};
    }}};
}
const refusal = (httpStatus, message) => ({ok: false, httpStatus, rideId: null, status: null, result: {message}});

/**
 * @param {object} seed
 * @param {object} [o] {partner, cfg}
 * @return {object} بيئةُ اختبار: قاعدةٌ ودفعاتٌ واعتمادياتٌ كما يَبنيها `_transportDeps`
 */
function env(seed, o = {}) {
  const db = fakeDb(seed);
  const pushes = [];
  const queuePush = async (...a) => {
    pushes.push(a);
  };
  const mk = (now, own) => ({cfg: o.cfg || CFG, provider: own, fallback: o.partner || null,
    partner: o.partner || null, own, providers: {fleet: own, mowasalat: o.partner || null},
    queuePush, now, GeoPoint: function(a, b) {
      this.latitude = a; this.longitude = b;
    }});
  const deps = (now = NOW) => mk(now, fleet.fleetProvider(db, {queuePush, now}));
  return {
    db, pushes, deps,
    order: (id = "o1") => db.peek(`orders/${id}`),
    ride: (id = "o1_outbound_1") => db.peek(`transport_rides/${id}`),
    leg: (name = "outbound", id = "o1") => ((db.peek(`orders/${id}`) || {}).transport || {})[name],
    put: (p, patch) => db.collection(p.split("/")[0]).doc(p.split("/")[1]).update(patch),
    sent: (type) => pushes.filter((p) => p[3] === type),
    act: (uid, action, extra, now, rideId = "o1_outbound_1") =>
      fleet.updateRide(db, {uid, rideId, action, ...extra}, deps(now)),
    // إلغاءُ الطلبِ كما يَجري: كتابةُ الحالةِ ثمّ مُشغِّلُ التغيير.
    cancelOrder: async (now = NOW) => {
      const before = db.peek("orders/o1");
      await db.collection("orders").doc("o1").update({status: "cancelled"});
      await transport.handleOrderChange(db, {orderId: "o1", before, after: db.peek("orders/o1")}, deps(now));
    },
    // المكنسةُ تَبتلعُ خطأَ كلِّ رحلةٍ وتَطبعُه؛ والاختبارُ لا يَقبلُ خطأً مبتلَعاً.
    sweep: async (now, extra) => {
      const errs = [];
      const orig = console.error;
      console.error = (...a) => errs.push(a.join(" "));
      try {
        const n = await fleet.sweepRides(db, {...deps(now), ...extra});
        assert.deepStrictEqual(errs, [], "المكنسةُ ابتلعت خطأً");
        return n;
      } finally {
        console.error = orig;
      }
    },
  };
}

/**
 * @param {object} [o] {partner, cfg, seed}
 * @return {Promise<object>} بيئةٌ فيها الطلبُ ورحلةُ ذهابِه معروضةً على سائقينا
 */
async function offered(o = {}) {
  const e = env({"orders/o1": ORDER, ...STAFF, ...(o.seed || {})}, o);
  const r = await transport.requestLeg(e.db, "o1", "outbound", false, e.deps());
  assert.strictEqual(r.outcome, "requested");
  return e;
}

/**
 * @param {object} e
 * @param {string} [id]
 */
function assertScrubbed(e, id = "o1_outbound_1") {
  const r = e.ride(id);
  const closing = e.db.log.filter(([, p, keys]) => p === `transport_rides/${id}` && keys.includes("status")).pop()[2];
  for (const f of fleet.SCRUB_FIELDS) {
    assert.ok(!(f in r), `بقي ${f} بعدَ الإغلاق`);
    assert.ok(closing.includes(f), `${f} لم يُمحَ في كتابةِ الإغلاقِ نفسِها`);
  }
}

// ═══ (أ) السياسةُ والهويّة ═══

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

t("(أ٣) سائقُ النقلِ لا يَدخلُ السعةَ، والعاملةُ لا تَقبلُ رحلة: النوعُ والدورُ والنشاطُ معاً", () => {
  const is = drivers.isActiveTransportDriver;
  const D = {type: "driver", is_active: true};
  assert.strictEqual(is(D, {role: "driver"}), true);
  assert.strictEqual(is(D, {staff_role: "driver", role: "client"}), true, "staff_role يَسبقُ role");
  assert.strictEqual(is({type: "driver"}, {role: "driver"}), true, "غيابُ is_active نشاط");
  for (const [d, u, why] of [
    [null, {role: "driver"}, "بلا مستند"],
    [D, null, "بلا حساب"],
    [D, {role: "worker"}, "حسابُه عاملة"],
    [D, {staff_role: "worker", role: "driver"}, "staff_role عاملة"],
    [{is_active: true}, {role: "driver"}, "بلا تصنيف"],
    [{role: "driver", is_active: true}, {role: "driver"}, "role على المستندِ ليس تصنيفاً"],
    [{type: "worker", is_active: true}, {role: "driver"}, "مستندُه عاملة"],
    [{...D, is_active: false}, {role: "driver"}, "معطَّل"],
    [{...D, is_suspended: true}, {role: "driver"}, "موقوف"],
  ]) assert.strictEqual(is(d, u), false, why);
  assert.strictEqual(drivers.isAssignableDriver(D, {role: "driver"}), false, "سائقُ نقلٍ أُسنِدَ إليه طلبُ تنظيف");
  const W = {type: "worker", is_active: true};
  assert.strictEqual(drivers.isAssignableDriver(W, {role: "worker"}), true);
  assert.strictEqual(is(W, {role: "worker"}), false, "عاملةٌ عُدَّت سائقَ نقل");
});

t("(أ٤) «هل من سائقٍ نشط؟» و«كم رحلةً بيدِه؟»", async () => {
  assert.strictEqual(await fleet.hasActiveDriver(fakeDb(STAFF)), true);
  assert.strictEqual(await fleet.hasActiveDriver(fakeDb(NO_DRIVERS)), false, "لا أحدَ ممّن بقي سائقُ نقل");
  const ride = (status, uid = "d1") => ({driver_uid: uid, status});
  const db = fakeDb({"transport_rides/a": ride("accepted"), "transport_rides/b": ride("driving"),
    "transport_rides/c": ride("arrived"), "transport_rides/d": ride("completed"),
    "transport_rides/e": ride("cancelled"), "transport_rides/f": ride("offered", null),
    "transport_rides/g": ride("accepted", "d2")});
  assert.strictEqual(await fleet.liveRidesOf(db, "d1"), 3, "الجاريةُ: مقبولةٌ ومنطلقةٌ وواصلة");
  assert.strictEqual(await fleet.liveRidesOf(db, "d2"), 1);
  assert.strictEqual(await fleet.liveRidesOf(db, "d3"), 0);
});

// ═══ (ب) العرض ═══

t("(ب١) العرضُ يَصلُ السائقين النشطين وحدَهم، بلا بياناتِ عميلةٍ ولا عاملةٍ ولا مبلغ", async () => {
  const e = await offered();
  assert.strictEqual(e.leg().provider, "fleet");
  assert.strictEqual(e.leg().state, "requested");
  assert.strictEqual(e.ride().status, "offered");
  assert.strictEqual(e.ride().zone_name, "صبيا");
  assert.deepStrictEqual(e.pushes.map((p) => p[0]).sort(), ["d1", "d2"]);
  assert.ok(e.pushes.every((p) => p[3] === "ride_available"));
  // العرضُ يَقرؤه كلُّ سائقٍ نشط: حقولُه هذه وحدَها، وكلُّ حقلٍ يُزادُ عليها يُراجَع.
  assert.deepStrictEqual(Object.keys(e.ride()).sort(), ["driver_uid", "gen", "leg", "offered_at", "order_code",
    "order_id", "passenger_count", "pickup_at", "reference", "status", "zone_name"], "حقلٌ زائدٌ في العرض");
  const shown = JSON.stringify([e.ride(), e.pushes]);
  for (const secret of ["نورة", "0555", "فاطمة", "230", "17.2"]) {
    assert.ok(!shown.includes(secret), `العرضُ يَكشفُ ${secret}`);
  }
});

t("(ب٢) لا سائقَ نشطاً ⇒ الشريكُ فوراً بجيلٍ جديد؛ وبلا شريكٍ ⇒ فشلٌ وتنبيه", async () => {
  const p = partner();
  const e = env({"orders/o1": ORDER, ...NO_DRIVERS}, {partner: p});
  const r = await transport.requestLeg(e.db, "o1", "outbound", false, e.deps());
  assert.strictEqual(r.outcome, "requested");
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]]);
  assert.strictEqual(e.leg().provider, "mowasalat");
  assert.strictEqual(e.leg().provider_ride_id, "m1");
  assert.strictEqual(e.ride(), undefined, "عرضٌ كُتِبَ ولا سائقَ يَراه");
  assert.deepStrictEqual(e.pushes, []);

  const e2 = env({"orders/o1": ORDER, ...NO_DRIVERS});
  const r2 = await transport.requestLeg(e2.db, "o1", "outbound", false, e2.deps());
  assert.strictEqual(r2.outcome, "failed");
  assert.strictEqual(e2.leg().state, "failed");
  assert.strictEqual(e2.pushes[0][0], "ADMIN_BROADCAST");
});

// ═══ (ج) القبول ═══

t("(ج١) سائقان يَقبلان: الأوّلُ يَفوزُ، والثاني يُقالُ له، وبياناتُ العميلةِ تُنسَخُ عندَ القبولِ لا قبلَه", async () => {
  const e = await offered();
  assert.deepStrictEqual(await e.act("d1", "accept"), {ok: true, status: "accepted"});
  assert.deepStrictEqual(await e.act("d2", "accept"), {ok: false, reason: "taken"});
  const r = e.ride();
  assert.strictEqual(r.driver_uid, "d1");
  assert.strictEqual(r.client_name, "نورة");
  assert.strictEqual(r.client_phone, "0555");
  assert.strictEqual(r.dropoff.lat, 17.2);
  assert.strictEqual(r.pickup.label, "المقر");
  assert.strictEqual(e.leg().state, "accepted");
  assert.strictEqual(e.leg().driver.name, "سالم");
  assert.ok(!JSON.stringify(r).includes("فاطمة"), "اسمُ العاملةِ وصلَ السائق");

  // رحلةٌ أُلغيت وساقُها لم تُحدَّث بعد: يُقالُ له «انتهت» لا «أخذها غيرُك».
  const g = await offered();
  await g.put(RIDE, {status: "cancelled"});
  assert.deepStrictEqual(await g.act("d1", "accept"), {ok: false, reason: "gone"});
  assert.strictEqual(g.ride().driver_uid, null);
});

t("(ج٢) موقوفٌ وعاملةٌ وغريبٌ ومَن اختلفَ مستندُه وحسابُه ⇒ رفضٌ بلا كتابة", async () => {
  const e = await offered();
  const before = e.db.log.length;
  for (const uid of ["d3", "d4", "ghost", "w1", "client", "notype", "mix1", "mix2"]) {
    assert.deepStrictEqual(await e.act(uid, "accept"), {ok: false, reason: "not_driver"}, uid);
  }
  assert.deepStrictEqual(await e.act("d1", "accept", {}, NOW, "nope"), {ok: false, reason: "not_found"});
  assert.strictEqual(e.db.log.length, before, "رفضٌ كتبَ شيئاً");
  assert.strictEqual(e.ride().status, "offered");
});

t("(ج٣) لا قبولَ لرحلةِ طلبٍ لم يَعُد يَنتظرُها، ولا تُنسَخُ بياناتُ عميلتِه", async () => {
  for (const patch of [{status: "cancelled"}, {status: "in_progress"}, {driver_id: null}, {status: "pending"}]) {
    const e = await offered();
    await e.put("orders/o1", patch);
    const before = e.db.log.length;
    assert.deepStrictEqual(await e.act("d1", "accept"), {ok: false, reason: "gone"}, JSON.stringify(patch));
    assert.strictEqual(e.db.log.length, before, "رفضٌ كتبَ شيئاً");
    const r = e.ride();
    assert.strictEqual(r.status, "offered");
    assert.strictEqual(r.driver_uid, null);
    assert.ok(!("client_phone" in r) && !("dropoff" in r), "بياناتُ العميلةِ نُسِخت مع الرفض");
  }
});

// ═══ (د) الحركةُ والموقعُ والاعتذار ═══

t("(د١) الذهابُ كاملاً: قبولٌ ⇒ انطلاقٌ ⇒ موقعٌ حيٌّ ⇒ وصول، والطلبُ يَتحرّكُ معه", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  assert.deepStrictEqual(await e.act("d1", "location", LOC), {ok: false, reason: "wrong_state"}, "موقعٌ قبلَ الانطلاق");
  assert.deepStrictEqual(await e.act("d2", "driving"), {ok: false, reason: "not_yours"});
  assert.deepStrictEqual(await e.act("d1", "completed"), {ok: false, reason: "wrong_state"}, "وصولٌ بلا انطلاق");
  assert.deepStrictEqual(await e.act("d1", "driving"), {ok: true, status: "driving"});
  assert.strictEqual(e.order().status, "on_the_way");
  assert.strictEqual(e.order().driver_location, undefined, "موقعٌ كُتِبَ بلا نداءِ موقع");
  assert.deepStrictEqual(await e.act("d1", "arrived", {}, at(1)), {ok: false, reason: "wrong_state"}, "«وصلتُ البابَ» للعودةِ وحدَها");
  assert.deepStrictEqual(await e.act("d1", "location", LOC, at(5)), {ok: true, status: "driving"});
  assert.strictEqual(e.order().driver_location.latitude, 17.15);
  assert.strictEqual(e.order().driver_location.longitude, 42.65);
  assert.strictEqual(e.order().last_location_update.getTime(), at(5).getTime());
  assert.deepStrictEqual(await e.act("d2", "location", LOC, at(6)), {ok: false, reason: "not_yours"});
  assert.deepStrictEqual(await e.act("d1", "location", {location: {lat: 95, lng: 42}}, at(6)),
      {ok: false, reason: "bad_location"});
  assert.deepStrictEqual(await e.act("d1", "completed", {}, at(20)), {ok: true, status: "completed"});
  assert.strictEqual(e.order().status, "in_progress");
  assert.strictEqual(e.ride().status, "completed");
  assert.strictEqual(e.leg().state, "completed");
  assert.deepStrictEqual(await e.act("d1", "location", LOC, at(21)), {ok: false, reason: "gone"}, "موقعٌ بعدَ الوصول");
  assert.strictEqual(e.order().last_location_update.getTime(), at(5).getTime());
});

t("(د٢) لا انطلاقَ قبلَ الموعدِ بأكثرَ من ثلاثِ ساعات", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  assert.deepStrictEqual(await e.act("d1", "driving", {}, at(-5 * 60)), {ok: false, reason: "too_early"});
  assert.deepStrictEqual(await e.act("d1", "driving", {}, at(PICKUP - 181)), {ok: false, reason: "too_early"});
  assert.strictEqual(e.ride().status, "accepted");
  assert.strictEqual(e.order().status, "scheduled");
  assert.deepStrictEqual(await e.act("d1", "driving", {}, at(PICKUP - 180)), {ok: true, status: "driving"});
});

t("(د٣) العودةُ: انطلاقٌ ⇒ وصولٌ لبابِ العميلة ⇒ إنهاء، ولا موقعَ للعميلة", async () => {
  const e = env({"orders/o1": {...ORDER, status: "completed"}, ...STAFF});
  assert.strictEqual((await transport.requestLeg(e.db, "o1", "return", false, e.deps())).outcome, "requested");
  const id = "o1_return_1";
  const act = (action, extra, now) => e.act("d1", action, extra, now, id);
  assert.deepStrictEqual(await act("accept"), {ok: true, status: "accepted"});
  assert.strictEqual(e.ride(id).pickup.lat, 17.2, "العودةُ تَبدأُ من بيتِ العميلة");
  assert.strictEqual(e.ride(id).dropoff.label, "المقر");
  assert.deepStrictEqual(await act("driving"), {ok: true, status: "driving"});
  assert.deepStrictEqual(await act("location", LOC, at(1)), {ok: false, reason: "wrong_state"}, "لا تتبّعَ في العودة");
  assert.deepStrictEqual(await act("completed", {}, at(2)), {ok: false, reason: "wrong_state"}, "إنهاءٌ قبلَ الوصول");
  assert.deepStrictEqual(await act("arrived", {}, at(3)), {ok: true, status: "arrived"});
  assert.deepStrictEqual(await act("release", {}, at(4)), {ok: false, reason: "wrong_state"});
  assert.deepStrictEqual(await act("completed", {}, at(30)), {ok: true, status: "completed"});
  assert.strictEqual(e.order().driver_location, undefined);
  assert.strictEqual(e.order().status, "completed");
  assert.strictEqual(e.leg("return").state, "completed");
  assert.strictEqual(e.ride(id).status, "completed");
  assertScrubbed(e, id);
});

t("(د٤) الاعتذارُ يُعيدُ العرضَ بجيلٍ جديدٍ ويُبلّغُ الإدارةَ بما وقع؛ ولا اعتذارَ بعدَ الانطلاق", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  e.pushes.length = 0;
  assert.deepStrictEqual(await e.act("d1", "release"), {ok: true, status: "released"});
  assert.strictEqual(e.ride().status, "cancelled");
  assert.strictEqual(e.ride().released_by, "d1");
  assert.strictEqual(e.ride("o1_outbound_2").status, "offered");
  assert.strictEqual(e.ride("o1_outbound_2").driver_uid, null);
  assert.strictEqual(e.leg().gen, 2);
  assert.strictEqual(e.leg().state, "requested");
  assert.strictEqual(e.leg().driver, undefined, "السائقُ المعتذرُ بقي على الرحلةِ الجديدة");
  const alerts = e.sent("admin_transport_alert");
  assert.strictEqual(alerts.length, 1);
  assert.strictEqual(alerts[0][1], "سائق اعتذر عن رحلة ⚠️");
  assert.strictEqual(alerts[0][2], "الطلب #A-1: اعتذر سالم عن رحلة الذهاب — أُعيد طلبها آليّاً.");
  assert.deepStrictEqual(e.sent("ride_cancelled"), [], "المعتذرُ أُبلِغَ بإلغاءِ ما تركَه هو");

  // الطلبُ فقدَ موقعَه فلا بديلةَ تُطلَب: تُقالُ للإدارةِ كما هي، لا «أُعيد طلبها».
  const f = await offered();
  await f.act("d1", "accept");
  await f.put("orders/o1", {location: null});
  f.pushes.length = 0;
  assert.deepStrictEqual(await f.act("d1", "release"), {ok: true, status: "released"});
  assert.strictEqual(f.leg().state, "failed");
  assert.strictEqual(f.ride().status, "cancelled");
  assert.strictEqual(f.ride("o1_outbound_2"), undefined);
  const said = f.sent("admin_transport_alert").find((p) => p[1] === "سائق اعتذر عن رحلة ⚠️")[2];
  assert.ok(said.endsWith(" — ولم تُطلَب بديلة لها، راجع تفاصيل الطلب.") && !said.includes("أُعيد"), said);

  const g = await offered();
  await g.act("d1", "accept");
  await g.act("d1", "driving");
  const before = g.db.log.length;
  assert.deepStrictEqual(await g.act("d1", "release"), {ok: false, reason: "wrong_state"});
  assert.deepStrictEqual(await g.act("d2", "release"), {ok: false, reason: "not_yours"});
  assert.strictEqual(g.db.log.length, before, "اعتذارٌ مرفوضٌ كتبَ شيئاً");
});

t("(د٥) إلغاءُ الطلبِ يُلغي الرحلةَ عندَ **مزوّدِها** ويُبلّغُ سائقَها، ولو صارت السياسةُ الشريكَ وحدَه", async () => {
  const p = partner();
  const e = await offered({partner: p});
  await e.act("d1", "accept");
  e.pushes.length = 0;
  const before = e.order();
  await e.put("orders/o1", {status: "cancelled"});
  await transport.handleOrderChange(e.db, {orderId: "o1", before, after: e.order()},
      {...e.deps(), provider: p, fallback: null});
  assert.strictEqual(e.ride().status, "cancelled");
  assert.strictEqual(e.leg().state, "cancelled");
  assert.deepStrictEqual(p.calls, [], "أُلغيت عندَ الشريكِ رحلةٌ ليست عندَه");
  assert.deepStrictEqual(e.sent("ride_cancelled").map((x) => [x[0], x[4].rideId]), [["d1", "o1_outbound_1"]]);
  assert.deepStrictEqual(await e.act("d1", "driving"), {ok: false, reason: "gone"});
});

t("(د٦) تكرارُ نداءٍ نَفذَ ليس خطأً ولا كتابةً ثانيةً ولا إشعاراً ثانياً", async () => {
  /**
   * @param {object} e
   * @param {Array} call [uid, action, extra, now, rideId]
   * @param {object} want
   */
  const again = async (e, call, want) => {
    const [wrote, pushed] = [e.db.log.length, e.pushes.length];
    assert.deepStrictEqual(await e.act(...call), want, call.slice(0, 2).join(" "));
    assert.strictEqual(e.db.log.length, wrote, `تكرارُ ${call[1]} كتبَ`);
    assert.strictEqual(e.pushes.length, pushed, `تكرارُ ${call[1]} أشعرَ`);
  };
  const e = await offered();
  await e.act("d1", "accept");
  await again(e, ["d1", "accept"], {ok: true, status: "accepted"});
  await again(e, ["d2", "accept"], {ok: false, reason: "taken"});
  await e.act("d1", "driving");
  await again(e, ["d1", "driving", {}, at(1)], {ok: true, status: "driving"});
  await again(e, ["d1", "accept", {}, at(1)], {ok: true, status: "driving"});
  await e.act("d1", "completed", {}, at(20));
  await again(e, ["d1", "completed", {}, at(21)], {ok: true, status: "completed"});
  await again(e, ["d1", "driving", {}, at(21)], {ok: true, status: "completed"});
  await again(e, ["d2", "completed", {}, at(21)], {ok: false, reason: "gone"});

  // العودة: «وصلتُ البابَ» مرّتَين.
  const b = env({"orders/o1": {...ORDER, status: "completed"}, ...STAFF});
  await transport.requestLeg(b.db, "o1", "return", false, b.deps());
  for (const action of ["accept", "driving", "arrived"]) await b.act("d1", action, {}, NOW, "o1_return_1");
  await again(b, ["d1", "arrived", {}, at(1), "o1_return_1"], {ok: true, status: "arrived"});
  await again(b, ["d1", "driving", {}, at(1), "o1_return_1"], {ok: true, status: "arrived"});

  // الاعتذارُ مرّتَين: تنبيهٌ واحدٌ للإدارة، ورحلةٌ بديلةٌ واحدة.
  const c = await offered();
  await c.act("d1", "accept");
  await c.act("d1", "release");
  await again(c, ["d1", "release"], {ok: true, status: "released"});
  await again(c, ["d2", "release"], {ok: false, reason: "not_yours"});
  assert.strictEqual(c.leg().gen, 2);

  // رحلةٌ أُلغيت عليه ليست «تكراراً ناجحاً» لشيء.
  const d = await offered();
  await d.act("d1", "accept");
  await d.cancelOrder();
  await again(d, ["d1", "accept"], {ok: false, reason: "gone"});
  await again(d, ["d1", "driving"], {ok: false, reason: "gone"});
  await again(d, ["d1", "release"], {ok: false, reason: "gone"});
});

t("(د٧) الموقعُ: أرقامٌ صريحةٌ، ومع فعلِه وحدَه، ولا أكثرَ من مرّةٍ كلَّ عشرِ ثوانٍ", async () => {
  const e = await offered();
  await e.act("d1", "accept", {location: {lat: 1, lng: 1}});
  await e.act("d1", "driving", {location: {lat: 1, lng: 1}});
  assert.strictEqual(e.order().driver_location, undefined, "موقعٌ خُزِّنَ مع فعلٍ غيرِ فعلِه");
  assert.strictEqual(e.order().last_location_update, undefined);
  const before = e.db.log.length;
  for (const location of [undefined, null, {}, {lat: "17", lng: 42}, {lat: 17, lng: null}, {lat: NaN, lng: 42},
    {lat: 17, lng: Infinity}, {lat: 90.1, lng: 42}, {lat: -91, lng: 42}, {lat: 17, lng: 180.5}]) {
    assert.deepStrictEqual(await e.act("d1", "location", {location}, at(1)),
        {ok: false, reason: "bad_location"}, JSON.stringify(location) || "undefined");
  }
  assert.strictEqual(e.db.log.length, before, "موقعٌ مرفوضٌ كتبَ شيئاً");
  assert.strictEqual(e.order().driver_location, undefined, "نقطةٌ غائبةٌ خُزِّنت عندَ (0،0)");

  const sec = (s) => new Date(at(2).getTime() + s * 1000);
  const loc = (lat) => ({location: {lat, lng: 42.65}});
  assert.deepStrictEqual(await e.act("d1", "location", loc(17.11), sec(0)), {ok: true, status: "driving"});
  const stored = e.db.log.length;
  assert.deepStrictEqual(await e.act("d1", "location", loc(17.12), sec(9.999)), {ok: true, status: "driving"});
  assert.strictEqual(e.db.log.length, stored, "موقعٌ كُتِبَ قبلَ مرورِ عشرِ ثوانٍ");
  assert.strictEqual(e.order().driver_location.latitude, 17.11);
  assert.deepStrictEqual(await e.act("d1", "location", loc(17.13), sec(10)), {ok: true, status: "driving"});
  assert.strictEqual(e.order().driver_location.latitude, 17.13);
  assert.strictEqual(e.order().last_location_update.getTime(), sec(10).getTime());
  // أطرافُ المدى مقبولة.
  assert.deepStrictEqual(await e.act("d1", "location", {location: {lat: -90, lng: 180}}, sec(60)),
      {ok: true, status: "driving"});
  assert.strictEqual(e.order().driver_location.longitude, 180);
});

t("(د٨) بياناتُ العميلةِ تُمحى في كتابةِ الإغلاقِ نفسِها: وصولاً وإلغاءً واعتذاراً", async () => {
  const held = async () => {
    const e = await offered();
    await e.act("d1", "accept");
    for (const f of fleet.SCRUB_FIELDS) assert.ok(f in e.ride(), `القبولُ لم يَنسخ ${f}`);
    return e;
  };
  const done = await held();
  await done.act("d1", "driving");
  await done.act("d1", "completed", {}, at(20));
  const cancelled = await held();
  await cancelled.cancelOrder();
  const released = await held();
  await released.act("d1", "release");
  for (const [e, status] of [[done, "completed"], [cancelled, "cancelled"], [released, "cancelled"]]) {
    assert.strictEqual(e.ride().status, status);
    assertScrubbed(e);
    // ما يَبقى هو ما تَحتاجُه الإدارةُ لمعرفةِ مَن قادَ الرحلة.
    assert.strictEqual(e.ride().driver_uid, "d1");
    assert.strictEqual(e.ride().driver_name, "سالم");
    assert.strictEqual(e.ride().driver_phone, "0501");
    assert.ok(e.ride()[`${status}_at`] instanceof Date);
  }
  assert.deepStrictEqual([...fleet.SCRUB_FIELDS].sort(), ["client_name", "client_phone", "dropoff", "pickup"]);
});

t("(د٩) اعتذارٌ سبقَه الانطلاقُ بلحظةٍ لا يُلغي رحلةً جارية، ولا يَسِمُها اعتذاراً لم يَقع", async () => {
  const e = await offered();
  await e.act("d1", "accept");
  e.pushes.length = 0;
  // بينَ قراءةِ الاعتذارِ للرحلةِ ومعاملةِ الحجزِ يَصلُ «انطلقتُ» من الجهازِ نفسِه.
  const race = atTxRead(e.db, "orders/o1", 1, async () => {
    assert.deepStrictEqual(await e.act("d1", "driving"), {ok: true, status: "driving"});
  });
  assert.deepStrictEqual(await e.act("d1", "release"), {ok: false, reason: "wrong_state"});
  assert.ok(race.fired, "التداخلُ لم يَقع");
  const r = e.ride();
  assert.strictEqual(r.status, "driving");
  assert.ok(!("released_by" in r), "وُسِمَت الرحلةُ اعتذاراً لم يَقع");
  assert.strictEqual(r.client_phone, "0555", "مُحيت بياناتُ عميلةِ رحلةٍ جارية");
  assert.strictEqual(e.order().status, "on_the_way");
  assert.strictEqual(e.leg().gen, 1);
  assert.strictEqual(e.leg().state, "driving");
  assert.strictEqual(e.ride("o1_outbound_2"), undefined, "عُرِضت رحلةٌ بديلةٌ لرحلةٍ جارية");
  assert.deepStrictEqual(e.sent("admin_transport_alert"), [], "نُبِّهت الإدارةُ إلى اعتذارٍ لم يَقع");
  // والرحلةُ الجاريةُ ما زالت تُبلِّغُ سائقَها إن أُلغيَ طلبُها بعدَ ذلك.
  await e.cancelOrder();
  assert.deepStrictEqual(e.sent("ride_cancelled").map((x) => x[0]), ["d1"]);
});

t("(د١٠) لا اعتذارَ يَعرِضُ رحلةً لطلبٍ لم يَعُد يَنتظرُها، ولا يُلغي رحلةَ جيلٍ آخر", async () => {
  // أُلغيَ الطلبُ ولم يَبلغ إلغاؤه الرحلةَ بعد: الاعتذارُ لا يَعرِضُ بديلةً لطلبٍ أُلغي.
  const e = await offered();
  await e.act("d1", "accept");
  await e.put("orders/o1", {status: "cancelled"});
  e.pushes.length = 0;
  assert.deepStrictEqual(await e.act("d1", "release"), {ok: false, reason: "wrong_state"});
  assert.strictEqual(e.ride("o1_outbound_2"), undefined, "عُرِضت رحلةٌ لطلبٍ أُلغي");
  assert.deepStrictEqual([e.ride().status, "released_by" in e.ride(), e.leg().gen, e.leg().state],
      ["accepted", false, 1, "accepted"]);
  assert.deepStrictEqual(e.pushes, []);
  // والمكنسةُ تُغلِقُها وتُبلِّغُه بعدَ ذلك.
  assert.deepStrictEqual(await e.sweep(at(1)), {...ZERO, closed: 1});
  assert.deepStrictEqual(e.sent("ride_cancelled").map((x) => x[0]), ["d1"]);

  // الساقُ صارت لرحلةٍ أخرى قَبِلها سائقٌ آخر، ورحلتُه القديمةُ لم تُغلَق بعد:
  // اعتذارُه عن القديمةِ لا يُلغي رحلةَ غيرِه.
  const f = await offered();
  await f.act("d1", "accept");
  await f.db.collection("transport_rides").doc("o1_outbound_2").set({...f.ride(), gen: 2,
    reference: "o1:outbound:2", driver_uid: "d2", driver_name: "علي", driver_phone: "0502"});
  await f.put("orders/o1", {"transport.outbound.gen": 2, "transport.outbound.reference": "o1:outbound:2",
    "transport.outbound.provider_ride_id": "o1_outbound_2"});
  f.pushes.length = 0;
  const before = [f.order(), f.ride("o1_outbound_2")];
  assert.deepStrictEqual(await f.act("d1", "release"), {ok: false, reason: "wrong_state"});
  assert.deepStrictEqual([f.order(), f.ride("o1_outbound_2")], before, "أُلغيت رحلةُ سائقٍ آخر");
  assert.strictEqual(f.ride("o1_outbound_3"), undefined);
  assert.deepStrictEqual(f.pushes, []);

  // والساقُ عندَ الشريكِ بالرقمِ نفسِه (احتياط: الجيلُ لا يَتكرّرُ بينَ مزوّدَين): لا يُمَسُّ ما عندَه.
  const q = partner();
  const h = await offered({partner: q});
  await h.act("d1", "accept");
  await h.put("orders/o1", {"transport.outbound.provider": "mowasalat",
    "transport.outbound.provider_ride_id": "m9"});
  h.pushes.length = 0;
  const kept = h.order();
  assert.deepStrictEqual(await h.act("d1", "release"), {ok: false, reason: "wrong_state"});
  assert.deepStrictEqual(h.order(), kept, "مُسَّت رحلةُ الشريك");
  assert.deepStrictEqual(q.calls, []);
  assert.strictEqual(h.ride("o1_outbound_2"), undefined);
  assert.deepStrictEqual(h.pushes, []);
});

// ═══ (هـ) المكنسة ═══

const rideOf = (status, more) => ({order_id: "o1", leg: "outbound", gen: 1, order_code: "A-1",
  status, pickup_at: at(PICKUP), offered_at: NOW, driver_uid: null, ...more});
const heldRide = (status, more) => rideOf(status, {driver_uid: "d1", driver_name: "سالم",
  driver_phone: "0501", accepted_at: NOW, ...more});
const orderOf = (legState, more, legMore) => ({...ORDER, ...more,
  transport: {outbound: {state: legState, gen: 1, provider: "fleet", ...legMore}}});
const ctxOf = (min, more) => ({nowMs: at(min).getTime(), cfg: CFG, driverActive: true,
  canHandOver: false, canReRequest: false, ...more});
// الحكمُ مختصَراً: ما يُفعَل، وبأيِّ حالةٍ تُغلَقُ الرحلةُ وساقُها، ومَن يُبلَّغ.
const brief = (v) => ({act: v.act, ...(v.close ? {close: v.close} : {}), ...(v.leg ? {leg: v.leg.state} : {}),
  ...(v.tellDriver ? {tell: true} : {}), ...(v.flags ? {flags: Object.keys(v.flags)} : {}),
  ...(v.alert ? {title: v.alert.title} : {})});

t("(هـ٠) جدولُ الأحكام: كلُّ صفٍّ عندَ حدِّه وعندَ ما قبلَه", () => {
  const NONE = {act: "none"};
  const GONE = {act: "close", close: "cancelled"};
  const told = (v) => ({...v, tell: true});
  const UNNEEDED = {act: "close", close: "cancelled", leg: "cancelled"};
  const flag = (name, title) => ({act: "flag", flags: [name], title});
  const UNTAKEN = flag("alerted", "رحلة لم يقبلها أي سائق ⏳");
  const LATE = flag("late_alerted", "سائق تأخّر عن الانطلاق ⏰");
  const STUCK = flag("stuck_alerted", "رحلة جارية طالت ⏳");
  const foreign = {gen: 2, provider: "mowasalat"};
  const moving = (more) => heldRide("driving", {driving_at: NOW, ...more});
  const onTheWay = (more) => orderOf("driving", {status: "on_the_way", ...more});
  const back = {...ORDER, status: "completed", transport: {return: {state: "arrived", gen: 1, provider: "fleet"}}};
  const atDoor = heldRide("arrived", {leg: "return", pickup_at: at(290), arrived_at: at(300)});
  const SLOW = {...CFG, ownAcceptMinutes: 30};
  const rows = [
    // الطلبُ حُذِف: لا ساقَ تُحدَّث، والسائقُ إن وُجِدَ يُبلَّغ.
    ["طلبٌ محذوف", rideOf("offered"), null, ctxOf(1), GONE],
    ["طلبٌ محذوفٌ ولرحلتِه سائق", heldRide("accepted"), null, ctxOf(1), told(GONE)],
    // الساقُ لم تَعُد لهذه الرحلة.
    ["ساقٌ بجيلٍ آخر", rideOf("offered"), orderOf("requested", null, foreign), ctxOf(1), GONE],
    ["جيلٌ أحدثُ عندَ سائقينا أنفسِهم", rideOf("offered"), orderOf("requested", null, {gen: 2}), ctxOf(1), GONE],
    ["الجيلُ نفسُه عندَ مزوّدٍ آخر", heldRide("accepted"), orderOf("accepted", null, {provider: "mowasalat"}),
      ctxOf(1), told(GONE)],
    ["طلبٌ بلا نقل", rideOf("offered"), {...ORDER}, ctxOf(1), GONE],
    ["حجزٌ بديلٌ عمرُه دقيقة ⇒ يُمهَل", rideOf("offered"),
      orderOf("requesting", null, {...foreign, requested_at: at(9)}), ctxOf(10), NONE],
    ["حجزٌ بديلٌ عمرُه دقيقتان تماماً ⇒ انتهت مهلتُه", rideOf("offered"),
      orderOf("requesting", null, {...foreign, requested_at: at(8)}), ctxOf(10), GONE],
    ["حجزٌ بديلٌ بلا وقت", rideOf("offered"), orderOf("requesting", null, foreign), ctxOf(10), GONE],
    // الساقُ انتهت قبلَ رحلتِها.
    ["ساقٌ اكتملت", moving(), orderOf("completed"), ctxOf(30), {act: "close", close: "completed"}],
    ["ساقٌ أُلغيت", heldRide("accepted"), orderOf("cancelled"), ctxOf(30), told(GONE)],
    ["ساقٌ فشلت", rideOf("offered"), orderOf("failed"), ctxOf(30), GONE],
    // الطلبُ نفسُه تَحرّك.
    ["طلبٌ عادَ إلى الانتظار ⇒ لا شيء", rideOf("offered"), orderOf("requested", {status: "pending"}), ctxOf(30), NONE],
    ["طلبٌ أُلغي", rideOf("offered"), orderOf("requested", {status: "cancelled"}), ctxOf(1), UNNEEDED],
    ["طلبٌ أُلغي ولرحلتِه سائق", heldRide("accepted"), orderOf("accepted", {status: "cancelled"}), ctxOf(1),
      told(UNNEEDED)],
    ["طلبٌ نُزِعت عاملتُه", rideOf("offered"), orderOf("requested", {driver_id: null}), ctxOf(1), UNNEEDED],
    ["بدأت الخدمةُ والرحلةُ جارية ⇒ اكتملت", moving(), orderOf("driving", {status: "in_progress"}), ctxOf(30),
      {act: "close", close: "completed", leg: "completed"}],
    ["بدأت الخدمةُ ولم يَنطلق سائقُها", heldRide("accepted"), orderOf("accepted", {status: "in_progress"}),
      ctxOf(30), told(UNNEEDED)],
    ["اكتملَ الطلبُ والعرضُ بلا سائق", rideOf("offered"), orderOf("requested", {status: "completed"}), ctxOf(30),
      UNNEEDED],
    // يومٌ كاملٌ بعدَ الموعد.
    ["يومٌ كاملٌ تماماً ⇒ ما زالت «طالت»", moving(), onTheWay(), ctxOf(PICKUP + 1440), STUCK],
    ["يومٌ ودقيقة ⇒ تُغلَق", moving(), onTheWay(), ctxOf(PICKUP + 1441),
      {act: "close", close: "cancelled", leg: "failed", title: "أُغلقت رحلة عالقة ⚠️"}],
    // الرحلةُ وساقُها على حالَين مختلفتَين: كتابةٌ في الطريق، لا حكم.
    ["عرضٌ وساقُه مقبولة", rideOf("offered"), orderOf("accepted"), ctxOf(100), NONE],
    ["مقبولةٌ وساقُها مطلوبة", heldRide("accepted"), orderOf("requested"), ctxOf(100), NONE],
    // عرضٌ لم يُقبَل.
    ["عرضٌ قبلَ المهلةِ بدقيقة", rideOf("offered"), orderOf("requested"), ctxOf(9, {canHandOver: true}), NONE],
    ["عرضٌ عندَ المهلةِ وللمؤسسةِ شريك", rideOf("offered"), orderOf("requested"), ctxOf(10, {canHandOver: true}),
      {act: "handover"}],
    ["المهلةُ من الإعدادات: قبلَها", rideOf("offered"), orderOf("requested"),
      ctxOf(29, {canHandOver: true, cfg: SLOW}), NONE],
    ["المهلةُ من الإعدادات: عندَها", rideOf("offered"), orderOf("requested"),
      ctxOf(30, {canHandOver: true, cfg: SLOW}), {act: "handover"}],
    ["المهلةُ من وقتِ العرضِ لا من الطلب", rideOf("offered", {offered_at: at(5)}), orderOf("requested"),
      ctxOf(14, {canHandOver: true}), NONE],
    ["عرضٌ عندَ المهلةِ بلا شريك", rideOf("offered"), orderOf("requested"), ctxOf(10), UNTAKEN],
    ["عرضٌ ما زالت ساقُه تُحجَز", rideOf("offered"), orderOf("requesting"), ctxOf(10), UNTAKEN],
    ["تحويلٌ رُفِضَ نهائيّاً ⇒ لا يُعاد", rideOf("offered", {handover_failed: true}), orderOf("requested"),
      ctxOf(10, {canHandOver: true}), UNTAKEN],
    ["ونُبِّهَ عنه ⇒ لا شيء", rideOf("offered", {handover_failed: true, alerted: true}), orderOf("requested"),
      ctxOf(10, {canHandOver: true}), NONE],
    ["نُبِّهَ عنه بلا شريك ⇒ لا شيء", rideOf("offered", {alerted: true}), orderOf("requested"), ctxOf(60), NONE],
    ["ستُّ ساعاتٍ تماماً ⇒ ما زال معروضاً", rideOf("offered"), orderOf("requested"), ctxOf(PICKUP + 360), UNTAKEN],
    ["ستُّ ساعاتٍ ودقيقة ⇒ فشلت", rideOf("offered"), orderOf("requested"), ctxOf(PICKUP + 361, {canHandOver: true}),
      {act: "close", close: "cancelled", leg: "failed", title: "انتهت رحلة بلا سائق ⚠️"}],
    // قُبِلت ولم تَنطلق.
    ["مقبولةٌ قبلَ موعدِها", heldRide("accepted"), orderOf("accepted"), ctxOf(PICKUP - 1), NONE],
    ["تأخّرَ ١٤ دقيقة", heldRide("accepted"), orderOf("accepted"), ctxOf(PICKUP + 14), NONE],
    ["تأخّرَ ربعَ ساعة", heldRide("accepted"), orderOf("accepted"), ctxOf(PICKUP + 15), LATE],
    ["تأخّرَ ونُبِّهَ عنه", heldRide("accepted", {late_alerted: true}), orderOf("accepted"), ctxOf(PICKUP + 60), NONE],
    ["سائقٌ لم يَعُد نشطاً ⇒ تُعادُ رحلتُه", heldRide("accepted"), orderOf("accepted"),
      ctxOf(1, {driverActive: false, canReRequest: true}), {act: "rerequest"}],
    ["لم يَعُد نشطاً والنقلُ موقوف ⇒ تنبيه", heldRide("accepted"), orderOf("accepted"), ctxOf(1, {driverActive: false}),
      flag("driver_alerted", "سائق موقوف له رحلة ⚠️")],
    ["ونُبِّهَ عنه، قبلَ التأخّر", heldRide("accepted", {driver_alerted: true}), orderOf("accepted"),
      ctxOf(PICKUP + 14, {driverActive: false}), NONE],
    ["ونُبِّهَ عنه، ثمّ تأخّر", heldRide("accepted", {driver_alerted: true}), orderOf("accepted"),
      ctxOf(PICKUP + 15, {driverActive: false}), LATE],
    ["مقبولةٌ فاتَ موعدُها بستِّ ساعاتٍ تماماً", heldRide("accepted", {late_alerted: true}), orderOf("accepted"),
      ctxOf(PICKUP + 360), NONE],
    ["وبدقيقةٍ بعدَها ⇒ فشلت ويُبلَّغُ سائقُها", heldRide("accepted"), orderOf("accepted"),
      ctxOf(PICKUP + 361, {driverActive: false, canReRequest: true}),
      {act: "close", close: "cancelled", leg: "failed", tell: true, title: "انتهت رحلة لم ينطلق سائقها ⚠️"}],
    // جارية.
    ["جاريةٌ في وقتِها", moving(), onTheWay(), ctxOf(100), NONE],
    ["جاريةٌ وسائقُها لم يَعُد نشطاً", moving(), onTheWay(), ctxOf(5, {driverActive: false, canReRequest: true}),
      flag("driver_alerted", "سائق موقوف في رحلة جارية ⚠️")],
    ["ونُبِّهَ عنه ثمّ طالت", moving({driver_alerted: true}), onTheWay(), ctxOf(211, {driverActive: false}), STUCK],
    // «طالت» تُحسَبُ من الأبعدِ: لحظةِ الانطلاقِ أو موعدِ الخدمةِ (الالتقاطُ + المهلة = الدقيقة ١٢٠).
    ["ساعةٌ ونصفٌ بعدَ موعدِ الخدمةِ تماماً", moving(), onTheWay(), ctxOf(210), NONE],
    ["وبدقيقةٍ بعدَها ⇒ طالت", moving(), onTheWay(), ctxOf(211), STUCK],
    ["طالت ونُبِّهَ عنها", moving({stuck_alerted: true}), onTheWay(), ctxOf(400), NONE],
    ["انطلقَ متأخّراً ⇒ تُحسَبُ من انطلاقِه", moving({driving_at: at(150)}), onTheWay(), ctxOf(240), NONE],
    ["وبدقيقةٍ بعدَها", moving({driving_at: at(150)}), onTheWay(), ctxOf(241), STUCK],
    // العودة: «عندَ الباب» حالةٌ جارية، وتُنتظَرُ حتى يَكتملَ الطلب.
    ["العودة: عندَ البابِ في وقتِه", atDoor, back, ctxOf(425), NONE],
    ["العودة: عندَ البابِ وطالَ", atDoor, back, ctxOf(426), STUCK],
    ["العودة: والطلبُ لم يَكتمل ⇒ لا شيء", atDoor, {...back, status: "in_progress"}, ctxOf(426), NONE],
  ];
  for (const [label, ride, order, ctx, want] of rows) {
    assert.deepStrictEqual(brief(fleet.verdictOf(ride, order, ctx)), want, label);
  }
  // والحكمُ لا يَمَسُّ ما أُعطي: دالّةٌ نقيّةٌ تُسأَلُ داخلَ معاملة.
  const [ride, order] = [Object.freeze(rideOf("offered")), Object.freeze(orderOf("requested"))];
  assert.deepStrictEqual(brief(fleet.verdictOf(ride, order, Object.freeze(ctxOf(10)))), UNTAKEN);
});

t("(هـ١) قبلَ المهلةِ لا شيء، وبعدَها تُحوَّلُ إلى الشريكِ ولا يُغلَقُ العرضُ إلّا وقد قامت بديلتُه", async () => {
  let seenAtCreate = null;
  const pc = {};
  const p = partner(pc);
  const e = await offered({partner: p});
  pc.onCreate = () => {
    seenAtCreate = [e.ride().status, e.leg().state];
  };
  e.pushes.length = 0;
  assert.deepStrictEqual(await e.sweep(at(9)), ZERO);
  assert.deepStrictEqual(p.calls, []);
  assert.deepStrictEqual(await e.sweep(at(10)), {...ZERO, handedOver: 1});
  // والشريكُ يُسأَلُ والعرضُ ما زال قائماً: لو رفضَ لبقيت الرحلةُ على سائقينا.
  assert.deepStrictEqual(seenAtCreate, ["offered", "requesting"], "أُغلِقَ عرضُ سائقينا قبلَ أن تَقومَ بديلتُه");
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]]);
  const leg = e.leg();
  assert.deepStrictEqual([leg.provider, leg.gen, leg.state, leg.provider_ride_id], ["mowasalat", 2, "requested", "m1"]);
  assert.strictEqual(e.ride().status, "cancelled");
  assertScrubbed(e);
  assert.deepStrictEqual(e.sent("ride_cancelled"), [], "أُبلِغَ بالإلغاءِ سائقٌ لم يَقبل الرحلة");
  assert.deepStrictEqual(e.sent("admin_transport_alert"), [], "تحويلٌ نجحَ لا يُنبَّهُ عنه");
  assert.deepStrictEqual(await e.act("d1", "accept", {}, at(11)), {ok: false, reason: "gone"});
  assert.deepStrictEqual(await e.sweep(at(15)), ZERO);
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]], "حُوِّلت مرّتَين");

  // النقلُ موقوفٌ من الإعدادات: لا تحويلَ إلى الشريك، والعرضُ يُنبَّهُ عنه مرّةً.
  const q = partner();
  const f = await offered({partner: q});
  f.pushes.length = 0;
  const paused = {cfg: {...CFG, enabled: false}};
  assert.deepStrictEqual(await f.sweep(at(10), paused), {...ZERO, alerted: 1});
  assert.deepStrictEqual(q.calls, [], "حُوِّلت رحلةٌ والنقلُ موقوف");
  assert.deepStrictEqual([f.ride().status, f.ride().alerted, f.leg().gen], ["offered", true, 1]);
  assert.deepStrictEqual(f.pushes.map((x) => x[1]), ["رحلة لم يقبلها أي سائق ⏳"]);
  assert.deepStrictEqual(await f.sweep(at(15), paused), ZERO);
});

t("(هـ٢) رحلةٌ قُبِلت لا تُحوَّل، ولو سبقَ القبولُ — أو الإلغاءُ — معاملةَ التحويلِ بلحظة", async () => {
  /**
   * @param {object} e
   * @param {object} p
   */
  const untouched = (e, p) => {
    assert.deepStrictEqual([e.ride().status, e.ride().driver_uid], ["accepted", "d1"]);
    const leg = e.leg();
    assert.deepStrictEqual([leg.provider, leg.gen, leg.state], ["fleet", 1, "accepted"]);
    assert.deepStrictEqual(p.calls, [], "طُلِبت من الشريكِ رحلةٌ لها سائق");
    assert.deepStrictEqual(e.sent("ride_cancelled"), [], "أُلغيت على سائقٍ قَبِلها");
    assert.deepStrictEqual(e.sent("admin_transport_alert"), []);
  };
  // القبولُ بينَ استعلامِ المكنسةِ وقراءتِها الرحلة: تَحكمُ على ما تَقرؤه لا على ما استعلمت.
  const p1 = partner();
  const a = await offered({partner: p1});
  const first = atTxRead(a.db, RIDE, 1, async () => {
    assert.deepStrictEqual(await a.act("d1", "accept", {}, at(10)), {ok: true, status: "accepted"});
  });
  assert.deepStrictEqual(await a.sweep(at(10)), ZERO);
  assert.ok(first.fired, "التداخلُ لم يَقع");
  untouched(a, p1);

  // القبولُ بينَ الحكمِ والحجز: الحجزُ يُعيدُ السؤالَ داخلَ معاملتِه.
  const p2 = partner();
  const b = await offered({partner: p2});
  const second = atTxRead(b.db, "orders/o1", 2, async () => {
    assert.deepStrictEqual(await b.act("d1", "accept", {}, at(10)), {ok: true, status: "accepted"});
  });
  assert.deepStrictEqual(await b.sweep(at(10)), ZERO);
  assert.ok(second.fired, "التداخلُ لم يَقع");
  untouched(b, p2);

  // والإلغاءُ في اللحظةِ نفسِها: لا تُطلَبُ من الشريكِ رحلةٌ لطلبٍ أُلغي.
  const p3 = partner();
  const c = await offered({partner: p3});
  const third = atTxRead(c.db, "orders/o1", 2, () => c.put("orders/o1", {status: "cancelled"}));
  assert.deepStrictEqual(await c.sweep(at(10)), ZERO);
  assert.ok(third.fired, "التداخلُ لم يَقع");
  assert.deepStrictEqual(p3.calls, [], "طُلِبت من الشريكِ رحلةٌ لطلبٍ أُلغي");
  assert.strictEqual(c.ride().status, "offered");
  assert.deepStrictEqual(await c.sweep(at(15)), {...ZERO, closed: 1});
  assert.deepStrictEqual([c.ride().status, c.leg().state], ["cancelled", "cancelled"]);
  assert.deepStrictEqual(p3.calls, []);
});

t("(هـ٢ب) التحويلُ يُعيدُ السؤالَ داخلَ حجزِه: ساقٌ تغيّرت بينَ الحكمِ والحجزِ لا تُمَسّ", async () => {
  // جيلٌ أحدثُ عندَ سائقينا (إدارةٌ أعادت الطلب)، أو الرقمُ نفسُه عندَ الشريك (احتياط).
  for (const patch of [{"transport.outbound.gen": 2}, {"transport.outbound.provider": "mowasalat"}]) {
    const p = partner();
    const e = await offered({partner: p});
    e.pushes.length = 0;
    const moved = atTxRead(e.db, "orders/o1", 2, () => e.put("orders/o1", patch));
    assert.deepStrictEqual(await e.sweep(at(10)), ZERO, JSON.stringify(patch));
    assert.ok(moved.fired, "التداخلُ لم يَقع");
    assert.deepStrictEqual(p.calls, [], "حُوِّلت ساقٌ ليست لهذه الرحلة");
    assert.deepStrictEqual([e.ride().status, e.leg().state, "gen_seq" in e.leg()], ["offered", "requested", false]);
    assert.deepStrictEqual(e.pushes, []);
  }
});

t("(هـ٣) بلا شريكٍ: تنبيهٌ واحدٌ والعرضُ باقٍ؛ وبعدَ فواتِ الموعدِ بستِّ ساعاتٍ يُغلَقُ وتَفشلُ ساقُه", async () => {
  const e = await offered();
  e.pushes.length = 0;
  assert.deepStrictEqual(await e.sweep(at(9)), ZERO);
  assert.deepStrictEqual(await e.sweep(at(11)), {...ZERO, alerted: 1});
  const [to, title, body, type, data, roles] = e.pushes[0];
  assert.deepStrictEqual([to, title, type], ["ADMIN_BROADCAST", "رحلة لم يقبلها أي سائق ⏳", "admin_transport_alert"]);
  // الموعدُ بتوقيتِ الرياض (١٠:١٥ ص)، لا بتوقيتِ الخادم (٧:١٥).
  assert.ok(body.startsWith("الطلب #A-1: رحلة الذهاب (") && body.includes("السبت") && body.includes("10:15"), body);
  assert.ok(body.endsWith(") ما زالت بلا سائق — كلّم سائقاً أو حوّلها من تفاصيل الطلب."), body);
  assert.deepStrictEqual(data, {orderId: "o1", leg: "outbound"});
  assert.deepStrictEqual(roles, transport.ADMIN_ROLES);
  assert.strictEqual(e.ride().alerted, true);
  assert.deepStrictEqual(await e.sweep(at(16)), ZERO);
  assert.strictEqual(e.pushes.length, 1, "تَكرّرَ التنبيه");
  assert.deepStrictEqual([e.ride().status, e.leg().state], ["offered", "requested"]);
  // ستُّ ساعاتٍ تماماً بعدَ موعدِ الالتقاط: ما زال معروضاً، وبدقيقةٍ بعدَها يُغلَق.
  assert.deepStrictEqual(await e.sweep(at(PICKUP + 360)), ZERO);
  assert.strictEqual(e.ride().status, "offered");
  assert.deepStrictEqual(await e.sweep(at(PICKUP + 361)), {...ZERO, closed: 1});
  assert.strictEqual(e.ride().status, "cancelled");
  assertScrubbed(e);
  assert.deepStrictEqual([e.leg().state, e.leg().error], ["failed", "لم يقبلها أي سائق"]);
  assert.deepStrictEqual(e.leg().last_event_at, at(PICKUP + 361));
  assert.deepStrictEqual(e.pushes.slice(1).map((x) => [x[0], x[1], x[2], x[3]]), [["ADMIN_BROADCAST",
    "انتهت رحلة بلا سائق ⚠️", "الطلب #A-1: لم يقبل أحد رحلة الذهاب وفات موعدها.", "admin_transport_alert"]]);
  assert.deepStrictEqual(await e.act("d1", "accept", {}, at(PICKUP + 362)), {ok: false, reason: "gone"});
});

t("(هـ٤) سائقٌ أُوقِفَ بعدَ القبول ⇒ تُعادُ رحلتُه؛ وسائقٌ لم يَنطلق في وقتِه ⇒ تنبيهٌ واحد", async () => {
  const off = man("علي", "0502", {is_active: false});
  /**
   * @param {object} [o]
   * @return {Promise<object>} رحلةٌ قَبِلها d1 ثمّ أُوقِفَ حسابُه
   */
  const stranded = async (o) => {
    const e = await offered(o);
    await e.act("d1", "accept");
    await e.put("drivers/d1", {is_active: false});
    e.pushes.length = 0;
    return e;
  };
  const alertsOf = (e) => e.sent("admin_transport_alert").map((x) => [x[1], x[2]]);

  const e = await stranded();
  assert.deepStrictEqual(await e.sweep(at(1)), {...ZERO, reoffered: 1});
  assert.strictEqual(e.ride().status, "cancelled");
  assertScrubbed(e);
  assert.deepStrictEqual(e.sent("ride_cancelled").map((x) => [x[0], x[4]]), [["d1", {rideId: "o1_outbound_1"}]]);
  const leg = e.leg();
  assert.deepStrictEqual([leg.provider, leg.gen, leg.state, leg.provider_ride_id, "driver" in leg],
      ["fleet", 2, "requested", "o1_outbound_2", false], "بقي اسمُ السائقِ الموقوفِ على الساق");
  assert.deepStrictEqual([e.ride("o1_outbound_2").status, e.ride("o1_outbound_2").driver_uid], ["offered", null]);
  assert.deepStrictEqual(e.sent("ride_available").map((x) => x[0]), ["d2"], "عُرِضت على الموقوفِ نفسِه");
  assert.deepStrictEqual(alertsOf(e), [["سائق موقوف كان له رحلة ⚠️",
    "الطلب #A-1: أُعيد طلب رحلة الذهاب لأن سائقها لم يعد نشطاً."]]);
  // والبديلةُ في دورتِها التالية عرضٌ كأيِّ عرض.
  assert.deepStrictEqual(await e.sweep(at(5)), ZERO);

  // لا سائقَ نشطاً غيرُه ولا شريك: الساقُ تَفشلُ ويُقالُ ذلك، ولا يُدَّعى أنّها أُعيدت.
  const f = await stranded({seed: {"drivers/d2": off}});
  assert.deepStrictEqual(await f.sweep(at(1)), ZERO);
  assert.strictEqual(f.ride().status, "cancelled");
  assert.deepStrictEqual(f.sent("ride_cancelled").map((x) => x[0]), ["d1"]);
  assert.deepStrictEqual([f.leg().state, f.leg().error], ["failed", "HTTP 0: لا يوجد سائق نشط مسجّل"]);
  assert.deepStrictEqual(alertsOf(f).map((x) => x[0]), ["تعذّر طلب رحلة التوصيل 🚐"]);
  assert.strictEqual(f.ride("o1_outbound_2"), undefined);

  // ولا سائقَ نشطاً وللمؤسسةِ شريك: تَذهبُ إليه.
  const p = partner();
  const g = await stranded({partner: p, seed: {"drivers/d2": off}});
  assert.deepStrictEqual(await g.sweep(at(1)), {...ZERO, reoffered: 1});
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:3"]]);
  assert.deepStrictEqual([g.leg().provider, g.leg().gen, g.leg().state], ["mowasalat", 3, "requested"]);
  assert.deepStrictEqual(alertsOf(g).map((x) => x[0]), ["سائق موقوف كان له رحلة ⚠️"]);

  // النقلُ موقوفٌ من الإعدادات: لا تُعادُ، وتنبيهٌ واحدٌ يَقولُ إنّها لم تُعَد.
  const h = await stranded();
  const paused = {cfg: {...CFG, enabled: false}};
  assert.deepStrictEqual(await h.sweep(at(1), paused), {...ZERO, alerted: 1});
  assert.deepStrictEqual(alertsOf(h), [["سائق موقوف له رحلة ⚠️",
    "الطلب #A-1: سالم قبِل رحلة الذهاب ثم لم يعد حسابه نشطاً، ولم يُعَد طلبها آليّاً — رتّب لها بديلاً."]]);
  assert.deepStrictEqual([h.ride().status, h.ride().driver_alerted, h.leg().gen], ["accepted", true, 1]);
  assert.deepStrictEqual(await h.sweep(at(2), paused), ZERO);
  assert.strictEqual(h.pushes.length, 1, "تَكرّرَ التنبيه");

  // سائقٌ نشطٌ لم يَنطلق: ربعُ ساعةٍ بعدَ موعدِ الالتقاط.
  const l = await offered();
  await l.act("d1", "accept");
  l.pushes.length = 0;
  assert.deepStrictEqual(await l.sweep(at(PICKUP + 14)), ZERO);
  assert.deepStrictEqual(await l.sweep(at(PICKUP + 15)), {...ZERO, alerted: 1});
  assert.deepStrictEqual(alertsOf(l), [["سائق تأخّر عن الانطلاق ⏰",
    "الطلب #A-1: سالم قبِل رحلة الذهاب ولم ينطلق بعد — جواله 0501."]]);
  assert.deepStrictEqual(await l.sweep(at(PICKUP + 20)), ZERO);
  assert.strictEqual(l.pushes.length, 1, "تَكرّرَ التنبيه");
  assert.deepStrictEqual([l.ride().status, l.ride().driver_uid, l.leg().state], ["accepted", "d1", "accepted"]);
});

t("(هـ٤ب) إعادةُ رحلةِ الموقوفِ تُعيدُ السؤالَ داخلَ حجزِها: إدارةٌ حوّلتها أو طلبٌ أُلغيَ قبلَها بلحظة", async () => {
  // الإدارةُ حوّلتها إلى الشريكِ بينَ حكمِ المكنسةِ وحجزِها: لا تُلغى رحلةُ الشريكِ ولا تُعرَضُ ثالثة.
  const p = partner();
  const e = await offered({partner: p});
  await e.act("d1", "accept");
  await e.put("drivers/d1", {is_active: false});
  e.pushes.length = 0;
  const moved = atTxRead(e.db, "orders/o1", 2, async () => {
    const r = await transport.requestLeg(e.db, "o1", "outbound", true,
        {...e.deps(at(1)), provider: p, fallback: null, keepPrevious: true},
        (cur) => !cur || !transport.UNDERWAY_STATES.includes(cur.state));
    assert.strictEqual(r.outcome, "requested");
  });
  assert.deepStrictEqual(await e.sweep(at(1)), ZERO);
  assert.ok(moved.fired, "التداخلُ لم يَقع");
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]], "أُلغيت رحلةُ الشريكِ أو طُلِبت ثانية");
  assert.deepStrictEqual([e.leg().provider, e.leg().gen, e.leg().state, e.leg().provider_ride_id],
      ["mowasalat", 2, "requested", "m1"]);
  assert.strictEqual(e.ride("o1_outbound_2"), undefined);
  assert.strictEqual(e.ride("o1_outbound_3"), undefined, "عُرِضت رحلةٌ على سائقينا والساقُ عندَ الشريك");
  assert.deepStrictEqual(e.sent("admin_transport_alert"), [], "قيلَ إنّها أُعيدت ولم تُعَد");
  // رحلةُ سائقِنا أغلقها التحويلُ نفسُه، وأبلغَه.
  assert.strictEqual(e.ride().status, "cancelled");
  assert.deepStrictEqual(e.sent("ride_cancelled").map((x) => x[0]), ["d1"]);

  // والطلبُ أُلغيَ في اللحظةِ نفسِها: لا تُعرَضُ رحلةٌ لطلبٍ أُلغي.
  const f = await offered();
  await f.act("d1", "accept");
  await f.put("drivers/d1", {is_active: false});
  f.pushes.length = 0;
  const gone = atTxRead(f.db, "orders/o1", 2, () => f.put("orders/o1", {status: "cancelled"}));
  assert.deepStrictEqual(await f.sweep(at(1)), ZERO);
  assert.ok(gone.fired, "التداخلُ لم يَقع");
  assert.strictEqual(f.ride("o1_outbound_2"), undefined, "عُرِضت رحلةٌ لطلبٍ أُلغي");
  assert.deepStrictEqual([f.ride().status, f.leg().gen], ["accepted", 1]);
  assert.deepStrictEqual(f.pushes, []);
  assert.deepStrictEqual(await f.sweep(at(2)), {...ZERO, closed: 1});
  assert.deepStrictEqual([f.ride().status, f.leg().state], ["cancelled", "cancelled"]);
  assert.deepStrictEqual(f.sent("ride_cancelled").map((x) => x[0]), ["d1"]);
});

t("(هـ٥) عرضٌ لا يَنتظرُه طلبُه (حُذِفَ أو تَغيّرَ جيلُه) ⇒ يُغلَقُ وحدَه، وحجزٌ في الطريقِ يُمهَل", async () => {
  const taken = {state: "requested", gen: 2, provider: "mowasalat", reference: "o1:outbound:2", provider_ride_id: "m9"};
  /**
   * @param {object} e
   * @param {Date} now
   * @return {Promise<Array>} مساراتُ ما كتبَته دورةُ المكنسة
   */
  const sweepWrites = async (e, now) => {
    const from = e.db.log.length;
    assert.deepStrictEqual(await e.sweep(now), {...ZERO, closed: 1});
    return e.db.log.slice(from).map(([, p]) => p);
  };

  // الساقُ صارت لرحلةٍ أخرى: يُغلَقُ العرضُ ولا تُمَسُّ الساق.
  const e = await offered();
  await e.put("orders/o1", {"transport.outbound": taken});
  const before = e.order();
  assert.deepStrictEqual(await sweepWrites(e, at(1)), [RIDE]);
  assert.deepStrictEqual(e.order(), before, "مُسَّت ساقٌ ليست لهذه الرحلة");
  assert.strictEqual(e.ride().status, "cancelled");
  assertScrubbed(e);
  assert.deepStrictEqual(e.sent("ride_cancelled"), []);

  // الطلبُ حُذِف: لا يُعادُ إنشاؤه بكتابةِ ساق.
  const f = await offered();
  f.db.drop("orders/o1");
  assert.deepStrictEqual(await sweepWrites(f, at(1)), [RIDE]);
  assert.strictEqual(f.order(), undefined, "أُعيدَ إنشاءُ طلبٍ محذوف");
  assert.strictEqual(f.ride().status, "cancelled");

  // وحُذِفَ ولرحلتِه سائق: يُبلَّغ، وتُمحى بياناتُ العميلةِ من الرحلة.
  const g = await offered();
  await g.act("d1", "accept");
  g.db.drop("orders/o1");
  g.pushes.length = 0;
  assert.deepStrictEqual(await sweepWrites(g, at(1)), [RIDE]);
  assertScrubbed(g);
  assert.deepStrictEqual(g.pushes.map((x) => [x[0], x[3], x[4]]), [["d1", "ride_cancelled", {rideId: "o1_outbound_1"}]]);

  // حجزٌ بديلٌ لم يَبلغ دقيقتَين: قد يَفشلُ فتَعودُ الساقُ إلى هذا العرض، فلا يُغلَقُ قبلَ أن يُعرَف.
  const h = await offered();
  await h.put("orders/o1", {"transport.outbound": {...taken, state: "requesting", provider_ride_id: null,
    requested_at: at(10)}});
  const claimed = h.order();
  assert.deepStrictEqual(await h.sweep(new Date(at(12).getTime() - 1)), ZERO);
  assert.strictEqual(h.ride().status, "offered");
  assert.deepStrictEqual(await sweepWrites(h, at(12)), [RIDE]);
  assert.deepStrictEqual(h.order(), claimed);
  assert.strictEqual(fleet.CLAIM_GRACE_MS, 2 * MIN);
});

t("(هـ٥ب) حجزٌ ماتَ قبلَ أن يُثبِّتَ معرّفَ رحلتِه: التحويلُ يُغلِقُ عرضَه معه لا بعدَه", async () => {
  const p = partner();
  const e = await offered({partner: p});
  // كما يَتركُها حجزٌ انقطعَ بينَ إنشاءِ الرحلةِ وتثبيتِ نتيجتِها.
  await e.put("orders/o1", {"transport.outbound.provider_ride_id": DELETE, "transport.outbound.state": "requesting"});
  assert.strictEqual("provider_ride_id" in e.leg(), false);
  assert.deepStrictEqual(await e.sweep(at(10)), {...ZERO, handedOver: 1});
  assert.deepStrictEqual([e.leg().provider, e.leg().gen, e.leg().provider_ride_id], ["mowasalat", 2, "m1"]);
  assert.strictEqual(e.ride().status, "cancelled", "بقي العرضُ على سائقينا والساقُ عندَ الشريك");
  // وإن رفضَ الشريكُ عادت الساقُ إلى العرضِ ومعها معرّفُه.
  const pc = {create: refusal(503, "الخدمة غير متاحة")};
  const f = await offered({partner: partner(pc)});
  await f.put("orders/o1", {"transport.outbound.provider_ride_id": DELETE, "transport.outbound.state": "requesting"});
  assert.deepStrictEqual(await f.sweep(at(10)), {...ZERO, alerted: 1});
  assert.deepStrictEqual([f.leg().provider, f.leg().gen, f.leg().state, f.leg().provider_ride_id],
      ["fleet", 1, "requesting", "o1_outbound_1"]);
  assert.strictEqual(f.ride().status, "offered");
});

t("(هـ٦) الشريكُ متعثّرٌ (5xx): العرضُ باقٍ والساقُ كما كانت، تنبيهٌ واحدٌ لكلِّ رحلة، ويُعادُ في الدورةِ التالية", async () => {
  const down = () => refusal(503, "الخدمة غير متاحة");
  const pc = {create: down()};
  const p = partner(pc);
  const e = await offered({partner: p});
  e.pushes.length = 0;
  const legBefore = e.leg();
  assert.deepStrictEqual(await e.sweep(at(10)), {...ZERO, alerted: 1});
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]]);
  // الساقُ عادت كما كانت حرفاً، ومعها ما يَمنعُ إعادةَ استعمالِ الجيلِ الذي رُفِض.
  assert.deepStrictEqual(e.leg(), {...legBefore, gen_seq: 2});
  assert.deepStrictEqual([e.ride().status, e.ride().handover_alerted, e.ride().handover_failed, e.ride().alerted],
      ["offered", true, undefined, undefined]);
  assert.deepStrictEqual(e.pushes.map((x) => [x[0], x[1], x[2], x[3], x[4]]), [["ADMIN_BROADCAST",
    "تأخّر تحويل رحلة الذهاب ⏳",
    "الطلب #A-1: تعذّر تحويل الرحلة إلى مواصلات الآن: الخدمة غير متاحة (HTTP 503) — " +
      "ما زالت معروضة على سائقي المؤسسة، وسيُعاد التحويل آليّاً.",
    "admin_transport_alert", {orderId: "o1", leg: "outbound"}]]);
  assert.deepStrictEqual(e.pushes[0][5], transport.ADMIN_ROLES);
  // وسائقٌ ما زال يَستطيعُ قبولَها — لكنّا نُبقيها معروضةً لنَرى الدورةَ التالية.
  assert.deepStrictEqual(await e.sweep(at(15)), ZERO);
  assert.deepStrictEqual(p.calls.slice(1), [["create", "o1:outbound:3"]], "أُعيدَ استعمالُ مرجعٍ رفضَه الشريك");
  assert.strictEqual(e.pushes.length, 1, "تَكرّرَ التنبيهُ عن الرحلةِ نفسِها");
  assert.deepStrictEqual(e.leg(), {...legBefore, gen_seq: 3});
  pc.create = null;
  assert.deepStrictEqual(await e.sweep(at(20)), {...ZERO, handedOver: 1});
  assert.deepStrictEqual([e.leg().provider, e.leg().reference, e.leg().state], ["mowasalat", "o1:outbound:4", "requested"]);
  assert.strictEqual(e.ride().status, "cancelled");
  assert.strictEqual(e.pushes.length, 1);

  // انقطاعُ الشبكةِ (رميٌ) والحدُّ (429) كالتعثّر: يُعادان.
  for (const [create, why] of [[null, "socket hang up"], [refusal(429, "مهلاً"), "مهلاً (HTTP 429)"]]) {
    const qc = {create, onCreate: create ? null : () => {
      throw new Error("socket hang up");
    }};
    const q = await offered({partner: partner(qc)});
    q.pushes.length = 0;
    assert.deepStrictEqual(await q.sweep(at(10)), {...ZERO, alerted: 1}, why);
    assert.strictEqual(q.pushes[0][1], "تأخّر تحويل رحلة الذهاب ⏳", why);
    assert.ok(q.pushes[0][2].includes(`الآن: ${why} — `), q.pushes[0][2]);
    assert.strictEqual(q.ride().handover_failed, undefined, why);
  }

  // رحلتان في دورةٍ واحدة: الشريكُ يُسأَلُ مرّةً، والثانيةُ لا تُترَكُ بلا كلمة.
  const rc = {create: down()};
  const r = partner(rc);
  const two = await offered({partner: r, seed: {"orders/o2": {...ORDER, code: "A-2"}}});
  assert.strictEqual((await transport.requestLeg(two.db, "o2", "outbound", false, two.deps())).outcome, "requested");
  two.pushes.length = 0;
  assert.deepStrictEqual(await two.sweep(at(10)), {...ZERO, alerted: 2});
  assert.deepStrictEqual(r.calls, [["create", "o1:outbound:2"]], "سُئِلَ شريكٌ متعثّرٌ مرّتَين في دورةٍ واحدة");
  assert.deepStrictEqual(two.pushes.map((x) => [x[1], x[2], x[4]]), [
    ["تأخّر تحويل رحلة الذهاب ⏳", "الطلب #A-1: تعذّر تحويل الرحلة إلى مواصلات الآن: الخدمة غير متاحة (HTTP 503) — " +
      "ما زالت معروضة على سائقي المؤسسة، وسيُعاد التحويل آليّاً.", {orderId: "o1", leg: "outbound"}],
    ["تأخّر تحويل رحلة الذهاب ⏳", "الطلب #A-2: تعذّر تحويل الرحلة إلى مواصلات الآن: الخدمة متعثّرة مؤقّتاً — " +
      "ما زالت معروضة على سائقي المؤسسة، وسيُعاد التحويل آليّاً.", {orderId: "o2", leg: "outbound"}]]);
  assert.deepStrictEqual([two.ride("o2_outbound_1").status, two.ride("o2_outbound_1").handover_alerted,
    two.leg("outbound", "o2").gen], ["offered", true, 1], "رحلةٌ لم يُسأَل عنها الشريكُ تَغيّرت ساقُها");
  // الدورةُ التالية والشريكُ ما زال متعثّراً: لا تنبيهَ ثانياً لأيٍّ منهما.
  assert.deepStrictEqual(await two.sweep(at(15)), ZERO);
  assert.strictEqual(two.pushes.length, 2);
  rc.create = null;
  r.calls.length = 0;
  assert.deepStrictEqual(await two.sweep(at(20)), {...ZERO, handedOver: 2});
  assert.deepStrictEqual(r.calls, [["create", "o1:outbound:4"], ["create", "o2:outbound:2"]]);
  assert.deepStrictEqual([two.ride().status, two.ride("o2_outbound_1").status], ["cancelled", "cancelled"]);
});

t("(هـ٧) الشريكُ رفضَ الطلبَ نفسَه (4xx): العرضُ باقٍ ولا يُعادُ التحويل، وتُنبَّهُ الإدارةُ مرّةً لتَتصرّف", async () => {
  const no = () => refusal(422, "العنوان خارج النطاق");
  const pc = {create: no()};
  const p = partner(pc);
  const e = await offered({partner: p});
  e.pushes.length = 0;
  const legBefore = e.leg();
  assert.deepStrictEqual(await e.sweep(at(10)), {...ZERO, alerted: 1});
  assert.deepStrictEqual(e.leg(), {...legBefore, gen_seq: 2});
  assert.deepStrictEqual([e.ride().status, e.ride().handover_failed, e.ride().alerted, e.ride().handover_alerted],
      ["offered", true, true, undefined]);
  assert.deepStrictEqual(e.pushes.map((x) => [x[0], x[1], x[2], x[3], x[4]]), [["ADMIN_BROADCAST",
    "تعذّر تحويل رحلة الذهاب ⚠️",
    "الطلب #A-1: تعذّر تحويل الرحلة إلى مواصلات: العنوان خارج النطاق (HTTP 422) — " +
      "ما زالت معروضة على سائقي المؤسسة، ولن يُعاد التحويل آليّاً.",
    "admin_transport_alert", {orderId: "o1", leg: "outbound"}]]);
  // ولو عادَ الشريكُ يَقبل: رفضُه كان للطلبِ لا لحالِه، فلا يُسأَلُ ثانيةً من تلقاءِ المكنسة.
  pc.create = null;
  assert.deepStrictEqual(await e.sweep(at(15)), ZERO);
  assert.deepStrictEqual(await e.sweep(at(60)), ZERO);
  assert.deepStrictEqual(p.calls, [["create", "o1:outbound:2"]], "أُعيدَ تحويلٌ رُفِضَ نهائيّاً");
  assert.strictEqual(e.pushes.length, 1, "تَكرّرَ التنبيه");
  // والساقُ التي أُعيدت صالحة: سائقٌ يَقبلُها بعدَ الرفض.
  assert.deepStrictEqual(await e.act("d1", "accept", {}, at(61)), {ok: true, status: "accepted"});
  assert.deepStrictEqual([e.leg().provider, e.leg().gen, e.leg().state, e.leg().driver.name], ["fleet", 1, "accepted", "سالم"]);

  // سائقٌ قبِلَها بينَ إعادةِ الساقِ وتعليمِ الرحلة: لا يُنبَّهُ عن عرضٍ أخذَه سائق، ولا تُعلَّمُ رحلتُه.
  const k = await offered({partner: partner({create: no()})});
  k.pushes.length = 0;
  const took = atTxRead(k.db, RIDE, 2, async () => {
    assert.deepStrictEqual(await k.act("d2", "accept", {}, at(10)), {ok: true, status: "accepted"});
  });
  assert.deepStrictEqual(await k.sweep(at(10)), ZERO);
  assert.ok(took.fired, "التداخلُ لم يَقع");
  assert.deepStrictEqual([k.ride().status, k.ride().driver_uid, k.ride().handover_failed, k.ride().alerted],
      ["accepted", "d2", undefined, undefined]);
  assert.deepStrictEqual(k.sent("admin_transport_alert"), [], "نُبِّهَ عن عرضٍ أخذَه سائق");

  // الرفضُ النهائيُّ لا يُوقِفُ الدورة: الرحلةُ التاليةُ تُحوَّل.
  const rc = {};
  rc.onCreate = (r) => {
    rc.create = r.reference.startsWith("o1:") ? no() : null;
  };
  const r = partner(rc);
  const two = await offered({partner: r, seed: {"orders/o2": {...ORDER, code: "A-2"}}});
  assert.strictEqual((await transport.requestLeg(two.db, "o2", "outbound", false, two.deps())).outcome, "requested");
  two.pushes.length = 0;
  assert.deepStrictEqual(await two.sweep(at(10)), {...ZERO, handedOver: 1, alerted: 1});
  assert.deepStrictEqual(r.calls, [["create", "o1:outbound:2"], ["create", "o2:outbound:2"]]);
  assert.deepStrictEqual([two.ride().status, two.ride("o2_outbound_1").status], ["offered", "cancelled"]);
  assert.deepStrictEqual(two.pushes.map((x) => x[4]), [{orderId: "o1", leg: "outbound"}]);

  // طلبٌ فقدَ موقعَه: لا يُسأَلُ الشريكُ أصلاً، والسببُ يُقالُ كما هو.
  const q = partner();
  const lost = await offered({partner: q});
  await lost.put("orders/o1", {location: null});
  lost.pushes.length = 0;
  assert.deepStrictEqual(await lost.sweep(at(10)), {...ZERO, alerted: 1});
  assert.deepStrictEqual(q.calls, []);
  assert.deepStrictEqual(lost.pushes.map((x) => [x[1], x[2]]), [["تعذّر تحويل رحلة الذهاب ⚠️",
    "الطلب #A-1: تعذّر تحويل الرحلة إلى مواصلات: الطلب بلا موقع — " +
      "ما زالت معروضة على سائقي المؤسسة، ولن يُعاد التحويل آليّاً."]]);
  assert.deepStrictEqual([lost.ride().status, lost.ride().handover_failed, lost.leg().gen, lost.leg().state],
      ["offered", true, 1, "requested"]);

  // وشريكٌ غيرُ مواصلات يُسمّى باسمِه.
  const sim = {...partner({create: no()}), name: "simulator", label: "المحاكي"};
  const s = await offered({partner: sim});
  s.pushes.length = 0;
  assert.deepStrictEqual(await s.sweep(at(10)), {...ZERO, alerted: 1});
  assert.ok(s.pushes[0][2].startsWith("الطلب #A-1: تعذّر تحويل الرحلة إلى «المحاكي»: "), s.pushes[0][2]);
});

t("(هـ٨) رحلةٌ جاريةٌ تُراقَب: سائقٌ أُوقِفَ أثناءَها، ورحلةٌ طالت، ورحلةٌ مضى على موعدِها يوم", async () => {
  /** @return {Promise<object>} رحلةٌ انطلقَ بها d1 */
  const started = async () => {
    const e = await offered();
    await e.act("d1", "accept");
    assert.deepStrictEqual(await e.act("d1", "driving"), {ok: true, status: "driving"});
    e.pushes.length = 0;
    return e;
  };
  const alertsOf = (e) => e.sent("admin_transport_alert").map((x) => [x[1], x[2]]);

  // أُوقِفَ والعاملةُ في سيارتِه: لا تُعادُ رحلتُه ولا تُلغى — تُنبَّهُ الإدارةُ مرّةً لتَتّصلَ به.
  const e = await started();
  await e.put("drivers/d1", {is_suspended: true});
  assert.deepStrictEqual(await e.sweep(at(5)), {...ZERO, alerted: 1});
  assert.deepStrictEqual(alertsOf(e), [["سائق موقوف في رحلة جارية ⚠️",
    "الطلب #A-1: سالم في رحلة الذهاب وحسابه لم يعد نشطاً فلن يستطيع إنهاءها من التطبيق — " +
      "اتصل به (0501) وحدّث حالة الطلب من تفاصيله."]]);
  assert.deepStrictEqual(await e.sweep(at(10)), ZERO);
  assert.strictEqual(e.pushes.length, 1, "تَكرّرَ التنبيه");
  assert.deepStrictEqual([e.ride().status, e.ride().driver_uid, e.ride().client_name, e.leg().state, e.leg().gen],
      ["driving", "d1", "نورة", "driving", 1]);
  assert.strictEqual(e.ride("o1_outbound_2"), undefined, "عُرِضت بديلةٌ لرحلةٍ جارية");
  // وما يَقولُه التنبيهُ صحيح: الموقوفُ لا يُنهيها من التطبيق.
  assert.deepStrictEqual(await e.act("d1", "completed", {}, at(11)), {ok: false, reason: "not_driver"});

  // سائقٌ نشطٌ ورحلتُه طالت: ساعةٌ ونصفٌ بعدَ موعدِ الخدمة (الدقيقة ١٢٠).
  const f = await started();
  assert.deepStrictEqual(await f.sweep(at(210)), ZERO);
  assert.deepStrictEqual(await f.sweep(at(211)), {...ZERO, alerted: 1});
  assert.deepStrictEqual(alertsOf(f), [["رحلة جارية طالت ⏳",
    "الطلب #A-1: رحلة الذهاب مع سالم لم تكتمل وقد جاوزت وقتها بأكثر من ساعة ونصف — " +
      "اتصل به (0501) وحدّث حالة الطلب من تفاصيله إن لزم."]]);
  assert.deepStrictEqual(await f.sweep(at(215)), ZERO);
  assert.strictEqual(f.ride().status, "driving");
  // يومٌ كاملٌ بعدَ موعدِ الالتقاط: تُغلَقُ وتَفشلُ ساقُها، فلا تَبقى «جاريةً» إلى الأبد.
  f.pushes.length = 0;
  assert.deepStrictEqual(await f.sweep(at(PICKUP + 1440)), ZERO);
  assert.deepStrictEqual(await f.sweep(at(PICKUP + 1441)), {...ZERO, closed: 1});
  assert.deepStrictEqual([f.ride().status, f.leg().state, f.leg().error],
      ["cancelled", "failed", "مضى على موعدها يوم كامل ولم تكتمل"]);
  assertScrubbed(f);
  assert.deepStrictEqual(f.pushes.map((x) => [x[0], x[1], x[2], x[3]]), [["ADMIN_BROADCAST", "أُغلقت رحلة عالقة ⚠️",
    "الطلب #A-1: رحلة الذهاب مضى على موعدها يوم كامل ولم تكتمل فأُغلقت — راجع الطلب.", "admin_transport_alert"]]);

  // وسائقٌ أنهاها في وقتِها: لا شيءَ للمكنسةِ فيها.
  const g = await started();
  assert.deepStrictEqual(await g.act("d1", "completed", {}, at(40)), {ok: true, status: "completed"});
  g.pushes.length = 0;
  assert.deepStrictEqual(await g.sweep(at(300)), ZERO);
  assert.deepStrictEqual(g.pushes, []);

  // وأنهاها بينَ استعلامِ المكنسةِ وحكمِها: رحلةٌ انتهت لا تُحاكَم، ولا يُعادُ ختمُ وقتِ إنهائها.
  const h = await started();
  const done = atTxRead(h.db, RIDE, 1, async () => {
    assert.deepStrictEqual(await h.act("d1", "completed", {}, at(40)), {ok: true, status: "completed"});
  });
  assert.deepStrictEqual(await h.sweep(at(41)), ZERO);
  assert.ok(done.fired, "التداخلُ لم يَقع");
  assert.deepStrictEqual([h.ride().status, h.ride().completed_at], ["completed", at(40)]);
});

t("(هـ٩) الطلبُ تَحرّكَ ورحلتُه واقفة: تُغلَقُ بما آلَ إليه، ويُبلَّغُ سائقُها، وتُمحى بياناتُ العميلة", async () => {
  /** @return {Promise<object>} رحلةٌ قَبِلها d1 */
  const held = async () => {
    const e = await offered();
    await e.act("d1", "accept");
    e.pushes.length = 0;
    return e;
  };
  const told = [["d1", "أُلغيت رحلتك ⚠️", "رحلة الذهاب لطلب #A-1 أُلغيت أو تغيّر موعدها.", "ride_cancelled",
    {rideId: "o1_outbound_1"}]];

  // أُلغيَ الطلبُ ولم يَعمل مُشغِّلُ التغيير (أو فشل): المكنسةُ شبكتُه.
  const e = await held();
  await e.put("orders/o1", {status: "cancelled"});
  assert.deepStrictEqual(await e.sweep(at(1)), {...ZERO, closed: 1});
  assert.deepStrictEqual([e.ride().status, e.leg().state, e.leg().last_event_at], ["cancelled", "cancelled", at(1)]);
  assertScrubbed(e);
  assert.deepStrictEqual(e.pushes.map((x) => x.slice(0, 5)), told);
  assert.deepStrictEqual(await e.sweep(at(2)), ZERO);

  // بدأت الخدمةُ والسائقُ في الطريق: أوصلَها ولم يَضغط — الرحلةُ اكتملت، لا أُلغيت.
  const f = await held();
  await f.act("d1", "driving");
  f.pushes.length = 0;
  await f.put("orders/o1", {status: "in_progress"});
  assert.deepStrictEqual(await f.sweep(at(30)), {...ZERO, closed: 1});
  assert.deepStrictEqual([f.ride().status, f.ride().completed_at, f.leg().state], ["completed", at(30), "completed"]);
  assertScrubbed(f);
  assert.deepStrictEqual(f.pushes, [], "أُبلِغَ سائقٌ بإلغاءِ رحلةٍ أتمَّها");

  // بدأت الخدمةُ ولم يَنطلق سائقُها أصلاً: وصلت بغيرِه، فتُلغى عليه.
  const g = await held();
  await g.put("orders/o1", {status: "in_progress"});
  assert.deepStrictEqual(await g.sweep(at(30)), {...ZERO, closed: 1});
  assert.deepStrictEqual([g.ride().status, g.leg().state], ["cancelled", "cancelled"]);
  assertScrubbed(g);
  assert.deepStrictEqual(g.pushes.map((x) => x.slice(0, 5)), told);

  // قَبِلَ ولم يَنطلق حتى فاتَ الموعدُ بستِّ ساعات: تَفشلُ الساقُ ويُسمّى للإدارة.
  const h = await held();
  assert.deepStrictEqual(await h.sweep(at(PICKUP + 361)), {...ZERO, closed: 1});
  assert.deepStrictEqual([h.ride().status, h.leg().state, h.leg().error], ["cancelled", "failed", "لم ينطلق السائق"]);
  assertScrubbed(h);
  assert.deepStrictEqual(h.pushes.map((x) => x.slice(0, 4)), [told[0].slice(0, 4), ["ADMIN_BROADCAST",
    "انتهت رحلة لم ينطلق سائقها ⚠️", "الطلب #A-1: سالم قبِل رحلة الذهاب ولم ينطلق وفات موعدها — جواله 0501.",
    "admin_transport_alert"]]);
});

// ═══ (و) سباقُ القبولِ مع كتابةِ الإنشاء ═══

t("(و١) سائقٌ قَبِلَ قبلَ أن تُثبَّتَ نتيجةُ الإنشاء ⇒ لا رجوعَ إلى requested", async () => {
  const e = env({"orders/o1": ORDER, ...STAFF});
  const d = e.deps();
  const real = d.provider.api.createRide;
  d.provider.api.createRide = async (c, r) => {
    const res = await real(c, r);
    assert.deepStrictEqual(await e.act("d1", "accept"), {ok: true, status: "accepted"});
    return res;
  };
  assert.strictEqual((await transport.requestLeg(e.db, "o1", "outbound", false, d)).outcome, "requested");
  assert.deepStrictEqual([e.leg().state, e.leg().driver.name, e.leg().provider_ride_id],
      ["accepted", "سالم", "o1_outbound_1"]);
  assert.deepStrictEqual([e.ride().status, e.ride().driver_uid], ["accepted", "d1"]);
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
  const before = [e.order(), e.ride()];
  const r = await transport.applyRideEvent(e.db, {reference: "o1:outbound:1", rideId: "o1_outbound_1",
    status: "driving"}, {...e.deps(), providerName: "mowasalat"});
  assert.deepStrictEqual(r, {applied: false, reason: "provider_mismatch"});
  assert.deepStrictEqual([e.order(), e.ride()], before);
});

// ═══ (ز) المصدر ═══

t("(و٤) إلغاءُ المزوّدِ نفسُه: لا يَقلبُ رحلةً انتهت، ولا يَنسبُ الاعتذارَ لغيرِ صاحبِ الرحلة", async () => {
  // إلغاءٌ متأخّرٌ (السائقُ أنهاها قبلَه بلحظة): تَبقى `completed` ولا يُبلَّغ.
  const e = await offered();
  await e.act("d1", "accept");
  await e.act("d1", "driving");
  assert.deepStrictEqual(await e.act("d1", "completed", {}, at(30)), {ok: true, status: "completed"});
  e.pushes.length = 0;
  const done = e.ride();
  await e.deps(at(31)).provider.api.cancelRide(CFG, "o1_outbound_1");
  assert.deepStrictEqual(e.ride(), done, "إلغاءٌ متأخّرٌ قلبَ رحلةً انتهت");
  assert.deepStrictEqual(e.pushes, []);
  // و«وصلتُ البابَ» ليست من أفعالِ الذهاب: لا تُجابُ كأنّها تكرارٌ لما تمّ.
  assert.deepStrictEqual(await e.act("d1", "arrived", {}, at(32)), {ok: false, reason: "gone"});

  // اعتذارٌ باسمِ سائقٍ والرحلةُ في يدِ غيرِه (احتياط): تُلغى بلا `released_by`، ويُبلَّغُ صاحبُها.
  const f = await offered();
  await f.act("d2", "accept");
  f.pushes.length = 0;
  await fleet.fleetProvider(f.db, {...f.deps(), releasedBy: {rideId: "o1_outbound_1", uid: "d1"}})
      .api.cancelRide(CFG, "o1_outbound_1");
  assert.deepStrictEqual([f.ride().status, "released_by" in f.ride()], ["cancelled", false]);
  assert.deepStrictEqual(f.sent("ride_cancelled").map((x) => x[0]), ["d2"]);
});

t("(ز) المصدر: المكنسةُ والنداءان موصولةٌ بما اختُبِرَ هنا، والمجموعةُ لا يَكتبُها عميل", () => {
  const raw = fs.readFileSync(path.join(__dirname, "../index.js"), "utf8");
  // أسطرُ التعليقِ تُحذَف: سطرٌ يَشرحُ التوصيلَ ليس توصيلاً.
  const code = raw.split("\n").filter((l) => !/^\s*(\/\/|\/\*|\*)/.test(l)).join("\n");
  const wired = {
    "الاعتمادياتُ تَحملُ سائقينا والشريكَ معاً": ["fleet.fleetProvider(db, {queuePush, now})",
      "transport.resolveProviders(cfg, {apiKey}, own)"],
    "المكنسةُ: رحلاتُنا ثمّ ما لم يُقبَل ثمّ الإكمالُ الآليّ": ["fleet.sweepRides(db, await _transportDeps(db))",
      "transport.sweepUnacceptedRides(", "transport.sweepAutoComplete("],
    "نداءُ السائق: الهويّةُ من الجلسة، والرفضُ بنصِّه، والنجاحُ بحالتِه": ["!fleet.ACTIONS.includes(action)",
      "fleet.updateRide(db,", "uid: request.auth.uid, rideId, action, location", "fleet.REFUSALS[r.reason]",
      "return {ok: true, status: r.status};"],
    "الاعتذارُ مرفوضٌ والنقلُ موقوف: لا يُترَكُ الطلبُ بلا رحلة": [
      "action === \"release\" && (!deps.cfg.enabled || !deps.provider)"],
    "تحويلُ الإدارة: الوجهةُ صريحة، ولا سلسلةَ بدائل، والرحلةُ القائمةُ تَبقى حتى تَقومَ بديلتُها": [
      "if (!deps.cfg.enabled) {", "via === \"fleet\" || via === \"partner\"",
      "deps.provider = via === \"fleet\" ? deps.own : deps.partner;", "deps.fallback = null;",
      "deps.keepPrevious = true;", "if (!deps.provider) {",
      "via === \"fleet\" && !(await fleet.hasActiveDriver(db))", "!transport.UNDERWAY_STATES.includes(cur.state)"],
    "وجوابُه يَقولُ ما جرى فعلاً": ["r.outcome === \"noop\"", "r.outcome === \"kept\"",
      "ok: r.outcome === \"requested\", outcome: r.outcome, gen: r.gen || null"],
    "حدثُ مواصلات يُسمّي مزوّدَه، فلا يَمَسُّ رحلةَ سائقِنا": ["providerName: \"mowasalat\""],
    "حذفُ سائقٍ له رحلةٌ جاريةٌ مرفوض": ["fleet.liveRidesOf(db, driverId)"],
  };
  for (const [why, lines] of Object.entries(wired)) {
    for (const s of lines) assert.ok(code.includes(s), `index.js — ${why}: غابَ «${s}»`);
  }
  const rules = fs.readFileSync(path.join(__dirname, "../../firestore.rules"), "utf8");
  const at = rules.indexOf("match /transport_rides/");
  assert.ok(at > 0, "قواعدُ الرحلات");
  const block = rules.slice(at, rules.indexOf("\n    }", at));
  assert.ok(block.includes("allow write: if false;"), "الرحلاتُ تَكتبُها الدوالُّ وحدَها");
  // القراءةُ لسائقِ نقلٍ نشطٍ في الفرعَين، ولرحلتِه ما دامت بيدِه — والحالاتُ هي `HELD_RIDE` هنا
  // لا قائمةٌ ثالثة. (السلوكُ نفسُه على المُحاكي: `rules.fleet.test.js`.)
  assert.strictEqual(block.split("isActiveTransportDriver()").length - 1, 2, "فرعُ «رحلتي» وفرعُ العروض");
  assert.ok(!block.includes("getUserRole()"), "الهويّةُ من الدالّةِ الواحدة، لا منسوخةً في الفرع");
  const held = /const HELD_RIDE = Object\.freeze\(\[([^\]]*)\]\)/.exec(
      fs.readFileSync(path.join(__dirname, "../fleet.js"), "utf8"))[1].replace(/"/g, "'");
  assert.ok(block.includes(`resource.data.status in [${held}]`), `«رحلتي» في القواعد ليست [${held}]`);
  const helper = rules.slice(rules.indexOf("function isActiveTransportDriver()")).slice(0, 400);
  for (const s of ["getUserRole() == 'driver'", "get('type', '') == 'driver'",
    "get('is_active', true) != false", "get('is_suspended', false) != true"]) {
    assert.ok(helper.includes(s), `سائقُ النقلِ في القواعد: غابَ «${s}»`);
  }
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
