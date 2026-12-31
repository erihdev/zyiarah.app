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
// وبياناتُ العميلةِ (اسمُها وجوّالُها ونقطتا الرحلة) تَعيشُ على المستندِ ما
// دامت الرحلةُ لسائقٍ يَحتاجُها: الكتابةُ التي تَجعلُ الرحلةَ `cancelled` أو
// `completed` تَمحوها **في الكتابةِ نفسِها** (`closeFields`)، ويَبقى ما
// يُدقَّقُ به: الطلبُ والسائقُ والأوقات.
//
// ═══ السائق ═══
//
// سائقُ النقلِ = `drivers/{uid}` نشطٌ بتصنيفِ `driver` **و**`users/{uid}`
// بدورِ `driver` (`drivers.isActiveTransportDriver`). والفعلُ المكرَّرُ ليس
// خطأً: ضغطةٌ ثانيةٌ على فعلٍ نَفذَ (شبكةٌ أعادت الإرسال) تُجابُ بالنجاحِ بلا
// كتابة.
//
// ═══ المكنسة ═══
//
// حكمٌ واحدٌ لكلِّ رحلةٍ حيّة (`verdictOf`، نقيٌّ) يُحسَبُ **داخلَ معاملةٍ**
// تُعيدُ قراءةَ الرحلةِ وطلبِها وسائقِها، لا على نتيجةِ الاستعلام: سائقٌ قَبِلَ
// بينَ الاستعلامِ والحكمِ لا تُلغى رحلتُه. وما يَخرجُ من المعاملةِ (الدفعاتُ،
// والتحويلُ إلى الشريك، وإعادةُ الطلب) يَجري بعدَ تثبيتِها وبحارسٍ يُفحَصُ
// داخلَ معاملةِ الحجزِ نفسِها.
//
// ═══ العرف ═══
//
// `db` أوّلُ وسيطٍ ولا يُستورَد، و`queuePush` والساعةُ و`GeoPoint` تُحقَن.
// و`FieldValue` يُستورَدُ مباشرةً: حارساتُه تُبنى بلا تطبيقٍ مهيّأ (عرفُ
// `refund_engine.js`).

const {FieldValue} = require("firebase-admin/firestore");
const transport = require("./transport");
const {isActiveTransportDriver, TRANSPORT_DRIVER_ROLE} = require("./drivers");

const PROVIDER_NAME = "fleet";
const RIDES = "transport_rides";
const ACTIONS = Object.freeze(["accept", "driving", "arrived", "completed", "release", "location"]);
/** لا «انطلقتُ» قبلَ وقتِ الانطلاقِ بأكثرَ من هذا: ضغطةٌ قبلَ يومٍ تُخبرُ العميلةَ أنّ السيارةَ في الطريق. */
const EARLY_START_MS = 3 * 60 * 60 * 1000;
/** سائقٌ قَبِلَ ولم يَنطلق بعدَ وقتِ الانطلاقِ بهذا ⇒ تنبيهٌ إداريّ. */
const LATE_START_MS = 15 * 60 * 1000;
/** رحلةٌ لم تَبدأ (بلا سائقٍ، أو قَبِلَها سائقٌ ولم يَنطلق) وفاتَ وقتُها بهذا ⇒ تُغلَقُ الساقُ بفشلٍ صريح. */
const EXPIRE_MS = 6 * 60 * 60 * 1000;
/** رحلةٌ حيّةٌ مضى على وقتِها هذا أيّاً كانت حالتُها ⇒ تُغلَق: لا رحلةَ تَبقى حيّةً إلى الأبد. */
const ABANDON_MS = 24 * 60 * 60 * 1000;
/** رحلةٌ جاريةٌ جاوزت وقتَ وصولِها المتوقَّعَ بهذا ⇒ تنبيهٌ إداريٌّ واحد. */
const STUCK_MS = 90 * 60 * 1000;
/**
 * ساقٌ في `requesting` أحدثُ من هذا حجزٌ جارٍ (تحويلٌ يَنتظرُ المزوّدَ والرحلةُ
 * السابقةُ باقيةٌ حتى تَقومَ بديلتُها): المكنسةُ لا تُغلِقُ السابقةَ يتيمةً قبلَه.
 */
const CLAIM_GRACE_MS = 2 * 60 * 1000;
/** أدنى فاصلٍ بينَ موقعَين يُخزَّنان: ما جاءَ أسرعَ يُهمَلُ ويُجابُ بالنجاح. */
const LOCATION_MIN_INTERVAL_MS = 10 * 1000;

/** الحالةُ التي يَجوزُ منها كلُّ فعلٍ، بحسبِ الساق. */
const FROM = Object.freeze({
  outbound: {driving: ["accepted"], completed: ["driving"], release: ["accepted"], location: ["driving"]},
  return: {driving: ["accepted"], arrived: ["driving"], completed: ["arrived"], release: ["accepted"]},
});

/** حالاتُ الرحلةِ الحيّة — وما عداها (`completed`/`cancelled`) نهائيّ. */
const LIVE_RIDE = Object.freeze(["offered", "accepted", "driving", "arrived"]);
/** رحلةٌ لها سائقٌ ولم تَنتهِ — ما تَعُدُّه `liveRidesOf`. */
const HELD_RIDE = Object.freeze(["accepted", "driving", "arrived"]);
/** ترتيبُ تقدّمِ الرحلة: فعلٌ بلغت الرحلةُ هدفَه أو تَجاوزته تكرارٌ لا خطأ. */
const RANK = Object.freeze({offered: 0, accepted: 1, driving: 2, arrived: 3, completed: 4});
/** الحالةُ التي يَبلُغها كلُّ فعل. */
const TARGET = Object.freeze({accept: "accepted", driving: "driving", arrived: "arrived", completed: "completed"});
/** حالاتُ الساقِ التي تُقابلُ كلَّ حالةِ رحلةٍ حيّة. */
const LEG_STATES_OF = Object.freeze({
  offered: ["requesting", "requested"], accepted: ["accepted"], driving: ["driving"], arrived: ["arrived"],
});
/** ما يُنسَخُ من الطلبِ عندَ القبولِ ويُمحى لحظةَ انتهاءِ الرحلة. */
const SCRUB_FIELDS = Object.freeze(["client_name", "client_phone", "pickup", "dropoff"]);
/** ما يُقالُ للإدارةِ حين يَتعذّرُ إلغاءُ رحلةٍ هنا: لا شريكَ يُتّصَلُ به، والمكنسةُ تُغلِقُها. */
const CANCEL_FAILED_HINT = "هي رحلة لسائقي المؤسسة وتُغلَق آليّاً خلال دقائق؛ إن كان سائقها قد تحرّك فاتصل به.";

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
 * @param {string} leg
 * @return {string}
 */
function legNameAr(leg) {
  return leg === "outbound" ? "الذهاب" : "العودة";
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
 * معرّفاتُ السائقين النشطين. الاستعلامُ على `type` — نصفُ الهويّةِ الذي على
 * مستندِ السائق — ثمّ يُفحَصُ كلُّ مرشّحٍ بالقاعدةِ كاملةً.
 * @param {object} db
 * @return {Promise<string[]>}
 */
async function activeDriverIds(db) {
  const snap = await db.collection("drivers")
      .where("type", "==", TRANSPORT_DRIVER_ROLE).limit(200).get();
  const ok = await Promise.all(snap.docs.map(async (doc) => (await readDriver(db, doc.id)) ? doc.id : null));
  return ok.filter(Boolean);
}

/**
 * هل من سائقِ نقلٍ نشطٍ يُعرَضُ عليه شيء؟ يُسأَلُ **قبلَ** تحويلِ رحلةٍ إلى
 * سائقي المؤسّسة، فلا يُمَسُّ شيءٌ إن لم يكن.
 * @param {object} db
 * @return {Promise<boolean>}
 */
async function hasActiveDriver(db) {
  return (await activeDriverIds(db)).length > 0;
}

/**
 * عددُ رحلاتِ سائقٍ التي لم تَنتهِ (حتى ١٠): حذفُ حسابِه وهي قائمةٌ يَتركُها بلا
 * مَن يُنهيها. مساواةٌ و`in` بلا مدًى ⇒ لا فهرسَ مركَّباً.
 * @param {object} db
 * @param {string} uid
 * @return {Promise<number>}
 */
async function liveRidesOf(db, uid) {
  const snap = await db.collection(RIDES)
      .where("driver_uid", "==", uid)
      .where("status", "in", [...HELD_RIDE]).limit(10).get();
  return snap.docs.length;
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
 * حقولُ إغلاقِ رحلة: الحالةُ النهائيّةُ ووقتُها **ومحوُ بياناتِ العميلةِ معها**.
 * كلُّ كتابةٍ تُنهي رحلةً (إلغاءٌ، إنهاءُ السائق، إغلاقُ المكنسة) تَمُرُّ من هنا.
 * @param {string} status `cancelled` أو `completed`
 * @param {Date} now
 * @param {object|null} [extra]
 * @return {object}
 */
function closeFields(status, now, extra) {
  const upd = {status, [`${status}_at`]: now, ...(extra || {})};
  for (const f of SCRUB_FIELDS) upd[f] = FieldValue.delete();
  return upd;
}

/**
 * @param {Function} queuePush
 * @param {object} ride
 * @param {string} rideId
 * @return {Promise<void>}
 */
async function pushRideCancelled(queuePush, ride, rideId) {
  await queuePush(ride.driver_uid, "أُلغيت رحلتك ⚠️",
      `رحلة ${legNameAr(ride.leg)} لطلب #${ride.order_code} أُلغيت أو تغيّر موعدها.`,
      "ride_cancelled", {rideId}).catch(() => {});
}

/**
 * مزوّدُ سائقي المؤسّسةِ بواجهةِ المزوّدين. و`releasedBy` لاعتذارِ سائق: إلغاءُ
 * رحلتِه هو يَكتبُ `released_by` **في معاملةِ الإلغاءِ نفسِها** ولا يُبلِّغُه بما
 * فعلَه بيدِه.
 * @param {object} db
 * @param {{queuePush:Function, now:Date, releasedBy?:{rideId:string, uid:string}}} deps
 * @return {{name:string, label:string, cfg:object, cancelFailedHint:string, api:object}}
 */
function fleetProvider(db, deps) {
  const {queuePush, now} = deps;
  const rel = deps.releasedBy || null;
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
    const releaser = rel && rel.rideId === rideId ? rel.uid : null;
    const ride = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) return null;
      const r = snap.data();
      // رحلةٌ انتهت لا تُلغى: إلغاءٌ متأخّرٌ لا يَقلبُ `completed` إلى `cancelled`.
      if (!LIVE_RIDE.includes(r.status)) return null;
      const released = !!releaser && r.driver_uid === releaser;
      tx.update(ref, closeFields("cancelled", now, released ? {released_by: releaser} : null));
      return {...r, released};
    });
    if (ride && ride.driver_uid && !ride.released) await pushRideCancelled(queuePush, ride, rideId);
    return {ok: true, httpStatus: 200, status: "cancelled", result: {}};
  };
  return {name: PROVIDER_NAME, label: "سائقو المؤسسة", cfg: {}, cancelFailedHint: CANCEL_FAILED_HINT,
    api: {createRide, cancelRide}};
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
 * خريطةُ المزوّدين وفيها مزوّدُنا — رحلةٌ لنا تُلغى من هنا أيّاً كان ما حُقِن.
 * @param {object} deps
 * @param {object} own
 * @return {object}
 */
function providersWith(deps, own) {
  return {...(deps.providers || {}), [PROVIDER_NAME]: own};
}

/**
 * فعلُ سائقٍ على رحلة. الأهليّةُ شرطُ كلِّ فعل، والتكرارُ يُجابُ بالنجاحِ بلا
 * كتابة، والموقعُ لا يُقرأُ إلّا مع فعلِ `location`.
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

  /**
   * هل نَفذَ هذا الفعلُ من قبلُ لهذا السائق؟ (ضغطةٌ مكرَّرةٌ أو إعادةُ إرسال.)
   * @param {object} r الرحلةُ كما هي الآن
   * @return {string|null} الحالةُ التي يُجابُ بها، أو null إن لم يكن تكراراً
   */
  const repeatOf = (r) => {
    if (action === "release") {
      return r.status === "cancelled" && r.released_by === uid ? "released" : null;
    }
    const target = TARGET[action];
    if (!target || r.driver_uid !== uid || !(r.status in RANK)) return null;
    if (action !== "accept" && !(FROM[leg] || {})[action]) return null;
    return RANK[r.status] >= RANK[target] ? r.status : null;
  };
  const done = repeatOf(seen);
  if (done) return {ok: true, status: done};

  // الموقعُ أرقامٌ صريحةٌ لا ما يُحوَّلُ إليها: `Number(null)` صفرٌ، فكانت نقطةٌ
  // غائبةٌ تُخزَّنُ عندَ (0،0). ولا يُقرأُ إلّا مع فعلِه.
  let location = null;
  if (action === "location") {
    const p = input.location;
    const valid = !!p && typeof p.lat === "number" && typeof p.lng === "number" &&
      Number.isFinite(p.lat) && Number.isFinite(p.lng) &&
      Math.abs(p.lat) <= 90 && Math.abs(p.lng) <= 180;
    if (!valid) return {ok: false, reason: "bad_location"};
    location = {lat: p.lat, lng: p.lng};
  }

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
  /**
   * رفضٌ قد يكونُ أثرَ ضغطتَين متزامنتَين: تُعادُ قراءةُ الرحلةِ، فإن كان الفعلُ
   * قد نَفذَ لهذا السائقِ فهو نجاح.
   * @param {string} reason
   * @return {Promise<{ok:boolean, reason?:string, status?:string}>}
   */
  const refusedUnlessRepeat = async (reason) => {
    const again = await rideRef.get();
    const dup = again.exists ? repeatOf(again.data()) : null;
    return dup ? {ok: true, status: dup} : {ok: false, reason};
  };

  if (action === "release") {
    const refusal = refusalOf(seen);
    if (refusal) return {ok: false, reason: refusal};
    // لا يُكتَبُ `released_by` هنا: الاعتذارُ لم يُقرَّر بعد (الحارسُ داخلَ
    // معاملةِ الحجزِ قد يَرفضُه). يَكتبُه إلغاءُ الرحلةِ نفسُه إن وقع.
    const own = fleetProvider(db, {...deps, releasedBy: {rideId, uid}});
    const r = await transport.requestLeg(db, orderId, leg, true,
        {...deps, providers: providersWith(deps, own)},
        (cur, order) => !!cur && cur.provider === PROVIDER_NAME && Number(cur.gen) === gen &&
          cur.state === "accepted" && transport.legNeeded(order, leg) === "yes");
    if (r.outcome === "noop") return refusedUnlessRepeat("wrong_state");
    // التنبيهُ يَتبعُ ما وقع: «أُعيد طلبها» تُقالُ حين طُلِبت فعلاً وحدَه.
    const tail = r.outcome === "requested" ? " — أُعيد طلبها آليّاً." :
      (r.outcome === "failed" ? " — ولم تُطلَب بديلة لها، راجع تفاصيل الطلب." : ".");
    await deps.queuePush("ADMIN_BROADCAST", "سائق اعتذر عن رحلة ⚠️",
        `الطلب #${seen.order_code}: اعتذر ${driver.name || "السائق"} عن رحلة ${legNameAr(leg)}${tail}`,
        "admin_transport_alert", {orderId, leg}, transport.ADMIN_ROLES).catch(() => {});
    return {ok: true, status: "released"};
  }

  const status = action === "location" ? "driving" : TARGET[action];
  if (!status) return {ok: false, reason: "wrong_state"};
  const me = {name: String(driver.name || ""), phone: String(driver.phone || ""), plate: ""};
  const out = await transport.applyRideEvent(db, {
    reference, rideId, status, location,
    driver: action === "accept" ? me : null, etaMinutes: null,
  }, {
    ...deps, providerName: PROVIDER_NAME,
    join: {
      read: async (tx, order) => {
        const s = await tx.get(rideRef);
        if (!s.exists) return "not_found";
        const refusal = refusalOf(s.data());
        if (refusal) return refusal;
        // عرضٌ لم يَعُد طلبُه يَنتظرُه (أُلغي أو بدأت خدمتُه) لا يُقبَل، ولو لم
        // تَصِله المكنسةُ بعد.
        if (action === "accept" && transport.legNeeded(order, leg) !== "yes") return "gone";
        if (action === "location") {
          const since = now.getTime() - (msOf(order.last_location_update) || 0);
          if (since >= 0 && since < LOCATION_MIN_INTERVAL_MS) return "throttled";
        }
        return null;
      },
      write: (tx, order) => {
        if (action === "location") return;
        if (action === "completed") {
          tx.update(rideRef, closeFields("completed", now));
          return;
        }
        tx.update(rideRef, {
          status, [`${status}_at`]: now,
          ...(action === "accept" ? {driver_uid: uid, driver_name: me.name, driver_phone: me.phone,
            ...assignmentFields(order, leg, cfg)} : {}),
        });
      },
    },
  });
  if (out.applied || out.reason === "throttled") return {ok: true, status};
  return refusedUnlessRepeat(REFUSALS[out.reason] ? out.reason : "gone");
}

/**
 * حكمُ المكنسةِ على رحلةٍ حيّة — نقيٌّ، وأوّلُ ما يَنطبقُ يَفوز:
 *   ١. الطلبُ غائبٌ ⇒ تُغلَقُ الرحلة.
 *   ٢. ساقُ الطلبِ ليست هذه الرحلة (مزوّدٌ آخرُ أو جيلٌ آخر): حجزٌ جارٍ حديثٌ ⇒
 *      لا شيء؛ وإلّا تُغلَقُ الرحلةُ وحدَها.
 *   ٣. الساقُ هذه الرحلةُ وقد انتهت ⇒ تَتبعُها الرحلة.
 *   ٤. الطلبُ لم يَعُد يَحتاجُها (`transport.legNeeded`): `hold` لا شيء؛ `no`
 *      تُلغى هي وساقُها؛ `served` تَكتملان إن كانت جاريةً وتُلغيان إن لم تَبدأ.
 *   ٥. مطلوبةٌ: مضى عليها يومٌ ⇒ تُغلَقُ بفشل. حالتُها لا تُقابلُ حالةَ ساقِها ⇒
 *      لا شيء. ثمّ بحسبِ حالتِها: المعروضةُ تَنتهي أو تُحوَّلُ أو يُنبَّهُ عنها،
 *      والمقبولةُ تَنتهي أو يُعادُ طلبُها (سائقٌ أُوقِف) أو يُنبَّهُ عن تأخّرِها،
 *      والجاريةُ يُنبَّهُ عن سائقِها الموقوفِ أو عن طولِها — ولا يُحرَّكُ طلبُها.
 * @param {object} ride الرحلةُ كما قُرئت الآن (حيّة)
 * @param {object|null} order طلبُها كما قُرئ الآن
 * @param {{nowMs:number, cfg:object, driverActive:boolean, canHandOver:boolean,
 *   canReRequest:boolean}} ctx
 * @return {{act:string, close?:string, leg?:object|null, tellDriver?:boolean,
 *   alert?:{title:string, body:string}|null, flags?:object}}
 *   act ∈ none | close | flag | handover | rerequest
 */
function verdictOf(ride, order, ctx) {
  const {nowMs, cfg} = ctx;
  const NONE = {act: "none"};
  const held = !!ride.driver_uid;
  const legAr = legNameAr(ride.leg);
  const who = ride.driver_name || "السائق";
  const phone = ride.driver_phone || "غير مسجّل";
  const close = (status, leg, more) => ({act: "close", close: status, leg: leg || null,
    tellDriver: false, alert: null, ...(more || {})});

  if (!order) return close("cancelled", null, {tellDriver: held});

  const cur = transport.legOf(order, ride.leg);
  const mine = !!cur && cur.provider === PROVIDER_NAME && Number(cur.gen) === Number(ride.gen);
  if (!mine) {
    const claimedMs = cur && cur.state === "requesting" ? msOf(cur.requested_at) : null;
    if (claimedMs !== null && nowMs - claimedMs < CLAIM_GRACE_MS) return NONE;
    return close("cancelled", null, {tellDriver: held});
  }
  if (transport.FINAL_STATES.includes(cur.state)) {
    return cur.state === "completed" ? close("completed") : close("cancelled", null, {tellDriver: held});
  }

  const need = transport.legNeeded(order, ride.leg);
  if (need === "hold") return NONE;
  if (need === "no") return close("cancelled", {state: "cancelled"}, {tellDriver: held});
  const moving = ride.status === "driving" || ride.status === "arrived";
  if (need === "served") {
    return moving ? close("completed", {state: "completed"}) :
      close("cancelled", {state: "cancelled"}, {tellDriver: held});
  }

  const pickupMs = msOf(ride.pickup_at) || 0;
  const overdue = nowMs - pickupMs;
  if (overdue > ABANDON_MS) {
    return close("cancelled", {state: "failed", error: "مضى على موعدها يوم كامل ولم تكتمل"}, {
      alert: {title: "أُغلقت رحلة عالقة ⚠️",
        body: `رحلة ${legAr} مضى على موعدها يوم كامل ولم تكتمل فأُغلقت — راجع الطلب.`}});
  }
  if (!(LEG_STATES_OF[ride.status] || []).includes(cur.state)) return NONE;

  if (ride.status === "offered") {
    if (overdue > EXPIRE_MS) {
      return close("cancelled", {state: "failed", error: "لم يقبلها أي سائق"}, {
        alert: {title: "انتهت رحلة بلا سائق ⚠️", body: `لم يقبل أحد رحلة ${legAr} وفات موعدها.`}});
    }
    if (nowMs - (msOf(ride.offered_at) || 0) < cfg.ownAcceptMinutes * 60 * 1000) return NONE;
    if (ctx.canHandOver && ride.handover_failed !== true) return {act: "handover"};
    if (ride.alerted === true) return NONE;
    return {act: "flag", flags: {alerted: true},
      alert: {title: "رحلة لم يقبلها أي سائق ⏳",
        body: `رحلة ${legAr} (${whenText(pickupMs)}) ما زالت بلا سائق — كلّم سائقاً أو حوّلها من تفاصيل الطلب.`}};
  }

  if (ride.status === "accepted") {
    if (overdue > EXPIRE_MS) {
      return close("cancelled", {state: "failed", error: "لم ينطلق السائق"}, {
        tellDriver: held,
        alert: {title: "انتهت رحلة لم ينطلق سائقها ⚠️",
          body: `${who} قبِل رحلة ${legAr} ولم ينطلق وفات موعدها — جواله ${phone}.`}});
    }
    if (!ctx.driverActive) {
      if (ctx.canReRequest) return {act: "rerequest"};
      if (ride.driver_alerted !== true) {
        return {act: "flag", flags: {driver_alerted: true},
          alert: {title: "سائق موقوف له رحلة ⚠️",
            body: `${who} قبِل رحلة ${legAr} ثم لم يعد حسابه نشطاً، ولم يُعَد طلبها آليّاً — رتّب لها بديلاً.`}};
      }
    }
    if (ride.late_alerted === true || overdue < LATE_START_MS) return NONE;
    return {act: "flag", flags: {late_alerted: true},
      alert: {title: "سائق تأخّر عن الانطلاق ⏰",
        body: `${who} قبِل رحلة ${legAr} ولم ينطلق بعد — جواله ${phone}.`}};
  }

  // جاريةٌ (`driving`/`arrived`): العاملاتُ في السيارةِ أو السائقُ عندَ الباب.
  // لا تُلغى ولا يُحرَّكُ طلبُها آليّاً — يُنبَّهُ مَن يَتّصل.
  if (!ctx.driverActive && ride.driver_alerted !== true) {
    return {act: "flag", flags: {driver_alerted: true},
      alert: {title: "سائق موقوف في رحلة جارية ⚠️",
        body: `${who} في رحلة ${legAr} وحسابه لم يعد نشطاً فلن يستطيع إنهاءها من التطبيق — ` +
          `اتصل به (${phone}) وحدّث حالة الطلب من تفاصيله.`}};
  }
  const sinceMs = nowMs - Math.max(msOf(ride[`${ride.status}_at`]) || 0, pickupMs + cfg.leadMinutes * 60 * 1000);
  if (sinceMs > STUCK_MS && ride.stuck_alerted !== true) {
    return {act: "flag", flags: {stuck_alerted: true},
      alert: {title: "رحلة جارية طالت ⏳",
        body: `رحلة ${legAr} مع ${who} لم تكتمل وقد جاوزت وقتها بأكثر من ساعة ونصف — ` +
          `اتصل به (${phone}) وحدّث حالة الطلب من تفاصيله إن لزم.`}};
  }
  return NONE;
}

/**
 * وسمُ رحلةٍ بأعلامٍ بعدَ ما جرى خارجَ معاملةِ الحكم (تحويلٌ تَعذّر).
 * @param {object} db
 * @param {string} rideId
 * @param {string} status الحالةُ التي يَجبُ أن تكونَ عليها الرحلةُ ما زالت
 * @param {object} flags
 * @return {Promise<boolean>} هل كُتِبَ جديدٌ — أي: هل يُنبَّه
 */
async function flagRide(db, rideId, status, flags) {
  const ref = db.collection(RIDES).doc(rideId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return false;
    const r = snap.data();
    if (r.status !== status || Object.keys(flags).every((k) => r[k] === true)) return false;
    tx.update(ref, flags);
    return true;
  });
}

/**
 * مكنسةُ الرحلاتِ الداخليّة (كلَّ خمسِ دقائق). لكلِّ رحلةٍ حيّةٍ معاملةٌ واحدةٌ
 * تُعيدُ قراءتَها وطلبَها وسائقَها ثمّ تُطبّقُ `verdictOf`؛ والدفعاتُ والتحويلُ
 * وإعادةُ الطلبِ بعدَ التثبيت:
 *   - التحويلُ إلى الشريكِ **يُبقي** رحلتَنا معروضةً حتى تَقومَ رحلتُه
 *     (`keepPrevious`). تَعذّرَ لسببٍ لا يَزول ⇒ تنبيهٌ ولا إعادةَ آليّة؛ لسببٍ
 *     قد يَزول ⇒ تنبيهٌ واحدٌ وإعادةٌ في الجولةِ التالية، ولا تحويلَ آخرَ في
 *     هذه الجولة (شريكٌ لا يُجيبُ لا يُنتظَرُ مرّةً لكلِّ رحلة). وما لم يُحاوَل
 *     لذلك يُنبَّهُ عنه مرّةً هو أيضاً: رحلةٌ معروضةٌ بلا سائقٍ ولا تحويلٍ لا تَبقى
 *     بلا كلمةٍ ما دام الشريكُ متعثّراً.
 *   - إعادةُ طلبِ رحلةِ سائقٍ أُوقِفَ تُلغي رحلتَه أوّلاً، و«أُعيد طلبها» لا
 *     تُقالُ إلّا إن طُلِبت.
 * الاستعلامُ مساواةٌ على `status` وحدَها (لا فهرسَ مركَّباً)، والمجموعاتُ
 * جمهورُ لحظةٍ لا تراكُم.
 * @param {object} db
 * @param {object} deps `{cfg, provider, fallback, providers, queuePush, now}`
 * @return {Promise<{handedOver:number, alerted:number, closed:number, reoffered:number}>}
 */
async function sweepRides(db, deps) {
  const {cfg, now, queuePush} = deps;
  const nowMs = now.getTime();
  const n = {handedOver: 0, alerted: 0, closed: 0, reoffered: 0};
  const alert = (ride, a) => queuePush("ADMIN_BROADCAST", a.title,
      `الطلب #${ride.order_code}: ${a.body}`, "admin_transport_alert",
      {orderId: ride.order_id, leg: ride.leg}, transport.ADMIN_ROLES).catch(() => {});
  const sameRide = (r, states) => (cur) => !!cur && cur.provider === PROVIDER_NAME &&
    Number(cur.gen) === Number(r.gen) && states.includes(cur.state);
  const stillNeeded = (r, states) => (cur, order) => sameRide(r, states)(cur) &&
    transport.legNeeded(order, r.leg) === "yes";
  const d = {...deps, providers: providersWith(deps,
      (deps.providers && deps.providers[PROVIDER_NAME]) || fleetProvider(db, deps))};
  const enabled = cfg.enabled === true;
  const base = {nowMs, cfg, canHandOver: enabled && !!deps.fallback, canReRequest: enabled && !!deps.provider};
  let handOverPaused = false;

  /**
   * الحكمُ وكتاباتُه في معاملةٍ واحدة، على قراءةٍ طازجة.
   * @param {string} rideId
   * @return {Promise<{ride:object, v:object}|null>} null إن لم تَعُد الرحلةُ حيّة
   */
  const judge = (rideId) => db.runTransaction(async (tx) => {
    const rideRef = db.collection(RIDES).doc(rideId);
    const rSnap = await tx.get(rideRef);
    if (!rSnap.exists) return null;
    const ride = rSnap.data();
    if (!LIVE_RIDE.includes(ride.status)) return null;
    const orderRef = ride.order_id ? db.collection("orders").doc(String(ride.order_id)) : null;
    const oSnap = orderRef ? await tx.get(orderRef) : null;
    const order = oSnap && oSnap.exists ? oSnap.data() : null;
    let driverActive = true;
    if (ride.driver_uid) {
      const dSnap = await tx.get(db.collection("drivers").doc(ride.driver_uid));
      const uSnap = await tx.get(db.collection("users").doc(ride.driver_uid));
      driverActive = isActiveTransportDriver(dSnap.exists ? dSnap.data() : null,
          uSnap.exists ? uSnap.data() : null);
    }
    const v = verdictOf(ride, order, {...base, driverActive});
    if (v.act === "close") {
      tx.update(rideRef, closeFields(v.close, now));
      if (v.leg) tx.update(orderRef, transport.legPatch(ride.leg, {...v.leg, last_event_at: now}));
    } else if (v.act === "flag") {
      tx.update(rideRef, v.flags);
    } else if (v.act === "handover" && !transport.legOf(order, ride.leg).provider_ride_id) {
      // حجزٌ ماتَ قبلَ أن يُثبِّتَ معرّفَ رحلتِه: بلاه لا تُبقى الرحلةُ عندَ التحويل.
      tx.update(orderRef, transport.legPatch(ride.leg, {provider_ride_id: rideId}));
    }
    return {ride, v};
  });

  /**
   * @param {string} rideId
   * @param {object} ride
   * @return {Promise<void>}
   */
  const handOver = async (rideId, ride) => {
    const partner = deps.fallback;
    const target = partner.name === "mowasalat" ? "مواصلات" : `«${partner.label || partner.name}»`;
    const delayed = async (why) => {
      if (!await flagRide(db, rideId, "offered", {handover_alerted: true})) return;
      await alert(ride, {title: `تأخّر تحويل رحلة ${legNameAr(ride.leg)} ⏳`,
        body: `تعذّر تحويل الرحلة إلى ${target} الآن: ${why} — ` +
          "ما زالت معروضة على سائقي المؤسسة، وسيُعاد التحويل آليّاً."});
      n.alerted++;
    };
    if (handOverPaused) return delayed("الخدمة متعثّرة مؤقّتاً");
    const res = await transport.requestLeg(db, ride.order_id, ride.leg, true,
        {...d, provider: deps.fallback, fallback: null, keepPrevious: true},
        stillNeeded(ride, LEG_STATES_OF.offered));
    if (res.outcome === "requested") n.handedOver++;
    if (res.outcome !== "kept") return;
    if (res.retryable) {
      handOverPaused = true;
      return delayed(res.error);
    }
    if (!await flagRide(db, rideId, "offered", {handover_failed: true, alerted: true})) return;
    await alert(ride, {title: `تعذّر تحويل رحلة ${legNameAr(ride.leg)} ⚠️`,
      body: `تعذّر تحويل الرحلة إلى ${target}: ${res.error} — ` +
        "ما زالت معروضة على سائقي المؤسسة، ولن يُعاد التحويل آليّاً."});
    n.alerted++;
  };

  const seen = new Set();
  for (const status of LIVE_RIDE) {
    const snap = await db.collection(RIDES).where("status", "==", status).limit(300).get();
    for (const doc of snap.docs) {
      if (seen.has(doc.id)) continue;
      seen.add(doc.id);
      try {
        const out = await judge(doc.id);
        if (!out) continue;
        const {ride, v} = out;
        if (v.act === "close") {
          n.closed++;
          if (v.tellDriver && ride.driver_uid) await pushRideCancelled(queuePush, ride, doc.id);
          if (v.alert) await alert(ride, v.alert);
        } else if (v.act === "flag") {
          await alert(ride, v.alert);
          n.alerted++;
        } else if (v.act === "handover") {
          await handOver(doc.id, ride);
        } else if (v.act === "rerequest") {
          const res = await transport.requestLeg(db, ride.order_id, ride.leg, true, d,
              stillNeeded(ride, LEG_STATES_OF.accepted));
          if (res.outcome === "requested") {
            await alert(ride, {title: "سائق موقوف كان له رحلة ⚠️",
              body: `أُعيد طلب رحلة ${legNameAr(ride.leg)} لأن سائقها لم يعد نشطاً.`});
            n.reoffered++;
          }
        }
      } catch (e) {
        console.error(`[fleet] sweep ${doc.id}:`, e.message);
      }
    }
  }
  return n;
}

module.exports = {
  PROVIDER_NAME,
  RIDES,
  ACTIONS,
  REFUSALS,
  LATE_START_MS,
  EXPIRE_MS,
  ABANDON_MS,
  STUCK_MS,
  CLAIM_GRACE_MS,
  LOCATION_MIN_INTERVAL_MS,
  SCRUB_FIELDS,
  rideIdOf,
  readDriver,
  hasActiveDriver,
  liveRidesOf,
  fleetProvider,
  updateRide,
  verdictOf,
  sweepRides,
};
