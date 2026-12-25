"use strict";

// سائقو المؤسّسةِ مزوّدَ نقلٍ — نظيرُ «مواصلات» خلفَ الواجهةِ نفسِها
// (`createRide`/`cancelRide`)، والسياسةُ (متى تُطلَبُ رحلةٌ وما يُكتَبُ على
// الطلب) تَبقى في `transport.js` (طلبُ المالكِ 2026-12-25: العملُ بسائقيهم
// **ومع** الشريك معاً).
//
// ═══ الشكل ═══
//
// رحلةٌ = مستندٌ في `transport_rides` بمعرّفِ المرجعِ (`orderId_leg_gen`):
//   offered ← يَراها كلُّ سائقٍ نشط؛ المنطقةُ والموعدُ والعددُ **فقط**.
//   accepted ← لأوّلِ من يَقبل، وعندَها فقط تُنسَخُ إليها بياناتُ العميلة.
//   driving ← arrived (العودةُ وحدَها: عندَ بابِ العميلة) ← completed.
//   cancelled ← أُلغيت أو حُوِّلت أو اعتذرَ سائقُها.
//
// المستندُ يَكتبُه الخادمُ وحدَه (`allow write: if false`)، ولا اسمَ لعاملةٍ
// فيه ولا مبلغَ دفع. وكلُّ حركةٍ تَمرُّ بـ`transport.applyRideEvent` في
// **معاملةٍ واحدة** مع الطلب: سائقان يَقبلان معاً ⇒ واحدٌ يَفوزُ والآخرُ
// يُقالُ له «سبقك سائق آخر».
//
// ═══ العرف ═══
//
// `db` أوّلُ وسيطٍ ولا يُستورَد، و`queuePush` والساعةُ و`GeoPoint` تُحقَن.

const transport = require("./transport");
const {isActiveTransportDriver, TRANSPORT_DRIVER_ROLE} = require("./drivers");

const PROVIDER_NAME = "fleet";
const RIDES = "transport_rides";
const ACTIONS = Object.freeze(["accept", "driving", "arrived", "completed", "release", "location"]);
/** لا «انطلقتُ» قبلَ وقتِ الانطلاقِ بأكثرَ من هذا: ضغطةٌ قبلَ يومٍ تُخبرُ العميلةَ أنّ السيارةَ في الطريق. */
const EARLY_START_MS = 3 * 60 * 60 * 1000;
/** سائقٌ قَبِلَ ولم يَنطلق بعدَ وقتِ الانطلاقِ بهذا ⇒ تنبيهٌ إداريّ. */
const LATE_START_MS = 15 * 60 * 1000;
/** عرضٌ لم يَقبله أحدٌ وفاتَ وقتُه بهذا ⇒ تُغلَقُ الساقُ بفشلٍ صريح. */
const EXPIRE_MS = 6 * 60 * 60 * 1000;

/** الحالةُ التي يَجوزُ منها كلُّ فعلٍ، بحسبِ الساق. */
const FROM = Object.freeze({
  outbound: {driving: ["accepted"], completed: ["driving"], release: ["accepted"], location: ["driving"]},
  return: {driving: ["accepted"], arrived: ["driving"], completed: ["arrived"], release: ["accepted"]},
});

/** رسائلُ الرفضِ للسائق — كلُّ سببٍ له نصٌّ، والمجهولُ يَقعُ على العامّ. */
const REFUSALS = Object.freeze({
  not_driver: "هذا الحساب ليس سائقاً نشطاً",
  not_found: "الرحلة غير موجودة",
  taken: "سبقك سائق آخر إلى هذه الرحلة",
  not_yours: "هذه الرحلة ليست لك",
  gone: "أُلغيت هذه الرحلة أو تغيّر موعدها",
  wrong_state: "حالة الرحلة تغيّرت، حدّث الشاشة",
  too_early: "لا يمكن بدء الرحلة قبل موعدها بأكثر من ثلاث ساعات",
  bad_location: "الموقع غير صالح",
});

/**
 * @param {*} v طابعُ Firestore أو Date
 * @return {number|null}
 */
function msOf(v) {
  if (!v) return null;
  if (typeof v.toMillis === "function") return v.toMillis();
  if (typeof v.getTime === "function") return v.getTime();
  return null;
}

/**
 * @param {string} reference `orderId:leg:gen`
 * @return {string} معرّفُ مستندِ الرحلة
 */
function rideIdOf(reference) {
  return String(reference).replace(/:/g, "_");
}

/**
 * أهليّةُ حسابٍ واحدٍ لقيادةِ رحلات.
 * @param {object} db
 * @param {string} uid
 * @return {Promise<object|null>} بياناتُ `drivers/{uid}` أو null
 */
async function readDriver(db, uid) {
  const [d, u] = await Promise.all([
    db.collection("drivers").doc(uid).get(),
    db.collection("users").doc(uid).get(),
  ]);
  const data = d.exists ? d.data() : null;
  return isActiveTransportDriver(data, u.exists ? u.data() : null) ? data : null;
}

/**
 * معرّفاتُ السائقين النشطين.
 * @param {object} db
 * @return {Promise<string[]>}
 */
async function activeDriverIds(db) {
  const snap = await db.collection("drivers")
      .where("role", "==", TRANSPORT_DRIVER_ROLE).limit(200).get();
  const ok = await Promise.all(snap.docs.map(async (doc) => (await readDriver(db, doc.id)) ? doc.id : null));
  return ok.filter(Boolean);
}

/**
 * نصُّ وقتِ الانطلاقِ بتوقيتِ الرياض.
 * @param {number} ms
 * @return {string}
 */
function whenText(ms) {
  return new Intl.DateTimeFormat("ar-SA-u-ca-gregory-nu-latn", {timeZone: "Asia/Riyadh",
    weekday: "long", day: "numeric", month: "numeric", hour: "numeric", minute: "2-digit"})
      .format(new Date(ms));
}

/**
 * مزوّدُ سائقي المؤسّسةِ بواجهةِ المزوّدين.
 * @param {object} db
 * @param {{queuePush:Function, now:Date}} deps
 * @return {{name:string, label:string, cfg:object, api:object}}
 */
function fleetProvider(db, deps) {
  const {queuePush, now} = deps;
  const createRide = async (_cfg, req) => {
    const drivers = await activeDriverIds(db);
    if (!drivers.length) {
      return {ok: false, httpStatus: 0, rideId: null, status: null,
        result: {message: "لا يوجد سائق نشط مسجّل"}};
    }
    const rideId = rideIdOf(req.reference);
    await db.collection(RIDES).doc(rideId).set({
      order_id: req.orderId, leg: req.leg, gen: req.gen, reference: req.reference,
      order_code: String(req.code || ""), zone_name: req.zoneName || "",
      passenger_count: req.passengerCount, pickup_at: new Date(req.pickupMs),
      status: "offered", offered_at: now, driver_uid: null,
    });
    const legAr = req.leg === "outbound" ? "ذهاب" : "عودة";
    await Promise.all(drivers.map((uid) => queuePush(uid, `رحلة ${legAr} جديدة 🚐`,
        `${req.zoneName ? req.zoneName + " — " : ""}${whenText(req.pickupMs)}. افتح التطبيق لقبولها.`,
        "ride_available", {rideId}).catch(() => {})));
    return {ok: true, httpStatus: 200, rideId, status: "requested", result: {}};
  };
  const cancelRide = async (_cfg, rideId) => {
    const ref = db.collection(RIDES).doc(rideId);
    const ride = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) return null;
      const r = {...snap.data()};
      if (["cancelled", "completed"].includes(r.status)) return null;
      tx.update(ref, {status: "cancelled", cancelled_at: now});
      return r;
    });
    if (ride && ride.driver_uid && ride.released_by !== ride.driver_uid) {
      await queuePush(ride.driver_uid, "أُلغيت رحلتك ⚠️",
          `رحلة ${ride.leg === "outbound" ? "الذهاب" : "العودة"} لطلب #${ride.order_code} أُلغيت أو تغيّر موعدها.`,
          "ride_cancelled", {rideId}).catch(() => {});
    }
    return {ok: true, httpStatus: 200, status: "cancelled", result: {}};
  };
  return {name: PROVIDER_NAME, label: "سائقو المؤسسة", cfg: {}, api: {createRide, cancelRide}};
}

/**
 * ما يَحتاجُه السائقُ من بياناتِ العميلةِ — يُنسَخُ عندَ القبولِ وحدَه.
 * @param {object} order
 * @param {string} leg
 * @param {object} cfg إعداداتٌ مُطبَّعة
 * @return {object}
 */
function assignmentFields(order, leg, cfg) {
  const loc = order.location || {};
  const client = {lat: loc.latitude, lng: loc.longitude, label: "بيت العميلة"};
  const hq = cfg.hq || null;
  return {
    client_name: String(order.client_name || ""),
    client_phone: String(order.client_phone || ""),
    pickup: leg === "outbound" ? hq : client,
    dropoff: leg === "outbound" ? client : hq,
  };
}

/**
 * فعلُ سائقٍ على رحلة.
 * @param {object} db
 * @param {{uid:string, rideId:string, action:string, location?:object}} input
 * @param {object} deps `{cfg, provider, fallback, providers, queuePush, now, GeoPoint}`
 * @return {Promise<{ok:boolean, reason?:string, status?:string}>}
 */
async function updateRide(db, input, deps) {
  const {uid, rideId, action} = input;
  const {now, cfg} = deps;
  const driver = await readDriver(db, uid);
  if (!driver) return {ok: false, reason: "not_driver"};
  const rideRef = db.collection(RIDES).doc(rideId);
  const first = await rideRef.get();
  if (!first.exists) return {ok: false, reason: "not_found"};
  const seen = first.data();
  const {order_id: orderId, leg, reference} = seen;
  const gen = Number(seen.gen);

  let location = null;
  if (input.location) {
    const lat = Number(input.location.lat);
    const lng = Number(input.location.lng);
    if (Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180) {
      location = {lat, lng};
    }
  }
  if (action === "location" && !location) return {ok: false, reason: "bad_location"};

  /**
   * @param {object} r الرحلةُ كما هي الآن
   * @return {string|null} سببُ الرفض
   */
  const refusalOf = (r) => {
    if (action === "accept") {
      if (r.status === "offered") return null;
      return r.status === "cancelled" ? "gone" : "taken";
    }
    if (r.driver_uid !== uid) return "not_yours";
    if (r.status === "cancelled") return "gone";
    if (!((FROM[leg] || {})[action] || []).includes(r.status)) return "wrong_state";
    if (action === "driving" && msOf(r.pickup_at) - now.getTime() > EARLY_START_MS) return "too_early";
    return null;
  };

  if (action === "release") {
    const refusal = refusalOf(seen);
    if (refusal) return {ok: false, reason: refusal};
    await rideRef.update({released_by: uid});
    const r = await transport.requestLeg(db, orderId, leg, true, deps,
        (cur) => !!cur && Number(cur.gen) === gen && cur.state === "accepted");
    if (r.outcome === "noop") return {ok: false, reason: "wrong_state"};
    await deps.queuePush("ADMIN_BROADCAST", "سائق اعتذر عن رحلة ⚠️",
        `الطلب #${seen.order_code}: اعتذر ${driver.name || "السائق"} عن رحلة ` +
        `${leg === "outbound" ? "الذهاب" : "العودة"} — أُعيد طلبها آليّاً.`,
        "admin_transport_alert", {orderId, leg}, transport.ADMIN_ROLES).catch(() => {});
    return {ok: true, status: "released"};
  }

  const status = action === "accept" ? "accepted" : (action === "location" ? "driving" : action);
  const me = {name: String(driver.name || ""), phone: String(driver.phone || ""), plate: ""};
  const out = await transport.applyRideEvent(db, {
    reference, rideId, status, location,
    driver: action === "accept" ? me : null, etaMinutes: null,
  }, {
    ...deps, providerName: PROVIDER_NAME,
    join: {
      read: async (tx) => {
        const s = await tx.get(rideRef);
        return s.exists ? refusalOf(s.data()) : "not_found";
      },
      write: (tx, order) => {
        if (action === "location") return;
        tx.update(rideRef, {
          status, [`${status}_at`]: now,
          ...(action === "accept" ? {driver_uid: uid, driver_name: me.name, driver_phone: me.phone,
            ...assignmentFields(order, leg, cfg)} : {}),
        });
      },
    },
  });
  if (out.applied) return {ok: true, status};
  return {ok: false, reason: REFUSALS[out.reason] ? out.reason : "gone"};
}

/**
 * مكنسةُ الرحلاتِ الداخليّة (كلَّ خمسِ دقائق):
 *   - عرضٌ لم يَقبله أحدٌ حتى المهلةِ ⇒ يُحوَّلُ إلى الشريك؛ وبلا شريكٍ ⇒ تنبيهٌ واحد.
 *   - عرضٌ لم يَعُد طلبُه يَنتظرُه ⇒ يُغلَق.
 *   - سائقٌ قَبِلَ ثمّ أُوقِفَ حسابُه أو حُذِف ⇒ تُعادُ رحلتُه للعرض.
 *   - سائقٌ قَبِلَ ولم يَنطلق في وقتِه ⇒ تنبيهٌ واحد.
 * الاستعلامُ مساواةٌ على `status` وحدَها (لا فهرسَ مركَّباً)، والمجموعتانِ
 * جمهورُ لحظةٍ لا تراكُم.
 * @param {object} db
 * @param {object} deps
 * @return {Promise<{handedOver:number, alerted:number, closed:number, reoffered:number}>}
 */
async function sweepRides(db, deps) {
  const {cfg, now, queuePush} = deps;
  const nowMs = now.getTime();
  const n = {handedOver: 0, alerted: 0, closed: 0, reoffered: 0};
  const alert = (ride, title, body) => queuePush("ADMIN_BROADCAST", title,
      `الطلب #${ride.order_code}: ${body}`, "admin_transport_alert",
      {orderId: ride.order_id, leg: ride.leg}, transport.ADMIN_ROLES).catch(() => {});
  const legAr = (r) => r.leg === "outbound" ? "الذهاب" : "العودة";
  const sameRide = (r, states) => (cur) => !!cur && cur.provider === PROVIDER_NAME &&
    Number(cur.gen) === Number(r.gen) && states.includes(cur.state);
  const own = fleetProvider(db, deps);
  const WAITING = ["requesting", "requested"];

  const offered = await db.collection(RIDES).where("status", "==", "offered").limit(300).get();
  for (const doc of offered.docs) {
    const r = doc.data();
    if (r.status !== "offered") continue;
    try {
      const oSnap = await db.collection("orders").doc(r.order_id).get();
      const cur = oSnap.exists ? transport.legOf(oSnap.data(), r.leg) : null;
      if (!sameRide(r, WAITING)(cur)) {
        await own.api.cancelRide({}, doc.id);
        n.closed++;
        continue;
      }
      if (nowMs - msOf(r.pickup_at) > EXPIRE_MS) {
        await transport.patchLeg(db, r.order_id, r.leg, Number(r.gen),
            {state: "failed", error: "لم يقبلها أي سائق", last_event_at: now});
        await own.api.cancelRide({}, doc.id);
        await alert(r, "انتهت رحلة بلا سائق ⚠️", `لم يقبل أحد رحلة ${legAr(r)} وفات موعدها.`);
        n.closed++;
        continue;
      }
      if (nowMs - msOf(r.offered_at) < cfg.ownAcceptMinutes * 60 * 1000) continue;
      if (deps.fallback && cfg.enabled) {
        const res = await transport.requestLeg(db, r.order_id, r.leg, true,
            {...deps, provider: deps.fallback, fallback: null}, sameRide(r, WAITING));
        if (res.outcome === "requested") n.handedOver++;
        continue;
      }
      if (r.alerted === true) continue;
      await db.collection(RIDES).doc(doc.id).update({alerted: true});
      await alert(r, "رحلة لم يقبلها أي سائق ⏳",
          `رحلة ${legAr(r)} (${whenText(msOf(r.pickup_at))}) ما زالت بلا سائق — كلّم سائقاً أو حوّلها من تفاصيل الطلب.`);
      n.alerted++;
    } catch (e) {
      console.error(`[fleet] sweep offered ${doc.id}:`, e.message);
    }
  }

  const accepted = await db.collection(RIDES).where("status", "==", "accepted").limit(300).get();
  for (const doc of accepted.docs) {
    const r = doc.data();
    if (r.status !== "accepted") continue;
    try {
      if (!await readDriver(db, r.driver_uid)) {
        const res = deps.provider && cfg.enabled ?
          await transport.requestLeg(db, r.order_id, r.leg, true, deps, sameRide(r, ["accepted"])) :
          {outcome: "noop"};
        if (res.outcome !== "noop") {
          await alert(r, "سائق موقوف كان له رحلة ⚠️", `أُعيد طلب رحلة ${legAr(r)} لأن سائقها لم يعد نشطاً.`);
          n.reoffered++;
        }
        continue;
      }
      if (r.late_alerted === true || nowMs - msOf(r.pickup_at) < LATE_START_MS) continue;
      await db.collection(RIDES).doc(doc.id).update({late_alerted: true});
      await alert(r, "سائق تأخّر عن الانطلاق ⏰",
          `${r.driver_name || "السائق"} قبِل رحلة ${legAr(r)} ولم ينطلق بعد — جواله ${r.driver_phone || "غير مسجّل"}.`);
      n.alerted++;
    } catch (e) {
      console.error(`[fleet] sweep accepted ${doc.id}:`, e.message);
    }
  }
  return n;
}

module.exports = {
  PROVIDER_NAME,
  RIDES,
  ACTIONS,
  REFUSALS,
  rideIdOf,
  readDriver,
  fleetProvider,
  updateRide,
  sweepRides,
};
