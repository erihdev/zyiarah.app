"use strict";
// أهلية السائق للإسناد — تشغيل: node test/drivers.test.js (ضمن npm test).
//
// ═══ ما يحرسه هذا الملف ═══
//
// القاعدة (H3): لا يُسنَد طلب لمستند `drivers/{id}` إلا إذا كان `id` حسابَ دخولٍ
// حقيقياً بدور سائق في `users/{id}`. سببُها أن معرّف مستند السائق **قد لا يكون
// uid**: لوحة الويب كانت تُنشئه بـ`addDoc` بمعرّف عشوائي بلا حساب Auth وبلا
// `users/{uid}` — والمستندات القديمة باقية. وإسناد طلبٍ لأحدها يُخفيه عن
// الجميع، لأن القواعد وتطبيق السائق يربطان الرؤية بـ`auth.uid == driver_id`
// (`firestore.rules:171`). فالطلب مدفوع، ويقول للعميل «تم تعيين سائق»، ولا أحد
// يراه أبداً.
//
// وكانت القاعدة **مكتوبةً مرّتين ومفروضةً في موضعين من أربعة**:
//
//   _findFreeDriverForSlot    (المُسنِد الآلي)      ✓ تفرضها
//   getHourlyAvailability     (عدّاد السعة)         ✓ تفرضها — نسخةً ثانية
//   approveAndAssignOrder     (إسناد الأدمن يدوياً)  ✗ النشاط وحده
//   rescheduleAssignedOrder   (إعادة الإسناد)       ✗ النشاط وحده
//
// فالمسار الآلي محصَّن والمسار **الذي يستعمله الأدمن بيده** مكشوف. وهذا ما
// يفعله التكرار: تُضاف القاعدة حيث ظهر العَرَض ويُنسى الموضع الآخر.
//
// وتباعُد الأوّلَين له حادثةٌ موثَّقة: عدّادٌ يفوق ما يقبله المُسنِد يُظهر يوماً
// «متاحاً» فيدفع العميل ثم لا يجد المُسنِد سائقاً مؤهَّلاً، فيعلق الطلب المدفوع
// حتى الاسترداد الآلي.
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  DRIVER_ROLE, hasDriverRole, isActiveDriverDoc, isAssignableDriver,
  assignabilityProblem, chunk, isPoolWorkerDoc, poolSize, poolSyncPlan,
  TRANSPORT_DRIVER_ROLE, FIELD_STAFF_ROLES, isDeletableStaffAccount,
  FIELD_NOTICE_TYPES, FIELD_NOTICE_TEXT, staffSenderTier, fieldStaffNotice,
} = require("../drivers");

const SRC = fs.readFileSync(path.join(__dirname, "..", "index.js"), "utf8");

let passed = 0;
/**
 * @param {string} name اسم الفحص
 * @param {Function} fn جسم الفحص
 */
function t(name, fn) {
  fn();
  passed++;
  console.log("  ok -", name);
}

// ── القاعدة نفسها ───────────────────────────────────────────────────────

t("الدور: staff_role يسبق role (نفس ترتيب القواعد و_assertAdmin)", () => {
  // قرارُ المالك (2026-10-31): الطلبُ يُسنَدُ لكادرِ التنظيف (worker)، والنقلُ عبر مواصلات.
  assert.strictEqual(DRIVER_ROLE, "worker");
  assert.strictEqual(hasDriverRole({staff_role: "worker"}), true);
  assert.strictEqual(hasDriverRole({role: "worker"}), true, "احتياط الحسابات القديمة");
  // الكادر يحمل role:'admin' + staff_role:'<الدور الحقيقي>' — فالأسبقية تهمّ
  // في الاتجاهين: كادرٌ إداري لا يصير عاملةً، وعاملةٌ مسجَّلة كذلك لا تُستبعَد.
  assert.strictEqual(hasDriverRole({role: "admin", staff_role: "worker"}), true);
  assert.strictEqual(hasDriverRole({role: "worker", staff_role: "accountant_admin"}), false,
      "staff_role هو الحاكم — لا يُقرأ role إلا عند غيابه");
});

t("الدور: كل ما ليس كادرَ تنظيفٍ مستبعَد — ومنه الغياب والسائق", () => {
  assert.strictEqual(hasDriverRole(null), false, "لا users/{id} = مسودّة addDoc القديمة");
  assert.strictEqual(hasDriverRole(undefined), false);
  assert.strictEqual(hasDriverRole({}), false, "مستند بلا دور");
  assert.strictEqual(hasDriverRole({role: "client"}), false);
  assert.strictEqual(hasDriverRole({role: "admin"}), false);
  // السائقُ لم يَعُد يُعَدُّ ولا يُحجَز: النقلُ عبر مواصلات، وبقاؤه يَنفخُ السعةَ بمن لا يُنظِّف.
  assert.strictEqual(hasDriverRole({role: "driver"}), false);
  assert.strictEqual(hasDriverRole({staff_role: "driver"}), false);
  assert.strictEqual(hasDriverRole({role: "Worker"}), false, "حسّاس لحالة الأحرف كالقواعد");
});

t("النشاط: الغياب يعني نشطاً (!== false لا === true)", () => {
  // المستندات القديمة بلا الحقل — واعتبارها غير نشطة كان يُفرِغ الأسطول.
  assert.strictEqual(isActiveDriverDoc({}), true);
  assert.strictEqual(isActiveDriverDoc({is_active: true}), true);
  assert.strictEqual(isActiveDriverDoc({is_active: false}), false);
  assert.strictEqual(isActiveDriverDoc(null), false, "لا مستند = لا سائق");
  // "false" نصّاً ليست false — نثبّتها كي لا يُسكِت تغييرٌ الفرق صامتاً.
  assert.strictEqual(isActiveDriverDoc({is_active: "false"}), true);
});

t("القاعدة تجمع النصفين: يلزم النشاط **و** حساب الدخول", () => {
  assert.strictEqual(isAssignableDriver({}, {role: "worker"}), true);
  assert.strictEqual(isAssignableDriver({is_active: false}, {role: "worker"}), false,
      "موقوفة ولو كان حسابها كادر تنظيف");
  assert.strictEqual(isAssignableDriver({}, null), false,
      "نشطٌ بلا حساب دخول — هذه هي مسودّة addDoc التي تُخفي الطلب");
  assert.strictEqual(isAssignableDriver(null, {role: "worker"}), false);
  assert.strictEqual(isAssignableDriver(null, null), false);
});

t("سبب الرفض يقول للأدمن ما العمل — لا رفضاً مبهماً", () => {
  assert.strictEqual(assignabilityProblem({}, {role: "worker"}), null, "مؤهَّل = لا مشكلة");
  assert.match(assignabilityProblem(null, null), /غير موجود/);
  assert.match(assignabilityProblem({is_active: false}, {role: "worker"}), /غير نشط/);
  // المسار اليدوي يحتاج أن يميّز الحالتين: مستندٌ بلا حساب ≠ حسابٌ بدور آخر،
  // والعلاج مختلف (أنشئ حساباً / أنشئ حساباً جديداً بالتصنيف الصحيح).
  const noAccount = assignabilityProblem({}, null);
  assert.match(noAccount, /بلا حساب في النظام/);
  assert.match(noAccount, /إضافة كادر/, "يسمّي الإجراء");
  const wrongRole = assignabilityProblem({}, {role: "driver"});
  assert.match(wrongRole, /ليس كادر تنظيف/);
  assert.notStrictEqual(noAccount, wrongRole, "سببان مختلفان لعلاجين مختلفين");
  // التصنيفُ يُثبَّتُ عند إنشاء الحساب (سائقُ النقلِ نوعٌ **و** دور — `fleet.test.js` (أ٣))،
  // فالرسالةُ لا تُرسلُ الأدمنَ إلى تعديلٍ لم يَعُد موجوداً في شاشة الكادر.
  assert.match(wrongRole, /حساباً جديداً بالتصنيف الصحيح/);
  assert.doesNotMatch(wrongRole, /صحّح تصنيفه/);
});

t("chunk يقسّم ولا يفقد عنصراً، ويحتمل الفراغ", () => {
  assert.deepStrictEqual(chunk([1, 2, 3, 4, 5], 2), [[1, 2], [3, 4], [5]]);
  assert.deepStrictEqual(chunk([1, 2], 5), [[1, 2]], "أقل من القطعة = قطعة واحدة");
  assert.deepStrictEqual(chunk([], 3), [], "الفراغ لا يُنتج قطعةً فارغة");
  assert.deepStrictEqual(chunk(null, 3), []);
  const big = Array.from({length: 701}, (_, i) => i);
  const parts = chunk(big, 300);
  assert.strictEqual(parts.length, 3);
  assert.strictEqual(parts.flat().length, 701, "لا عنصر يُفقَد");
});

// ── الحارس: كل مسارات الإسناد تفرض القاعدة ──────────────────────────────

/**
 * جسم دالّة بعدّ الأقواس، بدءاً من سطرٍ يطابق [startRe].
 * @param {RegExp} startRe نمط سطر البداية
 * @return {string} نصّ الجسم
 */
function bodyOf(startRe) {
  const lines = SRC.split("\n");
  const start = lines.findIndex((l) => startRe.test(l));
  assert.notStrictEqual(start, -1, `لم يُعثر على ${startRe}`);
  // نبدأ العدّ من **أوّل `{` بعد قائمة الوسائط**، لا من أوّل `{` في السطر:
  // `onCall({cpu: 0.25}, async (request) => {` يفتح ويُغلق كائن الإعدادات في
  // نفس السطر، فالعدّ الساذج ينتهي عند `}` الخاصة به ويُعيد جسماً فارغاً —
  // وهذا ما أوقع أوّل كتابةٍ لي فقرأت كل الدوال «بلا فحص».
  let depth = 0;
  let seen = false;
  const out = [];
  for (let i = start; i < lines.length; i++) {
    const clean = lines[i]
        .replace(/'[^']*'/g, "''").replace(/"[^"]*"/g, "\"\"")
        .replace(/`[^`]*`/g, "``").replace(/\/\/.*$/, "");
    out.push(lines[i]);
    for (const ch of clean) {
      if (ch === "{") {
        depth++; seen = true;
      } else if (ch === "}") {
        depth--;
        // جسم الدالّة هو الكتلة التي تبقى مفتوحةً لأكثر من سطر.
        if (seen && depth === 0 && i > start) return out.join("\n");
      }
    }
    if (seen && depth === 0 && i > start) return out.join("\n");
  }
  assert.fail(`تعذّر إيجاد نهاية جسم ${startRe}`);
}

t("المسارات الأربعة كلها تمرّ على دالّة الأهلية الواحدة", () => {
  // سبباً سبباً لا عدّاً: عند السقوط يقول الفحص **أيُّ** مسارٍ فقد حرسه.
  const paths = {
    // المُسنِدُ الآليُّ صار يَحجزُ عددَ الكوادر (قرارُ المالك 2026-10-31):
    // `_findFreeDriverForSlot` غلافٌ يُفوِّضُ إلى `_findFreeWorkersForSlot`،
    // وهذه هي التي تَقرأُ الأهليّة — فالحارسُ على الاثنتَين.
    "_findFreeDriverForSlot (المُسنِد الآلي — الغلاف)": {
      re: /^async function _findFreeDriverForSlot\(/,
      needs: "_findFreeWorkersForSlot",
    },
    "_findFreeWorkersForSlot (المُسنِد الآلي)": {
      re: /^async function _findFreeWorkersForSlot\(/,
      needs: "_eligibleDriverDocs",
    },
    "_assignDriverScheduled (بقيّةُ الفريق)": {
      re: /^async function _assignDriverScheduled\(/,
      needs: "_eligibleDriverDocs",
    },
    "approveAndAssignOrder (إسناد الأدمن يدوياً)": {
      re: /^exports\.approveAndAssignOrder\s*=/,
      needs: "_assertAssignableDriver",
    },
    "rescheduleAssignedOrder (إعادة الإسناد لسائق آخر)": {
      re: /^exports\.rescheduleAssignedOrder\s*=/,
      needs: "_assertAssignableDriver",
    },
    "getHourlyAvailability (عدّاد السعة)": {
      re: /^exports\.getHourlyAvailability\s*=/,
      needs: "_eligibleDriverDocs",
    },
  };
  const missing = [];
  for (const [label, {re, needs}] of Object.entries(paths)) {
    const body = bodyOf(re);
    assert.ok(body.split("\n").length > 3, `جسم ${label} قصير — فحص الأقواس كسر`);
    if (!body.includes(needs)) missing.push(`${label} → ينادي ${needs}`);
  }
  assert.deepStrictEqual(
      missing, [],
      "مسار إسناد بلا فحص أهلية. إسنادٌ لمستندٍ بلا حساب دخول يُخفي الطلب " +
      "المدفوع عن الجميع (القواعد تربط الرؤية بـauth.uid == driver_id):\n" +
      missing.map((m) => "  - " + m).join("\n"));
});

t("القاعدة غير مكتوبة ثانيةً داخل index.js", () => {
  // كانت نسختان حرفيّتان، ويحفظ تطابقَهما **تعليق**. فمن أعاد كتابتها إنلاين
  // أعاد المشكلة كاملةً، ولن يُسقط الفحص أعلاه لأن الدالّة ستبقى منادَاة.
  const lines = SRC.split("\n");
  const inline = lines
      .map((l, i) => [i + 1, l])
      .filter(([, l]) => /staff_role\s*\|\|/.test(l));
  // **الاستثناءُ بالاسمِ لا بالجِوار.** كانت القاعدةُ «لا يوجد `_assertAdmin`
  // ولا `allowedRoles` في الخمسةِ والعشرينَ سطراً فوقَه» — فنصُّ تعليقٍ
  // يَذكرُ `_assertAdmin` يُرضيها، وقد حدثَ: شرحٌ فوقَ `deleteStaffAccount`
  // يُسمّيه فمرَّت قراءةٌ إنلاين للدور. فالإسنادُ الآن إلى **الدالّةِ
  // المُحيطة** بالاسم، ولكلِّ مُستثنًى سببُه.
  const ALLOWED = {
    // يَقرآنِ دورَ **الأدمنِ** لا السائق — سؤالٌ آخرُ، وموضعُهما هو موضعُه.
    "_assertAdmin": "دور الأدمن، قاعدة أخرى",
    "_assertSuperAdmin": "دور الأدمن، قاعدة أخرى",
    // لا يَحسبُ دوراً إطلاقاً: يَنسخُ الحقلَ من `users` إلى رمزِ الإشعارات
    // كي لا تَبقى نسخةُ التوجيهِ بائتةً بعد ترقيةٍ أو تنزيل.
    "syncRoleToPushToken": "نسخُ حقلٍ لا حسابُ دور",
    // الحِمْلُ ومُقارنتُه: موضعٌ واحدٌ يُنادِيه المُشغّلُ ومكنسةُ الانحراف.
    // (الاستثناءُ بالاسمِ لا بالكتلةِ عمداً: استثناءُ `opsHealthSweep` كلِّها
    // كان سيُمرِّرُ أيَّ قراءةٍ إنلاين تُكتَبُ فيها غداً.)
    "_tokenRolePayload": "نسخُ حقلٍ لا حسابُ دور",
    "_tokenRoleDrifted": "مقارنةُ حقلٍ لا حسابُ دور",
  };
  const enclosing = (ln) => {
    for (let i = ln - 1; i >= 0; i--) {
      const m = lines[i].match(
          /^(?:exports\.(\w+)\s*=|(?:async\s+)?function\s+(\w+)\s*\()/);
      if (m) return m[1] || m[2];
    }
    return "<top-level>";
  };
  const offenders = inline.filter(([ln]) => !(enclosing(ln) in ALLOWED));
  assert.deepStrictEqual(
      offenders.map(([ln, l]) => `L${ln}: ${l.trim()}`), [],
      "دور السائق محسوبٌ إنلاين — استعمل hasDriverRole من drivers.js");
});

t("قراءة users للسائقين دفعةً واحدة لا نداءً لكل سائق", () => {
  // getHourlyAvailability أسخنُ نداء في مسار الحجز (أربع شاشات تستدعيه)، وكان
  // يقرأ users/{id} لكل سائق في نداءٍ منفصل. getAll نداءٌ واحد لكل قطعة.
  const body = bodyOf(/^async function _eligibleDriverDocs\(/);
  assert.ok(/_getAllChunked/.test(body), "يجب أن يستعمل _getAllChunked");
  const getAll = bodyOf(/^async function _getAllChunked\(/);
  assert.ok(/db\.getAll\(/.test(getAll), "getAll هو النداء الواحد");
  assert.ok(/chunk\(refs, GET_ALL_CHUNK\)/.test(getAll),
      "التقسيم لازم: getAll نداءٌ واحد لكن حجم الطلب محدود");
});

t("علَمانِ يُعطّلانِ — والأهليّةُ تَقرأُ ما يَقرؤه فكُّ الإسناد", () => {
  // العطل: حالةُ التعطيلِ حقلانِ (`is_active` و`is_suspended`)، وتطبيقُ
  // الإدارةِ كان يَكتبُ الأوّلَ ولوحةُ الويبِ الثاني — فمستنداتُ الإنتاجِ
  // تَحملُ هذا أو ذاك. و`unassignJobsOnDriverDisable` يَقرأُ أيَّهما كفى،
  // بينما `isActiveDriverDoc` كان `is_active` وحدَه: فسائقٌ موقوفٌ بالعلَمِ
  // الثاني تُلغى مهامُّه ثمّ **تُعادُ إليه** بالمكنسةِ كلَّ خمسِ دقائق.
  const d = require("../drivers.js");
  const user = {role: "worker"};
  assert.strictEqual(d.isAssignableDriver({}, user), true, "الغيابُ = مُفعَّل");
  assert.strictEqual(d.isAssignableDriver({is_active: false}, user), false);
  assert.strictEqual(d.isAssignableDriver({is_suspended: true}, user), false,
      "موقوفٌ بالعلَمِ الثاني ما زال قابلاً للإسناد");
  assert.strictEqual(
      d.isAssignableDriver({is_active: true, is_suspended: true}, user), false,
      "العلَمُ الأوّلُ لا يَرفعُ الوقفَ");
  assert.strictEqual(d.isAssignableDriver({is_suspended: false}, user), true);
});

t("مجموعةُ أعلامِ التعطيلِ واحدةٌ بين القارئَين — مُشتَقّةٌ لا مكتوبة", () => {
  // القارئُ المرجعُ هو مُشغّلُ فكِّ الإسنادِ في index.js: شرطُه هو تعريفُ
  // «معطَّل» في هذا المشروع. فعلَمٌ ثالثٌ يُضافُ هناك يَسقطُ هذا الفحصَ بدلَ
  // أن يَبقى القارئُ الآخرُ أضيقَ سنةً.
  const idx = require("fs").readFileSync(
      require("path").resolve(__dirname, "../index.js"), "utf8")
      .split("\n").filter((l) => !l.trimStart().startsWith("//")).join("\n");
  const m = /const nowDisabled = ([^;]+);/.exec(idx);
  assert.ok(m, "شرطُ فكِّ الإسنادِ اختفى — القارئُ المرجعُ غائب");
  const refFlags = new Set(
      [...m[1].matchAll(/after\.([a-z_]+)/g)].map((x) => x[1]));
  assert.ok(refFlags.size >= 2, `الاشتقاقُ انحلَّ إلى ${[...refFlags]}`);

  const src = require("fs").readFileSync(
      require("path").resolve(__dirname, "../drivers.js"), "utf8");
  const body = /function isActiveDriverDoc\(driverData\) \{([\s\S]*?)\n\}/
      .exec(src);
  assert.ok(body, "isActiveDriverDoc اختفت");
  const gotFlags = new Set(
      [...body[1].matchAll(/driverData\.([a-z_]+)/g)].map((x) => x[1]));
  assert.deepStrictEqual([...gotFlags].sort(), [...refFlags].sort(),
      "الأهليّةُ تَقرأُ أعلاماً غيرَ ما يَقرؤه فكُّ الإسناد");
});

// ── العاملاتُ عددٌ تَضبطُه الإدارة (قرارُ المالك 2026-10-31) ───────────

t("العاملةُ المُجسَّدةُ من العدد مؤهَّلةٌ بلا حساب — والعلَمُ وحدَه لا يَكفي", () => {
  const pw = {pool: true, role: "worker", is_active: true};
  assert.strictEqual(isPoolWorkerDoc(pw), true);
  assert.strictEqual(isAssignableDriver(pw, null), true, "لا users/{id} للعاملةِ المُجسَّدة");
  assert.strictEqual(assignabilityProblem(pw, null), null);
  assert.strictEqual(isAssignableDriver({...pw, is_active: false}, null), false,
      "الموقوفةُ بالنقصِ لا تُحجَز");
  assert.strictEqual(isAssignableDriver({pool: true, role: "driver"}, null), false,
      "علَمٌ على مستندِ سائقٍ لا يَجعلُه قابلاً للإسنادِ بلا حساب");
  assert.strictEqual(isAssignableDriver({role: "worker"}, null), false,
      "كادرٌ مسجَّلٌ بلا علَمِ العدد ما زال يَحتاجُ حسابَه");
});

t("poolSize: صحيحٌ ٠–٢٠٠، والصفرُ عددٌ لا غياب، وغيرُه لا يُغيّر", () => {
  assert.strictEqual(poolSize(9), 9);
  assert.strictEqual(poolSize("9"), 9);
  assert.strictEqual(poolSize(0), 0);
  for (const bad of [null, undefined, "", -1, 2.5, 201, "x"]) {
    assert.strictEqual(poolSize(bad), null, String(bad));
  }
});

t("poolSyncPlan: الزيادةُ تُنشئ، والنقصُ يُوقِفُ الأعلى رقماً ولا يَحذف، والمطابقُ لا يُكتَب", () => {
  const nine = poolSyncPlan(9, {});
  assert.strictEqual(nine.length, 9);
  assert.deepStrictEqual(nine.map((p) => p.id),
      Array.from({length: 9}, (_, i) => `pool_worker_${i + 1}`));
  assert.strictEqual(nine[0].data.name, "عاملة 1");
  assert.strictEqual(nine[8].data.role, "worker");
  assert.strictEqual(nine[8].data.pool, true);
  const have = Object.fromEntries(nine.map((p) => [p.id, p.data]));
  assert.deepStrictEqual(poolSyncPlan(9, have), [], "المطابقُ لا يُكتَب");
  const down = poolSyncPlan(7, have);
  assert.deepStrictEqual(down, [
    {id: "pool_worker_8", data: {is_active: false}},
    {id: "pool_worker_9", data: {is_active: false}},
  ], "النقصُ يُوقِفُ ٨ و٩ فقط");
  const afterDown = {...have, pool_worker_8: {...have.pool_worker_8, is_active: false},
    pool_worker_9: {...have.pool_worker_9, is_active: false}};
  const up = poolSyncPlan(8, afterDown);
  assert.deepStrictEqual(up.map((p) => p.id), ["pool_worker_8"], "الزيادةُ تُعيدُ تفعيلَ الموقوفة");
  assert.strictEqual(up[0].data.is_active, true);
  assert.deepStrictEqual(poolSyncPlan(0, have).length, 9, "الصفرُ يُوقِفُ الكلّ");
  assert.strictEqual(poolSyncPlan(10, have).length, 1, "العاشرةُ وحدَها تُضاف");
});

t("المحرّران يَكتبانِ workers_count، والمُشغّلُ يَقرؤه — الثلاثةُ عقدٌ واحد", () => {
  const root = path.join(__dirname, "..", "..");
  const app = fs.readFileSync(path.join(root, "lib/screens/admin/admin_settings_screen.dart"), "utf8");
  const web = fs.readFileSync(path.join(root, "admin_panel/src/pages/Settings.tsx"), "utf8");
  assert.ok(app.includes("'workers_count': workersCount"), "تطبيقُ الإدارة يَكتبُ العدد");
  assert.ok(web.includes("workers_count: w"), "لوحةُ الويب تَكتبُ العدد");
  assert.ok(SRC.includes("exports.syncWorkerPool = onDocumentWritten("), "مُشغّلُ التجسيد قائم");
  assert.ok(SRC.includes("document: \"system_configs/hourly_settings\""), "على المستندِ الذي يَكتبانه");
  assert.ok(SRC.includes("poolSize(after && after.workers_count)"), "ويَقرأُ الحقلَ نفسَه");
});

// ── حذفُ حسابِ الكادر: الحسابُ لا المستند ──────────────────────────
//
// `deleteDriverAccount` يَمحو حسابَ الدخولِ (Auth و`users`) لأيِّ معرّفٍ له
// مستندٌ في `drivers`، وكان شرطُه الوحيدُ **وجودَ ذلك المستند** — والقواعدُ
// تُجيزُ لمديرِ الطلباتِ كتابتَه بأيِّ معرّف. فمديرُ طلباتٍ يَكتبُ
// `drivers/{معرّفُ المديرِ العامّ}` ثمّ يُنادي الدالّةَ فيُمحى حسابُ المديرِ
// العامّ، مع أنّ القواعدَ تَحصُرُ حذفَ `users` فيه و`deleteStaffAccount`
// تَشترطُه. نداءٌ أوسعُ من القواعد — العائلةُ التي يَحرسُها
// `panel_role_rules_sync_test` — دخلَ من بابٍ لا يُسمّي دوراً.

t("حذفُ حسابِ الكادر: دورُ حسابِ الدخولِ هو الحاكم، لا مستندُ الكادر", () => {
  const ok = isDeletableStaffAccount;
  // الكادرُ الميدانيّ: العاملةُ وسائقُ النقل.
  assert.strictEqual(ok({role: "worker"}, false), true);
  assert.strictEqual(ok({role: "driver"}, false), true);
  assert.strictEqual(ok({role: "admin", staff_role: "driver"}, false), true,
      "staff_role هو الحاكم في الاتجاهَين");
  // ما ليس كادراً ميدانيّاً لا يُحذَفُ من هنا — وهذا هو الثقب.
  for (const role of ["client", "admin", "super_admin", "orders_manager",
    "accountant_admin", "marketing_admin"]) {
    assert.strictEqual(ok({role}, false), false, role);
    assert.strictEqual(ok({role: "driver", staff_role: role}, false), false,
        `staff_role: ${role} يَسبقُ role`);
  }
  // دورٌ غائبٌ أو لا نعرفُه يُغلَقُ على الرفض، والمقارنةُ حرفيّة.
  for (const u of [{}, {role: ""}, {role: null}, {role: "Driver"},
    {role: "staff"}, {name: "بلا دور"}]) {
    assert.strictEqual(ok(u, false), false, JSON.stringify(u));
  }
  // `admins/{id}` وحدَه يَكفي: القواعدُ تَعُدُّ وجودَه إدارةً أيّاً كان الدور.
  assert.strictEqual(ok({role: "driver"}, true), false);
  assert.strictEqual(ok({role: "worker"}, true), false);
  assert.strictEqual(ok(null, true), false, "حسابُ تأسيسٍ بلا users");
  // بلا `users` ولا `admins`: مستندٌ قديمٌ بلا حساب — وُجِدَ الحذفُ لتنظيفِه.
  assert.strictEqual(ok(null, false), true);
  assert.strictEqual(ok(undefined, false), true);
});

t("أدوارُ الكادرِ الميدانيِّ هي ما يَكتبُه المحرّران — مجموعةً كاملة", () => {
  assert.deepStrictEqual([...FIELD_STAFF_ROLES].sort(),
      [DRIVER_ROLE, TRANSPORT_DRIVER_ROLE].sort());
  // تصنيفٌ ثالثٌ يُضافُ إلى المحرّرَين ولا يُضافُ هنا يُنشئُ حساباتٍ لا
  // تُحذَفُ من شاشةِ الكادرِ أبداً — رفضٌ مُغلَقٌ لكنّه صامتُ السبب.
  const root = path.join(__dirname, "..", "..");
  const web = fs.readFileSync(
      path.join(root, "admin_panel/src/pages/Drivers.tsx"), "utf8");
  const app = fs.readFileSync(
      path.join(root, "lib/screens/admin/admin_drivers_screen.dart"), "utf8");
  const webTypes = [...web.matchAll(/<option value="(\w+)">/g)].map((m) => m[1]);
  const appTypes = [...app.matchAll(/DropdownMenuItem\(value: '(\w+)'/g)]
      .map((m) => m[1]);
  const want = [...FIELD_STAFF_ROLES].sort();
  assert.deepStrictEqual([...new Set(webTypes)].sort(), want, "لوحةُ الويب");
  assert.deepStrictEqual([...new Set(appTypes)].sort(), want, "تطبيقُ الإدارة");
});

t("deleteDriverAccount يَسألُ عن حسابِ الدخولِ قبلَ أيِّ حذف", () => {
  // نُسقِطُ التعليقاتِ قبلَ القراءة: الشفرةُ تَشرحُ الثقبَ بتسميةِ `users`
  // والحذف، والترتيبُ يُقاسُ على ما يُنفَّذُ لا على ما يُقال.
  const raw = bodyOf(/^exports\.deleteDriverAccount = onCall/);
  const body = raw.split("\n")
      .filter((l) => !/^\s*\/\//.test(l))
      .map((l) => l.replace(/([^:])\/\/.*$/, "$1"))
      .join("\n");
  assert.ok(raw.length > body.length, "الإسقاطُ أسقطَ شيئاً فعلاً");
  const guard = body.indexOf("isDeletableStaffAccount(");
  assert.notStrictEqual(guard, -1, "الحارسُ غائب");
  // يَقرأُ المستندَين اللذَين يَشهدانِ على الحساب، بمعرّفِ الهدفِ نفسِه.
  const users = body.indexOf("collection(\"users\").doc(driverId).get()");
  const admins = body.indexOf("collection(\"admins\").doc(driverId).get()");
  assert.ok(users > -1 && users < guard, "users/{id} يُقرأُ قبلَ الحكم");
  assert.ok(admins > -1 && admins < guard, "admins/{id} يُقرأُ قبلَ الحكم");
  // والرفضُ رميٌ لا تسجيل: ما بعدَه لا يُبلَغ.
  const after = body.slice(guard, guard + 260);
  assert.ok(/throw new HttpsError\("permission-denied"/.test(after),
      "الرفضُ يَرمي permission-denied");
  // وكلُّ حذفٍ بعدَه: حسابُ الدخولِ والمستنداتُ معاً.
  const firstDelete = Math.min(
      ...["deleteUser(", ".delete()"].map((x) => body.indexOf(x))
          .filter((i) => i > -1));
  assert.ok(Number.isFinite(firstDelete), "الدالّةُ ما زالت تَحذف");
  assert.ok(guard < firstDelete, "حذفٌ يَسبقُ الحكم");
});

t("حذفُ حسابِ دخولٍ في ثلاثةِ مواضعَ معروفةٍ، لكلٍّ حارسُه", () => {
  // المجموعةُ كاملةً لا عيّنة: موضعٌ رابعٌ يُراجَعُ قصداً ولا يَمُرُّ صامتاً.
  const code = SRC.split("\n").filter((l) => !/^\s*\/\//.test(l)).join("\n");
  assert.strictEqual(code.split("getAuth().deleteUser(").length - 1, 3);
  const guards = [
    // الكادرُ الميدانيّ: أيُّ مديرٍ يُديرُ الكادر، والهدفُ يُفحَص.
    [/^exports\.deleteDriverAccount = onCall/, "isDeletableStaffAccount("],
    // الموظّفون: المديرُ العامُّ وحدَه.
    [/^exports\.deleteStaffAccount = onCall/, "_assertSuperAdmin(request)"],
  ];
  for (const [re, needle] of guards) {
    const b = bodyOf(re);
    assert.strictEqual(b.split("getAuth().deleteUser(").length - 1, 1, String(re));
    assert.ok(b.includes(needle), `${re} بلا ${needle}`);
  }
  // والثالثُ حذفُ العميلةِ لحسابِها: يَنطلقُ من `account_deletions/{uid}`،
  // والقواعدُ تَحصُرُ إنشاءَه في صاحبِه والمديرِ العامّ.
  const own = bodyOf(/^async function processAccountDeletion\(/);
  assert.strictEqual(own.split("getAuth().deleteUser(").length - 1, 1);
  const rules = fs.readFileSync(
      path.join(__dirname, "..", "..", "firestore.rules"), "utf8");
  const blk = rules.slice(rules.indexOf("match /account_deletions/{deletionId}"));
  assert.ok(/allow create: if isOwner\(deletionId\) \|\| isSuperAdmin\(\);/
      .test(blk.slice(0, 700)), "إنشاءُ طلبِ الحذفِ لصاحبِه والمديرِ العامّ");
});

// ── ما يُرسِلُه الكادرُ الميدانيُّ إلى غيرِه عبر طابورِ الإشعارات ──────────
//
// مُعالِجُ الطابورِ كان يَثِقُ بكلِّ دورٍ غيرِ «عميل» ثقةَ الإدارة: أيُّ مستلِمٍ،
// وبثُّ الإدارة، وبريدٌ من نطاقِ المنشأة — بعنوانٍ ونصٍّ من اختيارِ الكاتب. وحسابُ
// العاملةِ وسائقِ النقلِ على هاتفٍ شخصيّ، وتطبيقُهما لا يُرسِلُ إلى غيرِهما إلّا
// نوعَين. فهذه الفحوصُ تُثبّتُ القاعدةَ نفسَها، و`notification_trust.test.js`
// يُثبّتُ أنّ المُعالِجَ يَسألُها.

const ADMIN_ROLE_NAMES = ["admin", "super_admin", "orders_manager",
  "accountant_admin", "marketing_admin"];

t("منزلةُ كاتبِ الإشعار: الميدانيُّ ليس إدارة، ولا ثقةَ حيث لم تكن", () => {
  for (const u of [null, undefined, {}, {role: null}, {role: "client"},
    {staff_role: "orders_manager"}, {role: "client", staff_role: "super_admin"}]) {
    assert.strictEqual(staffSenderTier(u), "none", JSON.stringify(u));
  }
  for (const u of [{role: "worker"}, {role: "driver"},
    {role: "admin", staff_role: "worker"}, {role: "admin", staff_role: "driver"},
    {role: "worker", staff_role: ""}, {role: "driver", staff_role: null}]) {
    assert.strictEqual(staffSenderTier(u), "field", JSON.stringify(u));
  }
  for (const r of ADMIN_ROLE_NAMES) {
    assert.strictEqual(staffSenderTier({role: r}), "staff", r);
    assert.strictEqual(staffSenderTier({role: "admin", staff_role: r}), "staff", r);
    assert.strictEqual(staffSenderTier({role: "driver", staff_role: r}), "staff",
        "الدورُ الفعليُّ هو الحاكم، كما في القواعد");
  }
  // `role` ميدانيٌّ فوقَه `staff_role: client`: القواعدُ تَعُدُّه عميلاً، فلا
  // يَعودُ من هذا البابِ إلى ثقةِ الإدارةِ التي كانت له بـ`role` وحدَه.
  assert.strictEqual(staffSenderTier({role: "driver", staff_role: "client"}), "none");
  assert.strictEqual(staffSenderTier({role: "admin", staff_role: "client"}), "none");

  // الخاصيّة: المنزلةُ **لا تُوسِّعُ** القاعدةَ القديمة (`role` غيرُ غائبٍ وغيرُ
  // «عميل») على أيِّ تركيبة — تُضيّقُها فقط.
  const vals = [undefined, null, "", "client", "worker", "driver", "Driver",
    "staff", ...ADMIN_ROLE_NAMES];
  for (const role of vals) {
    for (const staffRole of vals) {
      const oldTrusted = role != null && role !== "client";
      const tier = staffSenderTier({role, staff_role: staffRole});
      if (!oldTrusted) assert.strictEqual(tier, "none", `${role}/${staffRole}`);
      const effective = staffRole || role;
      if (FIELD_STAFF_ROLES.includes(effective)) {
        assert.notStrictEqual(tier, "staff", `${role}/${staffRole} ميدانيٌّ بثقةِ إدارة`);
      }
    }
  }
});

t("إشعارُ الكادرِ إلى العميلة: «السائق يقترب» لعميلةِ طلبِه هو، بنصِّ الخادم", () => {
  const order = {client_id: "c1", driver_id: "w1", worker_ids: ["w1", "w2"]};
  const near = (o) => fieldStaffNotice({
    senderUid: "w1", toUid: "c1", type: "driver_near", data: {orderId: "o1"},
    order, ...o,
  });
  const good = {
    title: FIELD_NOTICE_TEXT.nearTitle, body: FIELD_NOTICE_TEXT.nearBody,
    data: {orderId: "o1"},
  };
  assert.deepStrictEqual(near({}), good);
  assert.deepStrictEqual(near({senderUid: "w2"}), good, "كلُّ الفريقِ لا أوّلُه فقط");
  assert.deepStrictEqual(near({order: {client_id: "c1", driver_id: "w1"}}), good,
      "طلبٌ قديمٌ بلا worker_ids");

  assert.strictEqual(near({senderUid: "w9"}), null, "ليس على الطلب");
  assert.strictEqual(near({toUid: "c2"}), null, "ليست عميلةَ الطلب");
  assert.strictEqual(near({toUid: "w1"}), null);
  assert.strictEqual(near({order: null}), null, "طلبٌ لا وجودَ له");
  assert.strictEqual(near({order: {client_id: "c1"}}), null, "طلبٌ بلا مُسنَدٍ إليه");
  for (const data of [null, undefined, {}, {orderId: ""}, {orderId: 7}, "o1"]) {
    assert.strictEqual(near({data}), null, `data=${JSON.stringify(data)}`);
  }
  for (const senderUid of ["", null, undefined, 5]) {
    assert.strictEqual(near({senderUid}), null);
  }
  for (const type of ["order_update", "hybrid", "email", "support_reply",
    "store_update", "admin_driver_update", "", null, undefined]) {
    assert.strictEqual(near({type}), null, `type=${type}`);
  }

  // صياغةُ المُرسِلِ لا تَدخلُ الدالّةَ أصلاً — وما زادَ في بياناتِه لا يَخرج.
  assert.deepStrictEqual(fieldStaffNotice({
    senderUid: "w1", toUid: "c1", type: "driver_near", order,
    title: "ادفعي الآن https://evil.example", body: "<a href=\"x\">اضغطي</a>",
    data: {orderId: "o1", url: "https://evil.example", title: "x", code: "9"},
  }), good);
});

t("إشعارُ الكادرِ إلى الإدارة: «تحديث ميداني» بحالةٍ معروفة، بنصِّ الخادم", () => {
  const adm = (o) => fieldStaffNotice({
    senderUid: "w1", toUid: "ADMIN_BROADCAST", type: "admin_driver_update",
    data: {status: "completed", code: "ZY-10"}, senderName: "سارة", ...o,
  });
  assert.deepStrictEqual(adm({}), {
    title: FIELD_NOTICE_TEXT.adminTitle,
    body: "السائق سارة أتم المهمة ✨ للطلب #ZY-10.",
    data: {code: "ZY-10", status: "completed", driver: "سارة"},
  });
  for (const [status, phrase] of Object.entries(FIELD_NOTICE_TEXT.adminActions)) {
    assert.ok(adm({data: {status, code: "1"}}).body.includes(phrase), status);
  }
  for (const status of ["", "cancelled", "__proto__", "constructor", "toString",
    "hasOwnProperty", undefined, null, 5, {}]) {
    assert.strictEqual(adm({data: {status, code: "1"}}), null, `status=${String(status)}`);
  }
  // بثُّ الإدارةِ من الكادر نوعٌ واحد: لا «طلب جديد» ولا «تم الدفع» ولا بريد.
  for (const type of ["new_order_admin", "admin_order_alert", "new_store_order_admin",
    "new_maintenance_admin", "new_contract_admin", "hybrid", "email", "driver_near",
    "order_update", "", null, undefined]) {
    assert.strictEqual(adm({type}), null, `type=${type}`);
  }
  assert.strictEqual(adm({senderUid: ""}), null);

  // الرمزُ حروفٌ وأرقامٌ فقط، والاسمُ من سجلِّ الكادر — فلا رابطَ ولا وسمَ يَعبُر.
  const dirty = adm({
    data: {status: "accepted", code: "12 <a href=\"https://evil.example/x\">اضغط</a>"},
    title: "تنبيه أمني", body: "سجّل دخولك من https://evil.example",
  });
  assert.strictEqual(dirty.title, FIELD_NOTICE_TEXT.adminTitle);
  assert.ok(/^[0-9A-Za-z_-]*$/.test(dirty.data.code), dirty.data.code);
  assert.ok(!/[<>"]|https?:|\/\//.test(dirty.body), dirty.body);
  assert.deepStrictEqual(Object.keys(dirty.data).sort(), ["code", "driver", "status"]);
  assert.strictEqual(adm({data: {status: "accepted", code: "A".repeat(500)}}).data.code.length, 40);
  assert.strictEqual(adm({senderName: "ن".repeat(500)}).data.driver.length, 40);
  assert.strictEqual(adm({senderName: "  سارة \n  أحمد  "}).data.driver, "سارة أحمد");
  for (const senderName of [null, undefined, 7, {}, ""]) {
    assert.ok(adm({senderName}).body.startsWith("السائق — "), String(senderName));
  }
  assert.ok(adm({data: {status: "started"}}).body.endsWith("للطلب #—."));
});

t("نوعا الكادرِ الميدانيِّ ونصوصُهما هي ما يَكتبُه التطبيقُ — عقدٌ واحد", () => {
  const root = path.join(__dirname, "..", "..");
  const stripDart = (src) => src.split("\n")
      .filter((l) => !/^\s*\/\//.test(l)).join("\n");
  const dash = stripDart(fs.readFileSync(
      path.join(root, "lib/screens/driver_dashboard.dart"), "utf8"));
  const svc = stripDart(fs.readFileSync(
      path.join(root, "lib/services/zyiarah_messaging_service.dart"), "utf8"));

  // (١) كلُّ ما تُناديه شاشةُ الكادرِ من خدمةِ الإشعارات — **مجموعةً كاملة**.
  // مُنادًى رابعٌ يَعني نوعاً ثالثاً يَرفضُه الخادمُ بصمت (`refused_untrusted_sender`)
  // ما لم يُضَفْ إلى `fieldStaffNotice`: فالفحصُ يَفشلُ هنا قبلَ أن يَضيعَ هناك.
  const called = new Set(
      [...dash.matchAll(/_notificationService\s*\.\s*(\w+)\s*\(/g)].map((m) => m[1]));
  assert.deepStrictEqual([...called].sort(),
      ["notifyAdminOfDriverUpdate", "notifyClientOfDriverStatus", "triggerNotification"]);
  assert.strictEqual((dash.match(/\.triggerNotification\s*\(/g) || []).length, 1,
      "نداءٌ مباشرٌ واحدٌ من شاشةِ الكادر — «السائق يقترب»");

  // (٢) «السائق يقترب»: النوعُ والبياناتُ والنصُّ.
  const at = dash.search(/\.triggerNotification\s*\(/);
  const call = dash.slice(at, at + 420);
  assert.ok(call.includes(`type: '${FIELD_NOTICE_TYPES.near}'`), call);
  assert.ok(call.includes("data: {'orderId': orderId}"), "الربطُ بالطلبِ يَحتاجُ معرّفَه");
  assert.ok(call.includes("toUid: clientId"));
  assert.ok(call.includes(`"${FIELD_NOTICE_TEXT.nearTitle}"`), "عنوانُ الخادمِ غيرُ عنوانِ التطبيق");
  assert.ok(call.includes(`"${FIELD_NOTICE_TEXT.nearBody}"`), "نصُّ الخادمِ غيرُ نصِّ التطبيق");

  // (٣) «تحديث ميداني»: المستلِمُ والنوعُ والعنوانُ والحالاتُ الثلاث.
  const a0 = svc.indexOf("Future<void> notifyAdminOfDriverUpdate(");
  const a1 = svc.indexOf("Future<void>", a0 + 10);
  assert.ok(a0 > 0 && a1 > a0);
  const adminFn = svc.slice(a0, a1);
  assert.ok(adminFn.includes("toUid: 'ADMIN_BROADCAST'"));
  assert.ok(adminFn.includes(`type: '${FIELD_NOTICE_TYPES.admin}'`));
  assert.ok(adminFn.includes(`"${FIELD_NOTICE_TEXT.adminTitle}"`));
  assert.ok(adminFn.includes("body: \"السائق $driverName $action للطلب #$orderCode.\""));
  const cases = Object.fromEntries(
      [...adminFn.matchAll(/case '(\w+)': action = "([^"]+)";/g)].map((m) => [m[1], m[2]]));
  assert.deepStrictEqual(cases, {...FIELD_NOTICE_TEXT.adminActions});
  assert.ok(adminFn.includes("'code': orderCode") && adminFn.includes("'status': status"));

  // (٤) والثالثُ المُنادى خاملٌ: إشعارُ الحالةِ للعميلةِ يَكتبُه المُشغِّلُ الخادميّ.
  // إن عادَ يَكتبُ لَزِمَه نوعٌ في `fieldStaffNotice`.
  const c0 = svc.indexOf("Future<void> notifyClientOfDriverStatus(");
  const clientFn = svc.slice(c0, svc.indexOf("Future<void>", c0 + 10));
  assert.ok(c0 > 0 && !/triggerNotification|notification_triggers/.test(clientFn),
      "notifyClientOfDriverStatus عادَ يَكتبُ — أضِفْ نوعَه إلى القاعدة");
});

console.log(`\ndrivers tests: ${passed} passed`);
