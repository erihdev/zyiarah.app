"use strict";

// نقلُ العاملاتِ إلى العميلةِ وعودتُهنّ — **السياسةُ** (متى تُطلَبُ رحلةٌ،
// ومتى تُلغى، وما يُكتَبُ على الطلب). النقلُ الفعليُّ (HTTP) في
// `mowasalat_api.js`، والمحاكي هنا للتجربةِ بلا شريك.
//
// ═══ لماذا ═══
//
// المالكُ تعاقدَ مع «مواصلات»: سائقوهم يَنقلون عاملاتِنا من مقرِّ المؤسّسةِ
// إلى بيتِ العميلةِ ويُعيدونهنّ (2026-10-31). ما كان يَفعلُه موظّفٌ بيدِه
// (رسالةٌ بالموعدِ والموقع) يَفعلُه الخادمُ الآن لحظةَ الإسنادِ ولحظةَ
// الإنجاز، ويُبلِّغُ الإدارةَ إن لم تُقبَلِ الرحلةُ قبلَ الموعدِ بوقتٍ كافٍ.
//
// ═══ الشكلُ على مستندِ الطلب ═══
//
//   transport: {
//     outbound: {state, gen, gen_seq, provider, provider_ride_id, reference,
//                requested_at, pickup_at, driver:{name,phone,plate},
//                eta_minutes, error, last_event_at, alerted_unaccepted},
//     return:   {... الشكلُ نفسُه ...},
//   }
//
// `state` ∈ LIVE ∪ FINAL أدناه. `gen` عدّادُ أجيالٍ: كلُّ إعادةِ طلبٍ (تغيُّرُ
// الموعد، تغيُّرُ العاملة، إعادةٌ يدويّةٌ من الإدارة) تَزيدُه، والمرجعُ
// `orderId:leg:gen` يُرسَلُ للشريك ويَعودُ في حدثِه — فحدثٌ عن جيلٍ قديمٍ
// يُهمَل بدلَ أن يَطمسَ الجيلَ الحيّ. و`gen_seq` أعلى جيلٍ حُجِزَ ولو أُعيدت
// الساقُ بعدَه إلى جيلٍ أسبق (تحويلٌ لم يَتمّ): الجيلُ لا يُعادُ استعمالُه،
// فمعرّفاتُ الرحلاتِ مشتقّةٌ منه.
//
// ═══ الاستبدالُ نوعان ═══
//
// **إلغاءٌ ثمّ طلب** (الأصل): تغيُّرُ الموعدِ أو العاملة، اعتذارُ سائقٍ، سائقٌ
// أُوقِف، وإعادةُ المحاولةِ بلا اختيارِ مزوّد — الرحلةُ القائمةُ لم تَعُد صالحةً
// أصلاً، فتُلغى أوّلاً. و**طلبٌ ثمّ إلغاء** (`deps.keepPrevious`): التحويلُ من
// مزوّدٍ إلى آخرَ والرحلةُ القائمةُ ما زالت صالحةً — تَبقى حتى تَقومَ بديلتُها،
// فإن تَعذّرتِ البديلةُ أُعيدت الساقُ إليها كما كانت (`outcome: "kept"`) ولا
// يَبقى الطلبُ بلا رحلة. والقاعدةُ: السابقةُ تَنتهي **مُعادةً أو مُلغاةً**، لا
// الاثنتَين ولا لا شيء.
//
// ═══ لماذا مُشغّلٌ لا نداءٌ داخلَ المُسنِد ═══
//
// `driver_id` يُكتَبُ من سبعةِ مساراتٍ (`_assignDriverScheduled` ومُنادوه،
// و`approveAndAssignOrder`، و`rescheduleAssignedOrder`)، والموعدُ يُغيَّرُ من
// مسارَين، والإلغاءُ من أربعة. نداءٌ داخلَ كلِّ واحدٍ هو النمطُ الذي يَتكرّرُ
// هنا باسمِ «قاعدةٌ عامّةٌ مُنفَّذةٌ في بعضِ المواضع». المُشغّلُ على مستندِ
// الطلبِ يَرى الكتابةَ كيفما جاءت — ومَن يُكتَبُ غداً كذلك.
//
// ═══ التطبيقُ هو المنسّق (قرارُ المالك 2026-10-31، «الآليّ») ═══
//
// لا سائقَ للمؤسّسةِ يَضغطُ الأزرارَ الثلاثة. فحالةُ الطلبِ تَتحرّكُ من
// أحداثِ رحلةِ **الذهاب**: السيارةُ انطلقت بالعاملاتِ ⇒ `on_the_way`
// (فتَصِلُ العميلةَ دفعةُ «سائقكِ في الطريق» من مُشغّلِها القائم)، ووصلت
// ⇒ `in_progress`. والإنجازُ **بالوقت**: مدّةُ الطلبِ (`slots.orderHours`)
// من لحظةِ الوصولِ ⇒ `completed` من المكنسةِ، وهو ما يُطلِقُ رحلةَ العودةِ
// والجوائزَ وخصمَ الزيارةِ عبرَ المُشغّلاتِ القائمة (`rewards_handled_by:
// "server"` هو مفتاحُها). الاختيارُ المرفوضُ كان «ضغطةُ الإدارة» لكلِّ
// طلب. وكلُّ تقدّمٍ **إلى الأمامِ فقط** وعلى طلبٍ تَقودُه رحلةٌ (ساقُ
// الذهابِ وصلت) — فطلبٌ يُنفّذُه سائقٌ بشريٌّ بلا رحلةٍ لا تَمَسُّه المكنسة.
//
// ═══ العرف ═══
//
// الوحدةُ تَستقبلُ `db` وسيطاً ولا تَستوردُه (قاعدةُ `refund_engine.js`)،
// و`queuePush` والمزوّدُ والساعةُ تُحقَنُ — فتُختبَرُ بلا محاكٍ ولا شبكة.
// المدّةُ وخريطةُ الحالاتِ النشطةِ من `slots.js` لا تُكتَبُ هنا بيدٍ.

const slots = require("./slots");
const mowasalat = require("./mowasalat_api");

/** مستندُ الإعداداتِ (مقروءٌ لكلِّ مسجَّل — لا أسرارَ فيه). */
const CONFIG_DOC = "system_configs/transport";

const LEGS = Object.freeze(["outbound", "return"]);
const LIVE_STATES = Object.freeze(["requesting", "requested", "accepted", "driving", "arrived"]);
const FINAL_STATES = Object.freeze(["completed", "cancelled", "failed"]);
/** ترتيبُ التقدّم: حدثٌ أدنى رتبةً من المكتوبِ لا يَرجِعُ به (وصولُ الأحداثِ غيرُ مرتَّب). */
const STATE_RANK = Object.freeze({
  requesting: 0, requested: 1, accepted: 2, driving: 3, arrived: 4,
  completed: 5, cancelled: 5, failed: 5,
});
/** الحالاتُ التي يَجوزُ فيها طلبُ رحلةِ الذهاب: قبلَ أن تَتحرّكَ العاملة. */
const PRE_TRIP_STATUSES = Object.freeze(["scheduled", "assigned", "accepted"]);
const DEFAULT_LEAD_MINUTES = 45;
const UNACCEPTED_ALERT_MINUTES = 60;
/**
 * مَن يَنقل: الشريكُ وحدَه (السلوكُ القائمُ وهو الافتراض)، أو سائقو المؤسّسةِ
 * أوّلاً ثمّ الشريكُ بعدَ المهلة، أو سائقو المؤسّسةِ وحدَهم (طلبُ المالكِ
 * 2026-12-25). قيمةٌ مجهولةٌ ⇒ الافتراض.
 */
const DISPATCH_POLICIES = Object.freeze(["partner_only", "own_first", "own_only"]);
const DEFAULT_OWN_ACCEPT_MINUTES = 10;
/** ساقٌ بدأت فعلاً أو انتهت بنجاح: لا يُعادُ طلبُها ولا تُحوَّل. */
const UNDERWAY_STATES = Object.freeze(["driving", "arrived", "completed"]);
const ADMIN_ROLES = Object.freeze(["super_admin", "orders_manager"]);
/**
 * حالةُ الطلبِ التي تَستدعيها حالةُ رحلةِ **الذهاب** — والانتقالُ إلى الأمامِ
 * فقط، ومن الحالاتِ المذكورةِ في `from` وحدَها (مرآةُ تسلسلِ
 * `order_service.updateOrderStatus`: لا `in_progress` من `completed`).
 * `completed` للرحلةِ = أُنزِلت العاملاتُ عند العميلة، فهو وصولٌ كذلك.
 */
const ORDER_PROGRESS_BY_RIDE = Object.freeze({
  driving: {to: "on_the_way", from: PRE_TRIP_STATUSES},
  arrived: {to: "in_progress", from: [...PRE_TRIP_STATUSES, "on_the_way"]},
  completed: {to: "in_progress", from: [...PRE_TRIP_STATUSES, "on_the_way"]},
});
/** قيمةُ `completed_by` التي تَكتبُها المكنسةُ — لتمييزِ الإنجازِ الآليِّ في السجلّ. */
const AUTO_COMPLETED_BY = "transport_auto";

/**
 * المزوّدُ التجريبيُّ: يَقبلُ فوراً بسائقٍ وهميٍّ ولا يَلمسُ شبكة. يُفعَّلُ
 * بـ`provider: "simulator"` في مستندِ الإعدادات — لبيئةِ التجربةِ ولاختبارِ
 * المسارِ كلِّه قبلَ أن يَصِلَ من مواصلات شيء.
 */
const simulatorProvider = {
  name: "simulator",
  createRide: async (_cfg, req) => ({
    ok: true, httpStatus: 200,
    rideId: `sim_${String(req.reference).replace(/[^A-Za-z0-9_-]/g, "_")}`,
    status: "accepted",
    result: {driver: {name: "سائق تجريبي", phone: "0500000000", plate: "تجريبي"}},
  }),
  cancelRide: async () => ({ok: true, httpStatus: 200, status: "cancelled", result: {}}),
  getRide: async () => ({ok: true, httpStatus: 200, status: "accepted", result: {}}),
};

/** المزوّدُ الحقيقيّ — نقلُ `mowasalat_api.js` كما هو. */
const mowasalatProvider = {
  name: "mowasalat",
  createRide: mowasalat.createRide,
  cancelRide: mowasalat.cancelRide,
  getRide: mowasalat.getRide,
};

/**
 * قراءةُ الإعداداتِ إلى شكلٍ مُطبَّع. غيابُ المستندِ أو `enabled !== true`
 * يَعني **لا نقلَ** — فالنشرُ آمنٌ قبلَ أن يَقرّرَ المالكُ التفعيل.
 * @param {object|null|undefined} raw بياناتُ `system_configs/transport`
 * @return {{enabled:boolean, provider:string, hq:{lat:number,lng:number,label:string}|null,
 *   leadMinutes:number, baseUrl:string, dispatchPolicy:string, ownAcceptMinutes:number}}
 */
function normalizeConfig(raw) {
  const d = raw && typeof raw === "object" ? raw : {};
  const loc = d.hq_location;
  const hq = loc && typeof loc.latitude === "number" && typeof loc.longitude === "number" ?
    {lat: loc.latitude, lng: loc.longitude, label: String(d.hq_label || "مقر المؤسسة")} :
    null;
  const lead = Number(d.lead_minutes);
  const own = Number(d.own_accept_minutes);
  return {
    enabled: d.enabled === true,
    provider: d.provider === "simulator" ? "simulator" : "mowasalat",
    hq,
    leadMinutes: Number.isFinite(lead) && lead > 0 ? lead : DEFAULT_LEAD_MINUTES,
    baseUrl: String(d.api_base_url || ""),
    dispatchPolicy: DISPATCH_POLICIES.includes(d.dispatch_policy) ? d.dispatch_policy : "partner_only",
    ownAcceptMinutes: Number.isInteger(own) && own >= 1 && own <= 1440 ? own : DEFAULT_OWN_ACCEPT_MINUTES,
  };
}

/**
 * @param {object} db
 * @return {Promise<object>} إعداداتٌ مُطبَّعة
 */
async function readConfig(db) {
  const [col, id] = CONFIG_DOC.split("/");
  const snap = await db.collection(col).doc(id).get();
  return normalizeConfig(snap.exists ? snap.data() : null);
}

/**
 * اختيارُ المزوّد. مواصلات بلا مفتاحٍ أو عنوانٍ ⇒ `null` (مُعطَّل عمليّاً
 * ويُقالُ ذلك في السجلّ) — لا سقوطَ صامتاً إلى المحاكي. وعنوانٌ ليس
 * `https://` كغيابِه: المفتاحُ الحاملُ يُرسَلُ في ترويسةِ كلِّ نداء، فلا
 * يَخرجُ على قناةٍ مكشوفةٍ ولو حفظَ الإعدادَ محرِّرٌ قديمٌ لا يَفحص.
 * @param {object} cfg إعداداتٌ مُطبَّعة
 * @param {{apiKey?:string}} secrets
 * @return {{name:string, api:object, cfg:object}|null}
 */
function selectProvider(cfg, secrets) {
  if (cfg.provider === "simulator") return {name: "simulator", api: simulatorProvider, cfg: {}};
  const apiKey = secrets && secrets.apiKey;
  if (!apiKey || !/^https:\/\//i.test(cfg.baseUrl)) return null;
  return {name: "mowasalat", api: mowasalatProvider, cfg: {baseUrl: cfg.baseUrl, apiKey}};
}

/**
 * مَن يُطلَبُ منه أوّلاً، ومَن يُحوَّلُ إليه، وخريطةُ المزوّدين بأسمائهم
 * (رحلةٌ قائمةٌ تُلغى عندَ **مزوّدِها هي** ولو تَغيّرتِ السياسةُ بعدَها).
 * @param {object} cfg إعداداتٌ مُطبَّعة
 * @param {{apiKey?:string}} secrets
 * @param {{name:string, api:object, cfg:object}} own مزوّدُ سائقي المؤسّسة
 * @return {{provider:object|null, fallback:object|null, partner:object|null, providers:object}}
 */
function resolveProviders(cfg, secrets, own) {
  const partner = selectProvider(cfg, secrets);
  const providers = {
    [own.name]: own,
    simulator: selectProvider({...cfg, provider: "simulator"}, secrets),
    mowasalat: selectProvider({...cfg, provider: "mowasalat"}, secrets),
  };
  if (cfg.dispatchPolicy === "own_only") return {provider: own, fallback: null, partner, providers};
  if (cfg.dispatchPolicy === "own_first") return {provider: own, fallback: partner, partner, providers};
  return {provider: partner, fallback: null, partner, providers};
}

/**
 * إلغاءُ رحلةِ ساقٍ عندَ مزوّدِها. مزوّدٌ لم يَعُد مهيّأً ⇒ فشلٌ يُنبَّهُ عنه،
 * لا سكوتٌ يَتركُ سيارةً في الطريقِ بلا طلب.
 * @param {object} deps
 * @param {object} l بياناتُ الساق
 * @return {Promise<boolean>} هل أُبلِغَ المزوّد
 */
async function cancelAtProvider(deps, l) {
  if (!l.provider_ride_id) return true;
  let p = deps.provider;
  if (deps.providers) {
    p = deps.providers[l.provider] || null;
    if (!p) return false;
  }
  if (!p) return true;
  try {
    return (await p.api.cancelRide(p.cfg, l.provider_ride_id)).ok;
  } catch (e) {
    console.warn(`[transport] cancelRide ${l.provider_ride_id} failed: ${e.message}`);
    return false;
  }
}

/**
 * ما يُقالُ للإدارةِ حين يَتعذّرُ إلغاءُ رحلةِ هذه الساق — من مزوّدِها هي
 * (`cancelFailedHint`)، أو null للنصِّ العامّ.
 * @param {object} deps
 * @param {object} l بياناتُ الساق
 * @return {string|null}
 */
function cancelFailedHintOf(deps, l) {
  const p = deps.providers ? deps.providers[l.provider] : deps.provider;
  return (p && p.cancelFailedHint) || null;
}

/**
 * @param {object} order
 * @param {string} leg
 * @return {object|null}
 */
function legOf(order, leg) {
  const t = order && order.transport;
  return t && t[leg] && typeof t[leg] === "object" ? t[leg] : null;
}

/**
 * @param {object|null} l
 * @return {boolean}
 */
function isLive(l) {
  return !!l && LIVE_STATES.includes(l.state);
}

/**
 * @param {object} order
 * @return {number|null} لحظةُ الموعدِ بالمللي، أو null
 */
function serviceMs(order) {
  const sd = order && order.service_date;
  if (!sd) return null;
  if (typeof sd.toMillis === "function") return sd.toMillis();
  if (typeof sd.getTime === "function") return sd.getTime();
  return null;
}

/**
 * هل حالةُ الطلبِ إلغاء؟ تعريفٌ واحدٌ يَقرؤه `decide` (متى تُلغى الرحلات) و
 * `legNeeded` (هل ما زالت الرحلةُ مطلوبة) — فلا يَختلفان على طلبٍ بعينِه.
 * @param {string|undefined} status
 * @return {boolean}
 */
function isCancelledStatus(status) {
  return status === "cancelled";
}

/**
 * هل ما زالت هذه الساقُ مطلوبةً للطلبِ **كما هو الآن**؟ نقيّ.
 *   "no"     الطلبُ أُلغي أو فُكَّ إسنادُه: لا رحلةَ له.
 *   "yes"    مطلوبة.
 *   "served" (الذهابُ وحدَه) الخدمةُ بدأت أو انتهت: العاملاتُ وصلن.
 *   "hold"   حالةٌ لا تُقرِّرُ شيئاً: لا تُمَسُّ الرحلةُ ولا تُعرَضُ ولا تُحوَّل.
 * @param {object|null|undefined} order
 * @param {string} leg
 * @return {string}
 */
function legNeeded(order, leg) {
  if (!order || isCancelledStatus(order.status) || !order.driver_id) return "no";
  if (leg === "outbound") {
    if (PRE_TRIP_STATUSES.includes(order.status) || order.status === "on_the_way") return "yes";
    if (order.status === "in_progress" || order.status === "completed") return "served";
    return "hold";
  }
  return order.status === "completed" ? "yes" : "hold";
}

/**
 * القرارُ الصِّرف: ما الذي يَستدعيه تغيُّرُ الطلب؟ نقيٌّ ليُختبَرَ جدولاً.
 * @param {object|null} before
 * @param {object|null} after
 * @param {number} nowMs
 * @return {Array<{type:string, leg?:string, replace?:boolean, legs?:string[]}>}
 */
function decide(before, after, nowMs) {
  const b = before || {};
  const liveLegsOf = (o) => LEGS.filter((l) => isLive(legOf(o, l)));
  if (!after) {
    const legs = liveLegsOf(b);
    return legs.length ? [{type: "cancel", legs}] : [];
  }
  const a = after;
  const hadDriver = !!b.driver_id;
  const hasDriver = !!a.driver_id;
  const driverChanged = hasDriver && (b.driver_id || null) !== a.driver_id;
  const bMs = serviceMs(b);
  const aMs = serviceMs(a);
  const dateChanged = bMs !== null && aMs !== null && bMs !== aMs;
  const cancelledNow = !isCancelledStatus(b.status) && isCancelledStatus(a.status);
  const driverRemoved = hadDriver && !hasDriver;
  const completedNow = b.status !== "completed" && a.status === "completed";

  // إلغاءٌ أو فكُّ إسناد: كلُّ رحلةٍ حيّةٍ تُلغى.
  if (cancelledNow || driverRemoved) {
    const legs = liveLegsOf(a);
    return legs.length ? [{type: "cancel", legs}] : [];
  }

  // إنجازٌ: رحلةُ عودةٍ واحدةٌ، إن كانت هناك عاملةٌ أصلاً.
  if (completedNow && hasDriver) {
    const ret = legOf(a, "return");
    if (!ret) return [{type: "request", leg: "return", replace: false}];
    return [];
  }

  // قبلَ التحرّك: ذهابٌ لطلبٍ مدفوعٍ مُسنَدٍ ذي موعد.
  if (hasDriver && a.is_paid === true && PRE_TRIP_STATUSES.includes(a.status) && aMs !== null) {
    const out = legOf(a, "outbound");
    const pickupMs = aMs; // الحدُّ الأدنى: لا نَطلبُ رحلةً لموعدٍ مضى
    if (pickupMs <= nowMs) return [];
    // لا رحلةَ أصلاً ⇒ تُطلَب (يَشملُ طلباً أُسنِدَ قبلَ تفعيلِ الميزة: أوّلُ
    // كتابةٍ بعدَ التفعيلِ تَطلبُها — المُشغّلُ يُصحّحُ نفسَه).
    if (!out) return [{type: "request", leg: "outbound", replace: false}];
    // هل تَغيّرَ ما بُنيت عليه الرحلة؟ يُقارَنُ بما سُجّل على الساقِ وقتَ
    // حجزِها، لا بقبلَ/بعدَ المُشغّل: إعادةُ تسليمِ الحدثِ نفسِه (قبلَ بلا
    // عاملة ⇒ بعدَ بعاملة) تَقعُ على ساقٍ حُجزت لهذه العاملةِ وهذا الموعدِ
    // فلا تُستبدَل. والساقُ القديمةُ بلا هذَين الحقلَين تَسقطُ إلى الفرق.
    const rebuilt = "for_driver_id" in out || "for_service_ms" in out ?
      (out.for_driver_id || null) !== a.driver_id || Number(out.for_service_ms) !== aMs :
      (driverChanged || dateChanged);
    // رحلةٌ انتهت (أُلغيت/فشلت) ثمّ تَغيّرَ ما بُنيت عليه ⇒ جيلٌ جديد.
    if (FINAL_STATES.includes(out.state) && rebuilt) {
      return [{type: "request", leg: "outbound", replace: false}];
    }
    // رحلةٌ حيّةٌ وتَغيّرَ ما بُنيت عليه ⇒ تُلغى وتُطلَبُ بديلتُها.
    if (isLive(out) && rebuilt) {
      return [{type: "request", leg: "outbound", replace: true}];
    }
  }
  return [];
}

/**
 * بناءُ طلبِ الرحلةِ بشكلِنا الداخليّ.
 * @param {object} order
 * @param {object} cfg إعداداتٌ مُطبَّعة (فيها hq)
 * @param {string} leg
 * @param {number} gen
 * @param {string} orderId
 * @param {number} nowMs
 * @return {object|null} null إن غابَ شرطٌ (مقرٌّ، موقعٌ، موعد)
 */
function buildRideRequest(order, cfg, leg, gen, orderId, nowMs) {
  if (!cfg.hq) return null;
  const loc = order.location;
  if (!loc || typeof loc.latitude !== "number" || typeof loc.longitude !== "number") return null;
  const code = order.code || orderId;
  const client = {lat: loc.latitude, lng: loc.longitude,
    label: `عميلة ${order.client_name || ""} — طلب #${code}`.replace(/\s+—/, " —")};
  const hq = {lat: cfg.hq.lat, lng: cfg.hq.lng, label: cfg.hq.label};
  let pickupMs;
  if (leg === "outbound") {
    const sMs = serviceMs(order);
    if (sMs === null) return null;
    pickupMs = sMs - cfg.leadMinutes * 60 * 1000;
  } else {
    pickupMs = nowMs;
  }
  const count = workerCount(order);
  return {
    reference: `${orderId}:${leg}:${gen}`,
    orderId, leg, gen, code, zoneName: String(order.zone_name || ""),
    pickup: leg === "outbound" ? hq : client,
    dropoff: leg === "outbound" ? client : hq,
    pickupAt: new Date(pickupMs).toISOString(),
    pickupMs,
    // قرارُ المالكِ (2026-10-31): لا اسمَ ولا جوّالَ للعاملة يَخرجُ إلى مواصلات —
    // العددُ وحدَه. العاملةُ لا دورَ لها في المسار ولا حسابَ تَستعمله.
    passengerCount: count,
    notes: `طلب زيارة #${code} — ${leg === "outbound" ? "ذهاب" : "عودة"}` +
      ` — ${count} ${count === 1 ? "عاملة" : "عاملات"} (${slots.orderHours(order)} س)`,
  };
}

/**
 * عددُ العاملاتِ في الطلب. الكادرُ عاملةٌ واحدة (تأكيدُ المالك 2026-10-31)،
 * والعددُ ما اختارته العميلةُ من باقاتِ الكوادرِ التي وضعتها الإدارة:
 * باقاتُ السكن `service_meta.crewCount`، وعاملاتُ المناسبات
 * `service_meta.workers`، ثمّ `worker_count` على الطلب (الحجزُ بالساعة —
 * ويُسعَّرُ به في `pricing.js`). قيمةٌ فاسدةٌ ⇒ تُتخطّى إلى التالي، وغيابُ
 * الكلِّ ⇒ ١ (لا رحلةَ بلا راكبة، والصفرُ ليس عدداً هنا).
 * @param {object} order
 * @return {number}
 */
function workerCount(order) {
  // مصدرٌ واحدٌ مع الحجز (`slots.orderWorkersNeeded`): العددُ المُرسَلُ إلى
  // مواصلات هو عددُ العاملاتِ المحجوزاتِ للطلب، لا نسخةً تُطابقُه.
  return slots.orderWorkersNeeded(order);
}

/**
 * حجزُ الجيلِ ذرّيّاً: يَكتبُ `requesting` ويُعيدُ الجيلَ الجديدَ والسابقَ،
 * أو null إن كانت رحلةٌ حيّةٌ قائمةً و`replace` كاذب (المُشغّلُ يُعادُ
 * إطلاقُه على كتاباتِنا نفسِها — فهذا ما يَمنعُ طلبَ الرحلةِ مرّتَين).
 * @param {object} db
 * @param {string} orderId
 * @param {string} leg
 * @param {boolean} replace
 * @param {string} providerName
 * @param {Date} now
 * @param {Function} [guard] شرطٌ على الساقِ القائمةِ يُفحَصُ **داخلَ المعاملة**
 *   (التحويلُ بعدَ المهلةِ لا يَخطفُ رحلةً قَبِلَها سائقٌ في اللحظةِ نفسِها)
 * @return {Promise<{gen:number, previous:object|null, order:object}|null>}
 */
async function claimLeg(db, orderId, leg, replace, providerName, now, guard) {
  const ref = db.collection("orders").doc(orderId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return null;
    const order = snap.data();
    const prev = legOf(order, leg);
    if (isLive(prev) && !replace) return null;
    if (guard && !guard(prev, order)) return null;
    // الجيلُ لا يُعادُ استعمالُه: ساقٌ أُعيدت إلى جيلٍ أسبق تَحملُ في `gen_seq`
    // أعلى ما حُجِز، والجديدُ فوقَه.
    const gen = Math.max((prev && Number(prev.gen)) || 0, (prev && Number(prev.gen_seq)) || 0) + 1;
    tx.update(ref, {
      [`transport.${leg}`]: {
        state: "requesting", gen, provider: providerName,
        reference: `${orderId}:${leg}:${gen}`, requested_at: now,
        // ما بُنيت عليه الرحلة — `decide` يُقارنُ بهما لا بقبلَ/بعدَ المُشغّل،
        // فإعادةُ تسليمِ حدثٍ قديمٍ لا تُولّدُ جيلاً جديداً.
        for_driver_id: order.driver_id || null,
        for_service_ms: serviceMs(order),
      },
    });
    return {gen, previous: prev, order};
  });
}

/**
 * حقولُ ساقٍ بمفاتيحِها المنقَّطة — لمن يَكتبُ الساقَ داخلَ معاملتِه هو.
 * @param {string} leg
 * @param {object} patch حقولٌ داخلَ `transport.{leg}`
 * @return {object}
 */
function legPatch(leg, patch) {
  const upd = {};
  for (const [k, v] of Object.entries(patch)) upd[`transport.${leg}.${k}`] = v;
  return upd;
}

/**
 * كتابةُ نتيجةٍ على جيلٍ بعينِه — إن تَغيّرَ الجيلُ في الأثناءِ لا يُكتَبُ شيء.
 * @param {object} db
 * @param {string} orderId
 * @param {string} leg
 * @param {number} gen
 * @param {object} patch حقولٌ داخلَ `transport.{leg}`
 * @return {Promise<boolean>} هل كُتب
 */
async function patchLeg(db, orderId, leg, gen, patch) {
  const ref = db.collection("orders").doc(orderId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return false;
    const cur = legOf(snap.data(), leg);
    if (!cur || Number(cur.gen) !== gen) return false;
    tx.update(ref, legPatch(leg, patch));
    return true;
  });
}

/**
 * تثبيتُ نتيجةِ الإنشاءِ الناجح. قد يَسبقُنا حدثٌ (سائقٌ قَبِلَ، أو ويب هوك)
 * والحالةُ ما زالت `requesting`، فلا تَرجِعُ الكتابةُ بحالةٍ تقدّمت ولا
 * تَطمسُ سائقَها.
 * @param {object} db
 * @param {string} orderId
 * @param {string} leg
 * @param {number} gen
 * @param {object} patch
 * @return {Promise<boolean>} هل الساقُ حيّةٌ على هذا الجيل — وإلّا فالرحلةُ يتيمةٌ وتُلغى
 */
async function settleCreated(db, orderId, leg, gen, patch) {
  const ref = db.collection("orders").doc(orderId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const cur = snap.exists ? legOf(snap.data(), leg) : null;
    if (!cur || Number(cur.gen) !== gen || ["cancelled", "failed"].includes(cur.state)) return false;
    const advanced = (STATE_RANK[cur.state] || 0) > (STATE_RANK[patch.state] || 0);
    const upd = {};
    for (const [k, v] of Object.entries(patch)) {
      if (advanced && (k === "state" || k === "driver")) continue;
      upd[`transport.${leg}.${k}`] = v;
    }
    tx.update(ref, upd);
    return true;
  });
}

/**
 * ردُّ الساقِ إلى رحلتِها السابقةِ بعدَ تحويلٍ لم يَتمّ. لا تُرَدُّ إلّا إن بقيت
 * كما حجزناها (`requesting` على جيلِنا) **و**الطلبُ ما زال له رحلة: طلبٌ أُلغي
 * ونحن ننتظرُ المزوّدَ لا تُعادُ له رحلةٌ حيّة — مُشغّلُ الإلغاءِ قرأَ الساقَ بلا
 * معرّفِ رحلةٍ فلن يُلغيَها هو — فتُكتَبُ ساقُنا `cancelled` في المعاملةِ نفسِها.
 * @param {object} db
 * @param {string} orderId
 * @param {string} leg
 * @param {number} gen الجيلُ الذي حجزناه
 * @param {object} previous الساقُ كما كانت قبلَ الحجز
 * @param {Date} now
 * @return {Promise<string>} "restored" | "unneeded" | "changed"
 */
async function restoreLeg(db, orderId, leg, gen, previous, now) {
  const ref = db.collection("orders").doc(orderId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const order = snap.exists ? snap.data() : null;
    const cur = legOf(order, leg);
    if (!cur || Number(cur.gen) !== gen || cur.state !== "requesting") return "changed";
    if (legNeeded(order, leg) === "no") {
      tx.update(ref, legPatch(leg, {state: "cancelled", last_event_at: now}));
      return "unneeded";
    }
    tx.update(ref, {[`transport.${leg}`]: {...previous, gen_seq: gen}});
    return "restored";
  });
}

/**
 * طلبُ رحلةٍ لساقٍ: حجزٌ ثمّ إلغاءُ السابقةِ (إن حيّة) ثمّ النداء. الفشلُ
 * يُكتَبُ `failed` **ويُنبَّهُ عنه** — لا دفنَ صامتاً (قاعدةُ `refund_engine`).
 *
 * وبـ`deps.keepPrevious` (والسابقةُ حيّةٌ ولها معرّفُ رحلة) يَنعكسُ الترتيب:
 * تَبقى السابقةُ حتى تَقومَ البديلة. قامت ⇒ تُلغى السابقةُ دائماً. تَعذّرت ⇒
 * تُرَدُّ الساقُ إليها ويُعادُ `{outcome: "kept", error, retryable}` — بلا
 * `failed` وبلا تنبيهٍ وبلا سلسلةِ بديل: المُنادي هو مَن يُخبِر.
 * @param {object} db
 * @param {string} orderId
 * @param {string} leg
 * @param {boolean} replace
 * @param {{cfg:object, provider:object, fallback?:object, providers?:object,
 *   keepPrevious?:boolean, queuePush:Function, now:Date}} deps
 * @param {Function} [guard] شرطُ `claimLeg`
 * @return {Promise<{outcome:string, gen?:number, error?:string, retryable?:boolean}>}
 *   outcome ∈ noop | requested | failed | superseded | kept
 */
async function requestLeg(db, orderId, leg, replace, deps, guard) {
  const {cfg, provider, queuePush, now} = deps;
  const claim = await claimLeg(db, orderId, leg, replace, provider.name, now, guard);
  if (!claim) return {outcome: "noop"};
  const {gen, previous, order} = claim;
  const code = order.code || orderId;
  const keep = deps.keepPrevious === true && isLive(previous) && !!previous.provider_ride_id;

  const dropPrevious = async () => {
    if (await cancelAtProvider(deps, previous)) return;
    await notifyCancelFailed(queuePush, orderId, code, leg, cancelFailedHintOf(deps, previous));
  };
  // وضعُ الإبقاء: البديلةُ تَعذّرت. تُرَدُّ الساقُ إلى السابقة؛ وإن تَغيّرت ونحن
  // ننتظر (أُلغيَ الطلبُ أو حُجِزَ جيلٌ آخر) فالسابقةُ يتيمةٌ وتُلغى.
  const giveBack = async (error, retryable) => {
    if (await restoreLeg(db, orderId, leg, gen, previous, now) === "restored") {
      return {outcome: "kept", gen, error, retryable};
    }
    await dropPrevious();
    return {outcome: "superseded", gen};
  };

  if (!keep && previous && isLive(previous)) await dropPrevious();

  const req = buildRideRequest(order, cfg, leg, gen, orderId, now.getTime());
  if (!req) {
    const why = !cfg.hq ? "لا موقعَ مقرٍّ في الإعدادات" :
      (!order.location ? "الطلب بلا موقع" : "الطلب بلا موعد");
    if (keep) return giveBack(why, false);
    await patchLeg(db, orderId, leg, gen, {state: "failed", error: why, last_event_at: now});
    await queuePush("ADMIN_BROADCAST", "تعذّر طلب رحلة التوصيل 🚐",
        `الطلب #${code}: لم تُطلب رحلة ${leg === "outbound" ? "الذهاب" : "العودة"} — ${why}.`,
        "admin_transport_alert", {orderId, leg}, ADMIN_ROLES).catch(() => {});
    return {outcome: "failed", gen};
  }

  let res;
  try {
    res = await provider.api.createRide(provider.cfg, req);
  } catch (e) {
    res = {ok: false, httpStatus: 0, rideId: null, status: null, result: {error: e.message}};
  }
  const refusal = (res.result && (res.result.message || res.result.error)) || "رفض المزوّد";
  if (!res.ok && keep) {
    // يُعادُ المحاولةُ لاحقاً فيما قد يَزول (شبكةٌ، مهلةٌ، ازدحامٌ، عطلُ خادم)،
    // لا فيما يَرفضُه المزوّدُ رفضاً (مفتاحٌ خاطئ، طلبٌ لا يَقبله).
    const http = Number(res.httpStatus) || 0;
    return giveBack(String(http > 0 ? `${refusal} (HTTP ${http})` : refusal).slice(0, 300),
        http === 0 || http === 429 || http >= 500);
  }
  if (!res.ok && deps.fallback) {
    // الأوّلُ تَعذّرَ (لا سائقَ نشطاً مثلاً) ولنا بديل: يُطلَبُ فوراً بلا
    // انتظارِ مهلةٍ لا معنى لها.
    console.warn(`[transport] ${provider.name} failed for ${orderId}/${leg} — handing over`);
    return requestLeg(db, orderId, leg, true, {...deps, provider: deps.fallback, fallback: null},
        (cur) => !!cur && Number(cur.gen) === gen && cur.state === "requesting");
  }
  if (!res.ok) {
    const err = `HTTP ${res.httpStatus}: ${refusal}`;
    await patchLeg(db, orderId, leg, gen, {
      state: "failed", error: String(err).slice(0, 300), pickup_at: new Date(req.pickupMs),
      last_event_at: now,
    });
    await queuePush("ADMIN_BROADCAST", "تعذّر طلب رحلة التوصيل 🚐",
        `الطلب #${code}: لم تُطلب رحلة ${leg === "outbound" ? "الذهاب" : "العودة"} من «${provider.label || provider.name}»` +
        ` — ${err}. احجزها يدويّاً أو أعد المحاولة من تفاصيل الطلب.`,
        "admin_transport_alert", {orderId, leg}, ADMIN_ROLES).catch(() => {});
    return {outcome: "failed", gen};
  }
  // البديلةُ قامت: السابقةُ تُلغى الآن أيّاً كان ما يَلي — لا رحلتانِ لساقٍ واحدة.
  if (keep) await dropPrevious();
  const d = res.result && res.result.driver;
  const settled = await settleCreated(db, orderId, leg, gen, {
    state: res.status || "requested",
    provider_ride_id: res.rideId,
    pickup_at: new Date(req.pickupMs),
    error: null,
    last_event_at: now,
    ...(d ? {driver: {name: String(d.name || ""), phone: String(d.phone || ""),
      plate: String(d.plate || "")}} : {}),
  });
  if (!settled) {
    // أُلغيَ الطلبُ أو استُبدِلَ الجيلُ ونحن ننتظرُ المزوّد: الإلغاءُ لم يَجِد
    // معرّفَ رحلةٍ ليُلغيَه، فلولا هذا لتَحرّكت سيارةٌ لطلبٍ أُلغي.
    const created = {provider: provider.name, provider_ride_id: res.rideId};
    if (!await cancelAtProvider(deps, created)) {
      await notifyCancelFailed(queuePush, orderId, code, leg, cancelFailedHintOf(deps, created));
    }
    return {outcome: "superseded", gen};
  }
  return {outcome: "requested", gen};
}

/**
 * @param {Function} queuePush
 * @param {string} orderId
 * @param {string} code
 * @param {string} leg
 * @param {string|null} [hint] ما يَقولُه مزوّدُ الرحلةِ عن إلغائها المتعذّر؛
 *   غيابُه ⇒ النصُّ العامّ (شريكٌ خارجيٌّ لا يُلغى عندَه إلّا بيدٍ)
 * @return {Promise<void>}
 */
async function notifyCancelFailed(queuePush, orderId, code, leg, hint) {
  const legAr = leg === "outbound" ? "الذهاب" : "العودة";
  await queuePush("ADMIN_BROADCAST", "تعذّر إلغاء رحلة التوصيل 🚐",
      hint ? `الطلب #${code}: تعذّر إلغاء رحلة ${legAr} — ${hint}` :
        `الطلب #${code}: لم يَقبل المزوّد إلغاء رحلة ${legAr} — ألغِها يدويّاً.`,
      "admin_transport_alert", {orderId, leg}, ADMIN_ROLES).catch(() => {});
}

/**
 * إلغاءُ السيقانِ الحيّة — تُكتَبُ `cancelled` حتى لو فشلَ النداء (الطلبُ
 * نفسُه أُلغي، فلا معنى لرحلةٍ «حيّة» عليه)، ويُنبَّهُ عن الفشل.
 *
 * ومستندٌ **حُذف** لا ساقَ فيه تُرقَّع، لكنّ رحلاتِه ما زالت قائمةً عندَ
 * مزوّديها: تُلغى مما كان عليه قبلَ الحذف (`gone`) — كانت الدالّةُ تَعودُ هنا
 * بلا شيءٍ فتَتحرّكُ سيارةٌ لطلبٍ لم يَعُد موجوداً.
 * @param {object} db
 * @param {string} orderId
 * @param {string[]} legs
 * @param {{provider:object|null, queuePush:Function, now:Date}} deps
 * @param {object|null} [gone] بياناتُ الطلبِ قبلَ حذفِه
 * @return {Promise<void>}
 */
async function cancelLegs(db, orderId, legs, deps, gone) {
  const {queuePush, now} = deps;
  const ref = db.collection("orders").doc(orderId);
  const snap = await ref.get();
  const order = snap.exists ? snap.data() : (gone || null);
  if (!order) return;
  for (const leg of legs) {
    const l = legOf(order, leg);
    if (!isLive(l)) continue;
    const ok = await cancelAtProvider(deps, l);
    if (snap.exists) {
      await patchLeg(db, orderId, leg, Number(l.gen), {state: "cancelled", last_event_at: now,
        ...(ok ? {} : {error: "تعذّر إبلاغ المزوّد بالإلغاء"})});
    }
    if (!ok) {
      await notifyCancelFailed(queuePush, orderId, order.code || orderId, leg, cancelFailedHintOf(deps, l));
    }
  }
}

/**
 * نقطةُ دخولِ المُشغّل.
 * @param {object} db
 * @param {{orderId:string, before:object|null, after:object|null}} change
 * @param {{cfg:object, provider:object|null, queuePush:Function, now:Date}} deps
 * @return {Promise<Array<object>>} ما نُفِّذ (للسجلّ وللاختبار)
 */
async function handleOrderChange(db, change, deps) {
  const {orderId, before, after} = change;
  const actions = decide(before, after, deps.now.getTime());
  const done = [];
  for (const act of actions) {
    if (act.type === "cancel") {
      await cancelLegs(db, orderId, act.legs, deps, after ? null : before);
      done.push({...act});
    } else if (act.type === "request") {
      if (!deps.cfg.enabled || !deps.provider) {
        done.push({...act, outcome: "disabled"});
        continue;
      }
      const r = await requestLeg(db, orderId, act.leg, act.replace, deps);
      done.push({...act, ...r});
    }
  }
  return done;
}

/**
 * تطبيقُ حدثٍ من الشريك (ويب هوك). المرجعُ يَحملُ الجيلَ، فحدثٌ عن جيلٍ
 * غيرِ الحيّ يُهمَل؛ وحدثٌ أدنى رتبةً من المكتوبِ لا يَرجِعُ به.
 * @param {object} db
 * @param {object} ev ناتجُ `mowasalat.parseWebhookEvent`
 * @param {{queuePush:Function, now:Date, GeoPoint?:Function, providerName?:string,
 *   join?:{read:Function, write:Function}}} deps `join` يَضُمُّ مستنداً ثانياً إلى
 *   المعاملةِ نفسِها (رحلةُ سائقِ المؤسّسة): `read` تُعيدُ سببَ رفضٍ أو null
 * @return {Promise<{applied:boolean, reason?:string, orderId?:string, leg?:string, state?:string,
 *   orderStatusTo?:string|null}>}
 */
async function applyRideEvent(db, ev, deps) {
  const {queuePush, now, GeoPoint} = deps;
  if (!ev || !ev.reference) return {applied: false, reason: "no_reference"};
  const parts = String(ev.reference).split(":");
  if (parts.length !== 3) return {applied: false, reason: "bad_reference"};
  const [orderId, leg, genStr] = parts;
  const gen = Number(genStr);
  if (!LEGS.includes(leg) || !Number.isInteger(gen)) return {applied: false, reason: "bad_reference"};
  if (!ev.status) return {applied: false, reason: "unknown_status"};

  const ref = db.collection("orders").doc(orderId);
  const out = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return {applied: false, reason: "no_order"};
    const order = snap.data();
    const cur = legOf(order, leg);
    if (!cur || Number(cur.gen) !== gen) return {applied: false, reason: "stale_gen"};
    if (cur.provider_ride_id && ev.rideId && cur.provider_ride_id !== ev.rideId) {
      return {applied: false, reason: "ride_mismatch"};
    }
    if (deps.providerName && cur.provider && cur.provider !== deps.providerName) {
      return {applied: false, reason: "provider_mismatch"};
    }
    if (FINAL_STATES.includes(cur.state)) return {applied: false, reason: "already_final"};
    if ((STATE_RANK[ev.status] || 0) < (STATE_RANK[cur.state] || 0)) {
      return {applied: false, reason: "regress"};
    }
    if (deps.join) {
      const refusal = await deps.join.read(tx, order);
      if (refusal) return {applied: false, reason: refusal};
    }
    const prevState = cur.state;
    const upd = {
      [`transport.${leg}.state`]: ev.status,
      [`transport.${leg}.last_event_at`]: now,
    };
    if (ev.driver && (ev.driver.name || ev.driver.phone)) upd[`transport.${leg}.driver`] = ev.driver;
    if (ev.etaMinutes !== null && ev.etaMinutes !== undefined) {
      upd[`transport.${leg}.eta_minutes`] = ev.etaMinutes;
    }
    if (!cur.provider_ride_id && ev.rideId) upd[`transport.${leg}.provider_ride_id`] = ev.rideId;
    // موقعُ السيارةِ ⇒ `driver_location` الذي تَقرؤه خريطةُ تتبّعِ العميلة —
    // على ساقِ الذهابِ الحيّةِ وحدَها (سيارةُ العودةِ لا تَعنيها).
    if (ev.location && leg === "outbound" && LIVE_STATES.includes(ev.status) && GeoPoint) {
      upd.driver_location = new GeoPoint(ev.location.lat, ev.location.lng);
      upd[`transport.${leg}.location`] = ev.location;
      upd.last_location_update = now;
    }
    // التطبيقُ هو المنسّق: رحلةُ الذهابِ تُحرّكُ حالةَ الطلبِ إلى الأمام.
    const prog = leg === "outbound" ? ORDER_PROGRESS_BY_RIDE[ev.status] : null;
    const orderStatusTo = prog && prog.from.includes(order.status) ? prog.to : null;
    if (orderStatusTo) {
      upd.status = orderStatusTo;
      upd.status_source = "transport";
      if (orderStatusTo === "on_the_way") upd.on_the_way_at = now;
      if (orderStatusTo === "in_progress") {
        upd.arrived_at = now;
        upd.start_time = now;
      }
    }
    tx.update(ref, upd);
    if (deps.join) deps.join.write(tx, order);
    return {applied: true, orderId, leg, state: ev.status, prevState, orderStatusTo,
      driverUid: order.driver_id || null, code: order.code || orderId};
  });
  if (!out.applied) return out;

  // إبلاغُ العاملةِ (حسابُ «السائق» في زيارة) بما يَعنيها، والإدارةِ بما يُعطّل.
  const legAr = leg === "outbound" ? "الذهاب" : "العودة";
  if (out.driverUid && ev.status === "accepted" && out.prevState !== "accepted") {
    const dn = ev.driver && ev.driver.name ? ` (${ev.driver.name}${ev.driver.plate ? " — " + ev.driver.plate : ""})` : "";
    await queuePush(out.driverUid, "تأكّدت رحلة " + legAr + " 🚐",
        `سيارة التوصيل لطلب #${out.code} مؤكّدة${dn}.`,
        "driver_transport", {orderId, leg}).catch(() => {});
  } else if (out.driverUid && ev.status === "arrived" && out.prevState !== "arrived") {
    await queuePush(out.driverUid, "وصلت سيارة التوصيل 🚐",
        `سيارة ${legAr} لطلب #${out.code} بانتظارك الآن.`,
        "driver_transport", {orderId, leg}).catch(() => {});
  }
  if (ev.status === "cancelled") {
    await queuePush("ADMIN_BROADCAST", "ألغى المزوّد رحلة التوصيل ⚠️",
        `الطلب #${out.code}: أُلغيت رحلة ${legAr} من جهة المزوّد — احجز بديلاً أو أعد المحاولة من تفاصيل الطلب.`,
        "admin_transport_alert", {orderId, leg}, ADMIN_ROLES).catch(() => {});
  }
  return {applied: true, orderId, leg, state: ev.status, orderStatusTo: out.orderStatusTo || null};
}

/**
 * مكنسةٌ: رحلةُ ذهابٍ لم تُقبَل والموعدُ على بُعدِ أقلَّ من ساعة ⇒ تنبيهٌ
 * إداريٌّ واحد. الاستعلامُ مدًى واحدٌ على `service_date` ثمّ ترشيحٌ محلّيٌّ
 * (لا فهرسَ مركَّباً — قاعدةُ المستودع)، والنافذةُ قصيرةٌ فلا تَمتلئ.
 * @param {object} db
 * @param {{queuePush:Function, now:Date, Timestamp:object}} deps
 * @return {Promise<number>} عددُ التنبيهات
 */
async function sweepUnacceptedRides(db, deps) {
  const {queuePush, now, Timestamp} = deps;
  const nowMs = now.getTime();
  const from = Timestamp.fromDate(new Date(nowMs - 60 * 60 * 1000));
  const to = Timestamp.fromDate(new Date(nowMs + 3 * 60 * 60 * 1000));
  const snap = await db.collection("orders")
      .where("service_date", ">=", from)
      .where("service_date", "<", to)
      .limit(200).get();
  let alerts = 0;
  for (const doc of snap.docs) {
    const o = doc.data();
    const out = legOf(o, "outbound");
    if (!out || !["requesting", "requested"].includes(out.state)) continue;
    if (out.alerted_unaccepted === true) continue;
    if (!PRE_TRIP_STATUSES.includes(o.status)) continue;
    const pickupMs = out.pickup_at && typeof out.pickup_at.toMillis === "function" ?
      out.pickup_at.toMillis() : (serviceMs(o) || 0);
    if (pickupMs - nowMs > UNACCEPTED_ALERT_MINUTES * 60 * 1000) continue;
    const okWrite = await patchLeg(db, doc.id, "outbound", Number(out.gen), {alerted_unaccepted: true});
    if (!okWrite) continue;
    await queuePush("ADMIN_BROADCAST", "رحلة توصيل لم تُقبل بعد ⏳",
        `الطلب #${o.code || doc.id}: رحلة الذهاب ما زالت بلا سائق والموعد قريب — تابع مع المزوّد أو احجز بديلاً.`,
        "admin_transport_alert", {orderId: doc.id, leg: "outbound"}, ADMIN_ROLES).catch(() => {});
    alerts++;
  }
  return alerts;
}

/**
 * الإنجازُ الآليُّ بالوقت: طلبٌ `in_progress` وصلت رحلةُ ذهابِه ومضت مدّتُه
 * من لحظةِ الوصولِ ⇒ `completed`. الكتابةُ تُحاكي ما يَكتبُه إكمالُ السائقِ
 * في `order_service.updateOrderStatus` (الحالةُ، `end_time`،
 * `rewards_handled_by: "server"` — مفتاحُ الجوائزِ وخصمِ الزيارة — وتحريرُ
 * مستندِ السائقِ بحارسِ المِلكيّةِ نفسِه)، فتَسري عليه المُشغّلاتُ القائمةُ
 * كلُّها بلا استثناء، ومنها `onOrderTransport` الذي يَطلبُ رحلةَ العودة.
 *
 * الاستعلامُ مساواةٌ واحدةٌ على `status` (لا فهرسَ مركَّباً) ثمّ ترشيحٌ
 * محلّيّ. مجموعةُ `in_progress` جمهورُ لحظةٍ لا تراكُم، فلا تَزدحمُ النافذة.
 * والشرطُ «ساقُ الذهابِ وصلت» هو ما يَحصُرُ الأثرَ في الطلباتِ التي يَقودُها
 * النقلُ: طلبٌ يُنفّذُه سائقٌ بشريٌّ بلا رحلةٍ لا تَمَسُّه.
 * @param {object} db
 * @param {{now:Date, Timestamp:object, FieldValue?:object}} deps
 * @return {Promise<number>} عددُ ما أُنجِز
 */
async function sweepAutoComplete(db, deps) {
  const {now, FieldValue} = deps;
  const nowMs = now.getTime();
  const snap = await db.collection("orders")
      .where("status", "==", "in_progress")
      .limit(200).get();
  let done = 0;
  for (const doc of snap.docs) {
    const o = doc.data();
    const out = legOf(o, "outbound");
    if (!out || !["arrived", "completed"].includes(out.state)) continue;
    if (o.is_paid !== true) continue;
    const arrived = o.arrived_at || o.start_time;
    const arrivedMs = arrived && typeof arrived.toMillis === "function" ? arrived.toMillis() :
      (arrived && typeof arrived.getTime === "function" ? arrived.getTime() : null);
    if (arrivedMs === null) continue;
    const dueMs = arrivedMs + slots.orderHours(o) * 60 * 60 * 1000;
    if (dueMs > nowMs) continue;

    const ref = db.collection("orders").doc(doc.id);
    const driverId = o.driver_id || null;
    const okWrite = await db.runTransaction(async (tx) => {
      const fresh = await tx.get(ref);
      if (!fresh.exists || fresh.data().status !== "in_progress") return false;
      const driverRef = driverId ? db.collection("drivers").doc(driverId) : null;
      const driverSnap = driverRef ? await tx.get(driverRef) : null;
      tx.update(ref, {
        status: "completed",
        end_time: now,
        completed_at: now,
        rewards_handled_by: "server",
        completed_by: AUTO_COMPLETED_BY,
        status_source: "transport",
      });
      if (driverSnap && driverSnap.exists) {
        const dCur = driverSnap.data().current_order_id;
        const owns = dCur === null || dCur === undefined || dCur === "" || dCur === doc.id;
        const du = {};
        if (owns) {
          du.current_order_id = null;
          du.is_available = true;
        }
        if (FieldValue) du.completed_orders_count = FieldValue.increment(1);
        if (Object.keys(du).length) tx.update(driverRef, du);
      }
      return true;
    });
    if (okWrite) done++;
  }
  return done;
}

module.exports = {
  CONFIG_DOC,
  LEGS,
  LIVE_STATES,
  FINAL_STATES,
  PRE_TRIP_STATUSES,
  DEFAULT_LEAD_MINUTES,
  UNACCEPTED_ALERT_MINUTES,
  ADMIN_ROLES,
  ORDER_PROGRESS_BY_RIDE,
  AUTO_COMPLETED_BY,
  DISPATCH_POLICIES,
  DEFAULT_OWN_ACCEPT_MINUTES,
  UNDERWAY_STATES,
  simulatorProvider,
  mowasalatProvider,
  normalizeConfig,
  readConfig,
  selectProvider,
  resolveProviders,
  legOf,
  isLive,
  legNeeded,
  decide,
  buildRideRequest,
  workerCount,
  claimLeg,
  legPatch,
  patchLeg,
  requestLeg,
  cancelLegs,
  handleOrderChange,
  applyRideEvent,
  sweepUnacceptedRides,
  sweepAutoComplete,
};
