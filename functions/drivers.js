"use strict";

// أهلية السائق للإسناد — **قاعدة واحدة في موضع واحد** (قابلة للاختبار عبر
// `node test/drivers.test.js`، على نسق pricing.js و capacity.js).
//
// ═══ لماذا مُوحَّدت ═══
//
// القاعدة (H3) أن مستند `drivers/{id}` لا يُسنَد إليه طلب إلا إذا كان `id` حسابَ
// دخولٍ حقيقياً بدور سائق في `users/{id}`. سببها أن **معرّف مستند السائق قد لا
// يكون uid**: لوحة الويب كانت تُنشئ السائق بـ`addDoc` — مستند `drivers` بمعرّف
// عشوائي، بلا حساب Auth وبلا `users/{uid}` (انظر التعليق في
// `admin_panel/src/pages/Drivers.tsx`). أُصلح التوفير، **والمستندات القديمة
// باقية في القاعدة**.
//
// وإسناد طلبٍ لأحدها يُخفيه عن الجميع: تطبيق السائق وقواعد Firestore كلاهما
// يربط برؤية الطلب `request.auth.uid == resource.data.driver_id`
// (`firestore.rules:171`). فالطلب **مدفوع**، ويظهر للعميل «تم تعيين سائق»،
// ولا سائق يراه أبداً — لا رفضاً ولا تأخيراً، بل اختفاءً.
//
// والفئة الثانية: اللوحة تكتب `users/{uid}.role = staffType`، وقد يكون كادر
// تنظيف لا سائق توصيل. له حساب يعمل، لكنه ليس من يُسنَد إليه الطلب.
//
// ═══ وكانت القاعدة في موضعين من أربعة ═══
//
// تُفرَض في `_findFreeDriverForSlot` (المُسنِد الآلي) وفي `getHourlyAvailability`
// (عدّاد السعة — **يجب** أن يطابق المُسنِد: عدّادٌ يفوق ما يقبله المُسنِد كان
// يُظهر يوماً «متاحاً» فيدفع العميل ثم لا يجد المُسنِد سائقاً فيعلق الطلب حتى
// الاسترداد الآلي، وهذه حادثةٌ وقعت فعلاً وموثَّقة في تعليق العدّاد).
//
// ولا تُفرَض في `approveAndAssignOrder` ولا `rescheduleAssignedOrder` — وهما
// **المسارَان اللذان يستعملهما الأدمن بيده** للكنب والمكيفات والمتجر. فالمسار
// الآلي محصَّن والمسار اليدوي مكشوف. هذا ما يفعله التكرار: تُضاف القاعدة حيث
// ظهر العَرَض، ويُنسى الموضع الآخر الذي يحتاجها.
//
// فصارت هنا دالةً واحدة ينادونها الأربعة، و`test/drivers.test.js` يثبّت ذلك.

// ═══ مَن يُسنَدُ إليه الطلبُ: كادرُ التنظيف لا السائق (قرارُ المالك 2026-10-31) ═══
//
// نقلُ العاملاتِ كلُّه صارَ عبر «مواصلات» (`transport.js`)، وحُذِفَ سائقو
// المؤسسة. فالسعةُ عددُ العاملاتِ المتوفّرات، والطلبُ يُحجَزُ لعاملةٍ غيرِ
// مشغولة — وهي ما تُسجّلُه لوحةُ التحكّمِ بنوعِ «كادر تنظيف» (`worker`) في
// `drivers/{id}` و`users/{id}`. الأسماءُ (`hasDriverRole`، `drivers/`) باقيةٌ
// كما هي لأنّ المجموعةَ والحرّاسَ مبنيّةٌ عليها؛ المعنى هو ما تَغيّر.
// والسائقُ (`driver`) لم يَعُد يُعَدُّ ولا يُحجَز: بقاؤه يَنفخُ السعةَ بمن لا
// يُنظِّف، ويَحجزُ طلباً لمن لا يَحضُره.

// المحجوزون على الطلب (`driver_id` ثمّ `worker_ids`) من موضعِهم الواحد.
const {orderWorkerIds} = require("./slots");

/** دورُ مَن يُسنَدُ إليه الطلبُ في `users/{id}` — `staff_role` هو الدور الحقيقي ثم `role` احتياطاً. */
const DRIVER_ROLE = "worker";

/**
 * هل مستند `users/{id}` يحمل دور سائق؟
 *
 * `staff_role` هو الدور الفعلي (الكادر يحمل `role:'admin'` + `staff_role`)،
 * و`role` احتياطٌ للحسابات المُهيَّأة قديماً — نفس ترتيب `getUserRole()` في
 * القواعد وفي `_assertAdmin`.
 * @param {object|null|undefined} userData بيانات `users/{id}`، أو null إن لم يوجد
 * @return {boolean}
 */
function hasDriverRole(userData) {
  if (!userData) return false;
  return (userData.staff_role || userData.role) === DRIVER_ROLE;
}

/**
 * هل مستند `drivers/{id}` نشط؟
 *
 * الغياب يعني نشطاً (`!== false` لا `=== true`): المستندات القديمة بلا الحقل،
 * واعتبارها غير نشطة كان يُفرِغ الأسطول.
 * @param {object|null|undefined} driverData بيانات `drivers/{id}`
 * @return {boolean}
 */
// ═══ وعلَمانِ يُعطّلانِ، وهذا القارئُ كان يَعرفُ واحداً (2026-10-06) ═══
//
// حالةُ تعطيلِ السائقِ يَحملُها حقلانِ: `is_active` و`is_suspended` —
// تطبيقُ الإدارةِ كان يَكتبُ الأوّلَ ولوحةُ الويبِ الثاني، **فمستنداتُ
// الإنتاجِ تَحملُ هذا أو ذاك** (أُصلِحَ الكاتبانِ فصارا يَكتبانِ كليهما،
// والقديمُ باقٍ). و`unassignJobsOnDriverDisable` يَقرأُ **أيَّهما كفى**
// (`is_active === false || is_suspended === true`)، وهذا القارئُ كان
// `is_active` وحدَه.
//
// فسائقٌ حالتُه `{is_suspended: true, is_active: true}`:
//   ١. أُطلِقَ عند وَسمِه فأُلغيَ إسنادُ مهامِّه (عادت `pending`)؛
//   ٢. **وهو «قابلٌ للإسناد» عند هذا القارئ** — فمكنسةُ
//      `sweepUnassignedPaidOrders` (كلَّ خمسِ دقائق) أو `approveAndAssignOrder`
//      تُعيدُ العملَ إليه.
// أي أنّ إجراءَ المالكِ يُنقَضُ بصمت: اللوحةُ تَعرضُه «موقوفاً» ويَستمرُّ
// يَستقبلُ المهامّ. والقراءةُ هنا **تَضييقٌ بحتٌ** (تُعطّلُ أكثرَ ولا
// تُجيزُ أقلَّ)، و`is_suspended` لا يَكتبُه في المستودعِ كلِّه إلّا إجراءُ
// الإيقافِ الإداريُّ — فلا طريقَ لتعطيلٍ غيرِ مقصود.
function isActiveDriverDoc(driverData) {
  if (!driverData) return false;
  return driverData.is_active !== false && driverData.is_suspended !== true;
}

/**
 * **القاعدة**: هل يجوز إسناد طلب إلى هذا السائق؟ نشطٌ **و** حسابُ دخولٍ بدور سائق.
 *
 * لا تُدرِج الانشغال الزمني: السعة تعدّ المجموع والمُسنِد يستثني المشغول، وهما
 * سؤالان مختلفان عن هذا السؤال الواحد.
 * @param {object|null|undefined} driverData بيانات `drivers/{id}`
 * @param {object|null|undefined} userData بيانات `users/{id}` (null إن لم يوجد)
 * @return {boolean}
 */
function isAssignableDriver(driverData, userData) {
  if (isPoolWorkerDoc(driverData)) return isActiveDriverDoc(driverData);
  return isActiveDriverDoc(driverData) && hasDriverRole(userData);
}

// ═══ وسائقُ النقلِ سؤالٌ آخر (طلبُ المالكِ 2026-12-25) ═══
//
// عادَ للمؤسّسةِ سائقون يَنقلون العاملاتِ إلى جانبِ مواصلات. دورُهم `driver`
// وتُعرَضُ عليهم **رحلاتٌ** (`fleet.js`) لا طلبات: الطلبُ يُحجَزُ للعاملةِ
// كما هو، والسعةُ عددُ العاملاتِ كما هي — فلا يَدخلون `isAssignableDriver`.
//
// والهويّةُ **شرطانِ معاً**: تصنيفُ مستندِ الكادرِ (`drivers/{id}.type`) ودورُ
// حسابِ الدخول (`users/{id}`). كانت القاعدةُ تَقرأُ الدورَ وحدَه، وشاشةُ
// الكادرِ تُعدِّلُ `type` بلا أن تَمسَّ الدور — فحسابٌ صُنِّفَ «عاملة» يَظلُّ
// يَرى الرحلاتِ، وآخرُ صُنِّفَ «سائق» لا يَراها. الاختلافُ يُغلَقُ على الرفض:
// مستندٌ بلا `type` أو بتصنيفٍ يُخالفُ دورَ حسابِه ليس سائقَ نقل. والتصنيفُ
// يُثبَّتُ عندَ إنشاءِ الحساب.

/** دورُ سائقِ النقلِ في `users/{id}`، وتصنيفُه في `drivers/{id}.type`. */
const TRANSPORT_DRIVER_ROLE = "driver";

/**
 * هل يَقبلُ هذا الحسابُ رحلاتِ النقل؟ نشطٌ **و** مُصنَّفٌ سائقاً في مستندِ
 * الكادر **و** حسابُ دخولٍ بدورِ سائق. غيابُ أيٍّ من الثلاثةِ ⇒ لا.
 * @param {object|null|undefined} driverData بيانات `drivers/{id}`
 * @param {object|null|undefined} userData بيانات `users/{id}`
 * @return {boolean}
 */
function isActiveTransportDriver(driverData, userData) {
  return isActiveDriverDoc(driverData) &&
    driverData.type === TRANSPORT_DRIVER_ROLE && !!userData &&
    (userData.staff_role || userData.role) === TRANSPORT_DRIVER_ROLE;
}

// ═══ ومَن يُحذَفُ حسابُه من شاشةِ الكادر ═══
//
// `deleteDriverAccount` يَحذفُ حسابَ الدخولِ نفسَه (Auth و`users`) لأيِّ معرّفٍ
// له مستندٌ في `drivers`. والقواعدُ تُجيزُ لمديرِ الطلباتِ كتابةَ `drivers/{id}`
// بأيِّ معرّف، وتَحصُرُ حذفَ `users` في المديرِ العامّ — فمستندُ كادرٍ يُكتَبُ
// بمعرّفِ عميلةٍ أو مديرٍ ثمّ «يُحذَفُ» كان يَمحو حساباً ليس للكادر: صلاحيّةٌ
// أوسعُ من القواعد. فالسؤالُ يُسألُ عن **حسابِ الدخول** لا عن مستندِ الكادر:
// المستندُ يَكتبُه السائلُ نفسُه فلا يَشهدُ على شيء، و`users/{id}.role` لا
// يُغيِّرُه في القواعدِ إلّا المديرُ العامّ.

/** أدوارُ الكادرِ الميدانيِّ في `users/{id}`: العاملةُ وسائقُ النقل. */
const FIELD_STAFF_ROLES = [DRIVER_ROLE, TRANSPORT_DRIVER_ROLE];

/**
 * هل يَجوزُ حذفُ حسابِ الدخولِ وراءَ مستندِ كادرٍ من شاشةِ الكادر؟
 *
 * بوجودِ `users/{id}`: دورُه الفعليُّ (`staff_role` ثمّ `role`، كما في
 * `_assertAdmin`) دورُ كادرٍ ميدانيّ، ولا مستندَ له في `admins` — القواعدُ
 * تَعُدُّ وجودَه إدارةً أيّاً كان الدور. فالعميلةُ والإداريُّ والدورُ الذي لا
 * نعرفُه لا يُحذَفون من هنا لأحد.
 *
 * وبغيابِه (ولا `admins`) ⇒ نعم: مستندٌ قديمٌ أُضيفَ من اللوحةِ بلا حساب، أو
 * سائقٌ قديمٌ بلا سجلِّ دور — وهما ما وُجِدَ الحذفُ لتنظيفِه. ولا يُضيَّقُ هذا
 * الفرعُ بحارسٍ يُوهِم: القواعدُ تُجيزُ لمديرِ الطلباتِ أن يُنشئَ `users/{id}`
 * بدورِ سائقٍ لمعرّفٍ لا سجلَّ له، فأيُّ شرطٍ هنا يُجتازُ بتلك الكتابة.
 * @param {object|null|undefined} userData بيانات `users/{id}` (null إن غاب)
 * @param {boolean} hasAdminDoc هل يوجد `admins/{id}`؟
 * @return {boolean}
 */
function isDeletableStaffAccount(userData, hasAdminDoc) {
  if (hasAdminDoc) return false;
  if (!userData) return true;
  return FIELD_STAFF_ROLES.includes(userData.staff_role || userData.role);
}

// ═══ ما يُرسِلُه الكادرُ الميدانيُّ إلى غيرِه عبر طابورِ الإشعارات ═══
//
// مُعالِجُ `notification_triggers` يَثِقُ بكلِّ كاتبٍ دورُه في `users/{id}` غيرُ
// «عميل»: يُخاطِبُ أيَّ مستخدم، ويَبثُّ للإدارة، ويُرسِلُ بريداً من نطاقِ المنشأة —
// **بعنوانٍ ونصٍّ من اختيارِه**. وذلك مقاسُ الإدارة. أمّا العاملةُ وسائقُ النقلِ
// فحسابانِ على هاتفٍ شخصيّ، وكلُّ ما يُرسِلُه تطبيقُهما إلى غيرِهما اثنانِ لا
// ثالثَ لهما: «السائق يقترب» إلى عميلةِ طلبٍ مُسنَدٍ إلى المُرسِل، و«تحديث
// ميداني» إلى الإدارة — وسائقُ النقلِ لا يُرسِلُ منهما شيئاً (إشعاراتُ رحلتِه
// يَكتبُها الخادم). فالثقةُ على قدرِ ذلك: النوعانِ وحدَهما، والأوّلُ مربوطٌ
// بالطلب، **والنصُّ يَكتبُه الخادم** (المُرسِلُ يُسمّي الحدثَ ولا يَصوغُ ما
// يَقرؤه غيرُه)، ولا بريدَ إلى غيرِه.

const ADMIN_BROADCAST = "ADMIN_BROADCAST";

/** نوعا إشعارِ الكادرِ الميدانيِّ إلى غيرِه — كما يَكتبُهما التطبيق. */
const FIELD_NOTICE_TYPES = Object.freeze({
  near: "driver_near",
  admin: "admin_driver_update",
});

/** نصوصُ النوعَين — نسخةُ الخادمِ ممّا في التطبيق، والحارسُ يُطابقُهما. */
const FIELD_NOTICE_TEXT = Object.freeze({
  nearTitle: "السائق يقترب! 🚙",
  nearBody: "السائق أصبح على بعد أقل من 2 كم من موقعك. استعد لاستلام الخدمة.",
  adminTitle: "تحديث ميداني 📡",
  adminActions: Object.freeze({
    accepted: "قبل المهمة 🚚",
    started: "بدأ العمل 🛠️",
    completed: "أتم المهمة ✨",
  }),
});

/**
 * منزلةُ كاتبِ الإشعارِ من سجلِّه: `"staff"` إدارةٌ بثقتِها كما كانت،
 * `"field"` كادرٌ ميدانيٌّ بنوعَيه وحدَهما، `"none"` لا ثقة.
 *
 * لا تُوسِّعُ ما كان: مَن لم يَكن موثوقاً بـ`role` (غائبٌ أو «عميل») يَبقى
 * `"none"`. ثمّ تُضيِّق بالدورِ الفعليِّ (`staff_role` ثمّ `role`، وهو ما
 * تَقرؤه القواعد): ميدانيٌّ ⇒ `"field"`، و«عميل» ⇒ `"none"`.
 * @param {object|null|undefined} userData بيانات `users/{id}`
 * @return {"staff"|"field"|"none"}
 */
function staffSenderTier(userData) {
  if (!userData) return "none";
  const r = userData.role;
  if (r == null || r === "client") return "none";
  const effective = userData.staff_role || r;
  if (effective === "client") return "none";
  return FIELD_STAFF_ROLES.includes(effective) ? "field" : "staff";
}

/**
 * الإشعارُ الذي يَحقُّ لكادرٍ ميدانيٍّ أن يُرسِلَه إلى غيرِه — **بنصِّ الخادم** —
 * أو `null` إن لم يكن طلبُه أحدَ النوعَين.
 *
 * لا تَأخذُ عنوانَ المُرسِلِ ولا نصَّه أصلاً: ما لا يَدخلُ لا يَخرج. ومن بياناتِه
 * تَأخذُ الحالةَ (من ثلاثٍ معروفة) ورمزَ الطلبِ (حروفٌ وأرقامٌ فقط) ومعرّفَ
 * الطلب، والاسمُ يُقرأ من سجلِّ الكادرِ الذي لا يَكتبُ صاحبُه اسمَه.
 * @param {object} q
 * @param {string} q.senderUid معرّفُ الكاتب (`createdBy`، والقواعدُ تَربطُه بالمصادقة)
 * @param {*} q.toUid المستلِم
 * @param {*} q.type نوعُ الإشعار
 * @param {object|null|undefined} q.data بياناتُ الطلبِ كما كتبَها المُرسِل
 * @param {object|null|undefined} q.order بياناتُ `orders/{data.orderId}` (null إن غاب)
 * @param {*} q.senderName اسمُ المُرسِلِ من `drivers/{senderUid}`
 * @return {{title: string, body: string, data: object}|null}
 */
function fieldStaffNotice({senderUid, toUid, type, data, order, senderName}) {
  if (typeof senderUid !== "string" || !senderUid) return null;
  const d = (data && typeof data === "object") ? data : {};
  if (toUid === ADMIN_BROADCAST) {
    if (type !== FIELD_NOTICE_TYPES.admin) return null;
    const actions = FIELD_NOTICE_TEXT.adminActions;
    if (typeof d.status !== "string" ||
        !Object.prototype.hasOwnProperty.call(actions, d.status)) return null;
    const code = String(d.code == null ? "" : d.code)
        .replace(/[^0-9A-Za-z_-]/g, "").slice(0, 40);
    const name = (typeof senderName === "string" ? senderName : "")
        .replace(/\s+/g, " ").trim().slice(0, 40);
    return {
      title: FIELD_NOTICE_TEXT.adminTitle,
      body: `السائق ${name || "—"} ${actions[d.status]} للطلب #${code || "—"}.`,
      data: {code, status: d.status, driver: name},
    };
  }
  if (type !== FIELD_NOTICE_TYPES.near) return null;
  if (typeof toUid !== "string" || !toUid || toUid === senderUid) return null;
  if (typeof d.orderId !== "string" || !d.orderId) return null;
  if (!order || order.client_id !== toUid) return null;
  if (!orderWorkerIds(order).includes(senderUid)) return null;
  return {
    title: FIELD_NOTICE_TEXT.nearTitle,
    body: FIELD_NOTICE_TEXT.nearBody,
    data: {orderId: d.orderId},
  };
}

// ═══ العاملاتُ عددٌ تَضبطُه الإدارة (قرارُ المالك 2026-10-31) ═══
//
// الإدارةُ لا تُسجّلُ العاملاتِ بأسمائهنّ: تَضعُ **رقماً** — عددَ العاملاتِ
// (`system_configs/hourly_settings.workers_count`) — وتُعدّلُه. والخادمُ
// يُجسِّدُ الرقمَ مستنداتٍ في `drivers/` (`pool_worker_1..N`، `pool: true`)
// فيَعملُ عليها كلُّ ما بُنيَ على المستندات بلا تغيير: المُسنِدُ وعدّادُ
// السعةِ وفحوصُ التعارضِ ومنتقيا الأدمن والنقل. ولا حسابَ دخولٍ لها ولا
// `users/{id}` — فلا يُشترطُ هنا، بخلافِ الكادرِ المسجَّلِ بحسابه. وقاعدةُ
// «الطلبُ لا يُرى إلّا لصاحبِ driver_id» لا تَعني شيئاً هنا: العاملةُ لا
// تَستعملُ التطبيق، والطلبُ تَراه الإدارةُ والعميلة.

/** بادئةُ معرّفاتِ مستنداتِ العاملاتِ المُجسَّدة من العدد. */
const POOL_WORKER_PREFIX = "pool_worker_";

/**
 * هل المستندُ عاملةٌ مُجسَّدةٌ من العدد؟ العلَمُ **و**الدورُ معاً: علَمٌ وحدَه
 * على مستندِ سائقٍ لا يَجعلُه قابلاً للإسنادِ بلا حساب.
 * @param {object|null|undefined} driverData
 * @return {boolean}
 */
function isPoolWorkerDoc(driverData) {
  return !!driverData && driverData.pool === true && driverData.role === DRIVER_ROLE;
}

/**
 * عددُ العاملاتِ من الإعداد: صحيحٌ من ٠ إلى ٢٠٠، وغيرُه ⇒ null (لا تغيير).
 * الصفرُ عددٌ مقصود (إيقافُ الحجز)، لا غياب.
 * @param {*} raw
 * @return {number|null}
 */
function poolSize(raw) {
  if (raw === null || raw === undefined || raw === "") return null;
  const n = Number(raw);
  return Number.isInteger(n) && n >= 0 && n <= 200 ? n : null;
}

/**
 * ما يَلزمُ كتابتُه ليُطابقَ الأسطولُ المُجسَّدُ العددَ — نقيّ.
 * الأوائلُ حتى N نشطات، وما بعدَها يُوقَف (لا يُحذف: طلباتٌ قديمةٌ تُشيرُ إليه،
 * والإيقافُ يُطلِقُ فكَّ إسنادِ مهامِّه القادمة).
 * @param {number} n العددُ المطلوب
 * @param {Object<string, object>} existing بياناتُ المستنداتِ الموجودة بمعرّفاتها
 * @return {Array<{id:string, data:object}>}
 */
function poolSyncPlan(n, existing) {
  const ex = existing || {};
  const plan = [];
  const ids = new Set(Object.keys(ex));
  for (let i = 1; i <= n; i++) ids.add(`${POOL_WORKER_PREFIX}${i}`);
  const idx = (id) => Number(id.slice(POOL_WORKER_PREFIX.length));
  for (const id of [...ids].filter((x) => x.startsWith(POOL_WORKER_PREFIX)).sort((a, b) => idx(a) - idx(b))) {
    const i = idx(id);
    const want = i <= n;
    const cur = ex[id];
    if (want) {
      if (cur && cur.is_active !== false && cur.is_suspended !== true &&
          cur.pool === true && cur.role === DRIVER_ROLE) continue;
      plan.push({id, data: {
        name: `عاملة ${i}`, role: DRIVER_ROLE, type: DRIVER_ROLE, pool: true,
        is_active: true, is_suspended: false, status: "available",
      }});
    } else if (cur && cur.is_active !== false) {
      plan.push({id, data: {is_active: false}});
    }
  }
  return plan;
}

/**
 * سبب عدم الأهلية — رسالة عربية للأدمن، أو null إن كان مؤهَّلاً.
 *
 * تُفصِّل لأن المسار اليدوي يحتاج أن **يقول للأدمن ما العمل**، لا أن يرفض بصمت.
 * @param {object|null|undefined} driverData بيانات `drivers/{id}`
 * @param {object|null|undefined} userData بيانات `users/{id}` (null إن لم يوجد)
 * @return {string|null}
 */
function assignabilityProblem(driverData, userData) {
  if (!driverData) return "العاملة غير موجودة";
  if (!isActiveDriverDoc(driverData)) return "العاملة غير نشطة";
  if (isPoolWorkerDoc(driverData)) return null;
  if (!userData) {
    return "هذه العاملة بلا حساب في النظام — إسناد الطلب إليها يُخفيه عن الجميع. " +
      "سجّلها من «إضافة كادر» بنوع «كادر تنظيف» أو اختر غيرها.";
  }
  if (!hasDriverRole(userData)) {
    return "هذا الحساب ليس كادر تنظيف — الطلبات تُسنَد للعاملات وحدهنّ " +
      "(السائق تُعرض عليه الرحلات لا الطلبات). اختر عاملة، " +
      "أو أنشئ له حساباً جديداً بالتصنيف الصحيح.";
  }
  return null;
}

/**
 * يقسّم مصفوفة إلى قطع — لأن `getAll` نداءٌ واحد لكن حجم الطلب محدود.
 * @param {Array<*>} arr
 * @param {number} size
 * @return {Array<Array<*>>}
 */
function chunk(arr, size) {
  const out = [];
  for (let i = 0; i < (arr || []).length; i += size) {
    out.push(arr.slice(i, i + size));
  }
  return out;
}

/** حجم قطعة `getAll` — نداءٌ واحد لكل قطعة بدل نداءٍ لكل مستند. */
const GET_ALL_CHUNK = 300;

module.exports = {
  DRIVER_ROLE,
  TRANSPORT_DRIVER_ROLE,
  isActiveTransportDriver,
  FIELD_STAFF_ROLES,
  isDeletableStaffAccount,
  FIELD_NOTICE_TYPES,
  FIELD_NOTICE_TEXT,
  staffSenderTier,
  fieldStaffNotice,
  POOL_WORKER_PREFIX,
  isPoolWorkerDoc,
  poolSize,
  poolSyncPlan,
  GET_ALL_CHUNK,
  hasDriverRole,
  isActiveDriverDoc,
  isAssignableDriver,
  assignabilityProblem,
  chunk,
};
