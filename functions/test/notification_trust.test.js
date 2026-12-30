"use strict";

// ثقةُ طابورِ الإشعارات — تشغيل: node test/notification_trust.test.js (ضمن npm test).
//
// ═══ الثغرة ═══
//
// `processNotificationTriggers` كان يَحسبُ الثقةَ هكذا:
//
//     let senderIsTrusted = trigger.createdBy === "server";
//
// و`createdBy` **حقلٌ يَكتبه العميل**: قاعدةُ `notification_triggers` كانت
// `allow create: if isLoggedIn()` بلا أيِّ قيدٍ على الحقول. فأيُّ مستخدمٍ
// مسجَّلٍ يَكتب `createdBy: "server"` فيُعَدُّ موثوقاً ويَتخطّى الحارسَ كلَّه:
//
//   * إشعارُ Push **وسجلٌّ داخلَ التطبيق** بعنوانٍ ونصٍّ من اختيارِه إلى أيِّ
//     ضحيّةٍ، باسمِ «زيارة» — وهو التصيّدُ الذي كُتب الحارسُ لمنعِه حرفيّاً
//     (تعليقُه يقول ذلك).
//   * بثٌّ إداريٌّ مزيَّفٌ لكلِّ الموظّفين (`toUid: "ADMIN_BROADCAST"`).
//   * بريدٌ من نطاقِ المنشأةِ إلى **أيِّ عنوان**: `recipientEmail` يُقرأ من
//     المستند — أي مُرحِّلُ بريدٍ مفتوح. والمرفقاتُ تَمرُّ بالمسارِ نفسِه
//     (انظر `attachments.test.js`).
//
// ═══ الإصلاح: الثقةُ من المجموعةِ لا من حقل ═══
//
// لا تستطيع الدالّةُ التمييزَ بين كاتبٍ وكاتبٍ من محتوى المستند — الذي
// يُميّزُهما هو **مَن كتب**، ولا تَعرفُه إلّا القواعد. فالفصلُ بالمجموعة:
// `notification_queue` **بلا قاعدةِ مطابقةٍ في firestore.rules**، فالعميلُ
// ممنوعٌ منها بالافتراضِ المُغلَق وAdmin SDK يَتخطّى القواعد. فالكتابةُ فيها
// برهانُ أصلٍ خادميٍّ لا يُنتحَل، والثقةُ تُحسَب من `snap.ref.parent.id`.
//
// وهذا **لا يَنتظر نشرَ القواعد**: `firestore.rules` تُنشَر يدويّاً (قرارُ
// STAGE-C)، بينما `functions` تُنشَر آليّاً على `main` — فالشِّقُّ الحاملُ
// للوزنِ يَعمل فورَ الدمج. وقيدُ `createdBy == auth.uid` أُضيف للقواعدِ دفاعاً
// في العمق (يَمنعُ انتحالَ موظّف)، و`rules.notifications.test.js` يُثبّته
// بالمُحاكي.
//
// ═══ ونصفٌ ثانٍ كان **حيّاً** ═══
//
// `Contracts.tsx` كان يَكتبُ الـtrigger **بلا `createdBy` إطلاقاً**، فيُحسَب
// غيرَ موثوقٍ ويُرفَض (`refused_untrusted_sender`): اعتمادُ العقدِ من لوحةِ
// الويبِ لا يَصلُ العميلةَ منه شيء — وتعليقُ الكودِ هناك يقول إنّه أُضيف
// ليُخرجَ ذلك الاعتمادَ من الصمت.

const assert = require("assert");
const fs = require("fs");
const path = require("path");

let passed = 0;
/**
 * @param {string} name اسم الفحص
 * @param {Function} fn جسم الفحص
 */
function t(name, fn) {
  try {
    fn(); console.log("  ok -", name); passed++;
  } catch (e) {
    console.error("  NOT OK -", name, "\n   ", e.message);
    process.exitCode = 1;
  }
}

const root = path.resolve(__dirname, "..", "..");
const read = (rel) => fs.readFileSync(path.join(root, rel), "utf8");
const strip = (src) => src.split("\n")
    .filter((l) => !/^\s*(\/\/|\*|\/\*|#)/.test(l)).join("\n");

const idx = read("functions/index.js");
const code = strip(idx);
const rules = read("firestore.rules");

t("(أ) الثقةُ من اسمِ المجموعة، ولا أثرَ لحقلِ createdBy في حسابِها", () => {
  assert.ok(code.includes(
      "let senderIsTrusted = snap.ref.parent.id === \"notification_queue\""),
  "الثقةُ لا تُحسَب من المجموعة");
  assert.ok(!code.includes("trigger.createdBy === \"server\""),
      "الثقةُ عادت إلى حقلٍ يَكتبه العميل — وهي الثغرةُ بعينها");
  // والمصطلحُ ما زال في الخامِّ (التوثيقُ يَشرحُ ما كان) فالتجريدُ لم يُفرِغ الفحص.
  assert.ok(idx.includes("createdBy === \"server\""),
      "التوثيقُ الذي يَحملُ السببَ حُذف — فالفحصُ بلا موضوع");
});

t("(ب) الدفعُ الخادميُّ كلُّه إلى الطابورِ الخادميّ", () => {
  const i = code.indexOf("async function queuePush(");
  assert.ok(i > 0, "queuePush غائبة");
  const body = code.substring(i, code.indexOf("\n}", i));
  assert.ok(body.includes("collection(\"notification_queue\")"),
      "queuePush ما زالت تَكتبُ الطابورَ القابلَ للكتابةِ من العميل");
  assert.ok(!body.includes("collection(\"notification_triggers\")"));
  // ولا كاتبَ خادميٌّ آخرَ لطابورِ العميل: المواضعُ الباقيةُ قراءةٌ/مكنسةٌ فقط.
  const adds = (code.match(/collection\("notification_triggers"\)\s*\.add\(/g) ||
    []).length + (code.match(/collection\(col\)\.add\(/g) || []).length;
  assert.ok(adds <= 1, `كاتبٌ خادميٌّ جديدٌ لطابورِ العميل (${adds})`);
});

t("(ج) مُعالِجٌ واحدٌ للطابورَين — نسختان تَنحرفان", () => {
  assert.ok(code.includes("const _processNotifQueueDoc = async (event) =>"));
  for (const e of ["exports.processServerNotificationQueue",
    "exports.processNotificationTriggers"]) {
    assert.ok(code.includes(e), `${e} غائب`);
  }
  assert.strictEqual(
      (code.match(/_processNotifQueueDoc\)/g) || []).length, 2,
      "المُعالِجُ ليس مُشتركاً بين التسجيلَين");
  assert.ok(code.includes("document: \"notification_queue/{id}\""));
  assert.ok(code.includes("document: \"notification_triggers/{id}\""));
});

t("(د) القواعدُ: لا مطابقةَ لـnotification_queue، وcreatedBy مُقيَّد", () => {
  assert.ok(!/match \/notification_queue\//.test(rules),
      "أُضيفت قاعدةٌ لـnotification_queue — الافتراضُ المُغلَقُ هو الحارس");
  assert.ok(rules.includes(
      "request.resource.data.get('createdBy', '') == request.auth.uid"),
  "قيدُ createdBy في القواعدِ غائب");
  assert.ok(!/match \/notification_triggers\/\{triggerId\} \{\s*\n\s*allow create: if isLoggedIn\(\);/
      .test(rules), "القاعدةُ المفتوحةُ عادت");
});

t("(هـ) المكنسةُ تُعيد كلَّ مستندٍ إلى طابورِه هو", () => {
  const i = code.indexOf("for (const col of [\"notification_queue\"");
  assert.ok(i > 0, "المكنسةُ لا تُغطّي الطابورَين");
  const body = code.substring(i, i + 1200);
  assert.ok(body.includes("db.collection(col).add(copy)"),
      "النسخُ إلى مجموعةٍ ثابتةٍ يَمنحُ مستندَ عميلٍ ثقةً لم يَملكها");
});

t("(و) كلُّ كاتبٍ عميليٍّ يَكتبُ معرّفَه هو", () => {
  // بلا هذا الفحصِ يَمرُّ كاتبٌ جديدٌ بلا الحقل فيُرفَض إشعارُه **بصمت** —
  // وهو ما حدثَ لـContracts.tsx حرفيّاً.
  const writers = {
    "lib/services/zyiarah_messaging_service.dart": 2,
    "lib/screens/admin/admin_compliance_screen.dart": 1,
    // (2026-10-24) `Contracts.tsx` لم يَعُدْ كاتباً: كتابتُه الوحيدةُ كانت
    // إشعارَ «اعتماد العقد»، ولا اعتمادَ للعقود.
  };
  for (const [rel, n] of Object.entries(writers)) {
    const src = strip(read(rel));
    const adds = (src.match(/notification_triggers['")]/g) || []).length;
    assert.ok(adds >= n, `${rel}: مواضعُ الكتابةِ ${adds} < ${n}`);
    const own = (src.match(/createdBy['"]?\s*:\s*[^,\n]*(uid|currentUser)/g) ||
      []).length;
    assert.ok(own >= n,
        `${rel}: ${own} من ${n} موضعاً يَكتبُ createdBy بمعرّفِ صاحبِه — ` +
        "الباقي سيُرفَض بصمت");
  }
});

t("(ز) حارسُ مكافحةِ الترحيلِ ما زال قائماً بشِقَّيه", () => {
  assert.ok(code.includes("refused_untrusted_sender"));
  assert.ok(code.includes("targetsOtherUser") && code.includes("targetsAdmins"),
      "أحدُ شِقَّي الحارسِ سقط");
  assert.ok(code.includes("r != null && r !== \"client\""),
      "فحصُ دورِ الموظّفِ سقط — فلا مسارَ شرعيَّ لتنبيهٍ من موظّف");
});

// ═══ والكادرُ الميدانيُّ ليس إدارة (2026-12-30) ═══
//
// شِقُّ «موظّف» في الحارسِ أعلاه (`r != null && r !== "client"`) كان يَشملُ
// **العاملةَ وسائقَ النقل** بثقةِ الإدارةِ كاملةً. فحسابٌ ميدانيٌّ واحدٌ — على
// هاتفٍ شخصيّ — يَكتبُ في الطابور: إشعاراً بعنوانٍ ونصٍّ من اختيارِه إلى أيِّ
// عميلة، وبثّاً إداريّاً بأيِّ نوع («طلب جديد»، «تم الدفع»)، وبريداً من
// `no-reply@zyiarah.com` بمحتوًى من اختيارِه إلى بريدِ الإدارةِ وكلِّ بريدٍ
// مسجَّل. وهو التصيّدُ الذي كُتبَ الحارسُ لمنعِه، باقياً لفئةٍ يَزيدُ عددُها
// مع عودةِ سائقي المؤسّسة.
//
// وتطبيقُ الكادرِ لا يُرسِلُ إلى غيرِه إلّا نوعَين (`drivers.fieldStaffNotice`):
// فلا يَمرُّ سواهما، والأوّلُ مربوطٌ بطلبٍ مُسنَدٍ إلى المُرسِل، **والنصُّ
// يَكتبُه الخادم**، ولا بريدَ إلى غيرِه. القاعدةُ نفسُها في `drivers.test.js`؛
// وهنا أنّ المُعالِجَ يَسألُها في موضعَيه ولا يَتخطّاها بقراءةٍ مباشرة.

const {FIELD_NOTICE_TYPES} = require("../drivers");

const relayStart = code.indexOf("const _processNotifQueueDoc = async (event) => {");
const relayEnd = code.indexOf("\nexports.", relayStart);
const relay = code.slice(relayStart, relayEnd);

t("(ح) طلبُ الكادرِ الميدانيِّ يَمرُّ بنوعَيه وحدَهما، ونصُّه نصُّ الخادم", () => {
  assert.ok(relayStart > 0 && relayEnd > relayStart, "لم يُعثَر على المُعالِج");
  const a = relay.indexOf("let senderIsTrusted = snap.ref.parent.id");
  const b = relay.indexOf("const targetsOtherUser");
  assert.ok(a > 0 && b > a);
  const trust = relay.slice(a, b);
  const order = [
    "senderIsTrusted = r != null && r !== \"client\"",
    "staffSenderTier(cu.data())",
    "await _fieldStaffNotice(trigger)",
    "senderIsTrusted = notice != null",
    "({title, body, data} = notice)",
  ].map((needle) => trust.indexOf(needle));
  assert.ok(order.every((i) => i > 0), `حلقةٌ غائبة: ${order}`);
  assert.deepStrictEqual([...order].sort((x, y) => x - y), order,
      "الترتيب: الدورُ ثمّ المنزلةُ ثمّ القاعدةُ ثمّ الحكمُ ثمّ النصّ");
  assert.ok(/tier !== "staff"/.test(trust) && /tier === "field" \?/.test(trust),
      "غيرُ الإدارةِ كلُّه يُضيَّق، والميدانيُّ وحدَه يُسألُ عن نوعَيه");
  // أربعةُ إسناداتٍ لا خامسَ يُعيدُ الثقةَ بعدَ الحكم: المجموعةُ، الدورُ، الحكمُ، الخطأ.
  assert.strictEqual((trust.match(/senderIsTrusted = /g) || []).length, 4);

  // العنوانُ والنصُّ والبياناتُ متغيّراتٌ تُستبدَل — ولا قراءةَ مباشرةً من
  // المستندِ تَتخطّى الاستبدالَ فتُعيدُ صياغةَ المُرسِل.
  assert.ok(relay.includes("let {title, body, data = {}} = trigger;"));
  assert.ok(!/trigger\.(title|body|data)\b/.test(relay),
      "قراءةٌ مباشرةٌ من مستندِ الطابورِ تَتخطّى نصَّ الخادم");
  assert.ok(!/const \{[^}]*\b(title|body|data)\b[^}]*\} = trigger/.test(relay),
      "العنوانُ أو النصُّ عادَ ثابتاً لا يُستبدَل");
});

t("(ط) بريدُ الكادرِ الميدانيِّ إلى نفسِه فقط", () => {
  assert.ok(new RegExp("if \\(r != null && r !== \"client\" &&\\s+" +
      "staffSenderTier\\(cu\\.data\\(\\)\\) === \"staff\"\\) \\{\\s+" +
      "emailSenderOk = true;").test(relay),
  "استثناءُ الموظّفِ في البريدِ لا يَسألُ المنزلة — فالكادرُ يُراسِلُ باسمِ المنشأة");
  // موضعانِ يَقرآنِ الدور (الثقةُ والبريد)، وكلاهما يَسألُ المنزلة.
  const reads = [...relay.matchAll(/r != null && r !== "client"/g)];
  assert.strictEqual(reads.length, 2, "موضعٌ ثالثٌ يَقرأُ الدور — أيَسألُ المنزلة؟");
  for (const m of reads) {
    assert.ok(relay.slice(m.index, m.index + 400).includes("staffSenderTier(cu.data())"),
        "قراءةُ دورٍ بلا سؤالِ المنزلة");
  }
  // ونوعا الكادرِ ليسا من أنواعِ البريد: لو صارا منها لَذهبَ البريدُ إلى
  // `data.customerEmail` الذي كتبَه المُرسِلُ قبلَ استبدالِ بياناتِه.
  const w0 = relay.indexOf("const wantsEmailByType = (");
  const emailTypes = relay.slice(w0, relay.indexOf(");", w0));
  assert.ok(w0 > 0 && emailTypes.includes("type === \"email\""));
  for (const ty of Object.values(FIELD_NOTICE_TYPES)) {
    assert.ok(!emailTypes.includes(`"${ty}"`), `${ty} صارَ نوعَ بريد`);
  }
});

t("(ي) قراءتا الخادم: الطلبُ الذي سمّاه، واسمُه من سجلٍّ لا يَكتبُه", () => {
  const f0 = code.indexOf("async function _fieldStaffNotice(trigger) {");
  const fn = code.slice(f0, code.indexOf("\n}\n", f0));
  assert.ok(f0 > 0, "الدالّةُ غائبة");
  assert.ok(fn.includes("const senderUid = String(trigger.createdBy);"));
  assert.ok(fn.includes("db.collection(\"orders\").doc(data.orderId).get()"));
  assert.ok(fn.includes("!data.orderId.includes(\"/\")"), "معرّفٌ بشرطةٍ مسارٌ لا طلب");
  assert.ok(fn.includes("db.collection(\"drivers\").doc(senderUid).get()"));
  // الاسمُ من ذلك السجلِّ وحدَه — لا من `data.driver` الذي كتبَه المُرسِل.
  assert.ok(fn.includes("senderName = d.exists ? d.data().name : null;"));
  assert.strictEqual((fn.match(/senderName = /g) || []).length, 2,
      "إسنادٌ آخرُ للاسمِ — أمِن بياناتِ المُرسِل؟");
  assert.ok(fn.includes("return fieldStaffNotice({"));
  assert.ok(!/trigger\.(title|body)\b/.test(fn), "صياغةُ المُرسِلِ لا تُمرَّرُ إلى القاعدة");
  assert.strictEqual((code.match(/_fieldStaffNotice\(/g) || []).length, 2,
      "تعريفٌ ونداءٌ واحدٌ من المُعالِج");
  // الاسمُ يُوثَقُ به لأنّ القواعدَ تَمنعُ صاحبَ السجلِّ من كتابتِه، و`createdBy`
  // لأنّها تَربطُه بالمصادقة (فحصُ (د) أعلاه).
  const d0 = rules.indexOf("match /drivers/{driverId} {");
  const dBlock = rules.slice(d0, rules.indexOf("\n    }\n", d0));
  assert.ok(d0 > 0 && /request\.auth\.uid == driverId &&[\s\S]*\.hasAny\(\['name'/
      .test(dBlock), "صاحبُ السجلِّ صارَ يَكتبُ اسمَه — والخادمُ يَضعُه في تنبيهِ الإدارة");
});

console.log(`\nnotification_trust tests: ${passed} passed`);
