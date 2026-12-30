// فحصُ مُحاكٍ: ما يَبلغُ غيرَ الكادرِ الميدانيِّ من طابورِ الإشعارات.
// تشغيل: مُحاكي Firestore على :8080 ثمّ `node test/notification_field_staff.test.js`
// (ضمن `npm run test:emulator`).
//
// `drivers.test.js` يُثبّتُ القاعدةَ (`fieldStaffNotice`) و`notification_trust.test.js`
// يُثبّتُ أنّ المُعالِجَ يَسألُها — وكلاهما يَقرأُ نصّاً. هذا يُشغِّلُ المُعالِجَ نفسَه
// على مستنداتٍ حقيقيّةٍ ويَقرأُ **ما كُتبَ للمستلِم**: فحسابُ عاملةٍ أو سائقِ نقلٍ
// لا يَبلغُ غيرَه منه إلّا نوعاه، بنصِّ الخادم، ولا بريدَ منه إلى غيرِه؛ والإدارةُ
// والعميلُ على ما كانا.
process.env.FIRESTORE_EMULATOR_HOST = "127.0.0.1:8080";
process.env.GCLOUD_PROJECT = "demo-zyiarah-rules";
process.env.FIREBASE_CONFIG = JSON.stringify({projectId: "demo-zyiarah-rules"});
// فرعُ «البريدِ إلى نفسِه» يَقرأُ بريدَ المصادقة. لا مُحاكيَ مصادقةٍ هنا، فالعنوانُ
// منفذٌ مغلق: القراءةُ تَفشلُ فوراً ومحليّاً (والمُعالِجُ يَعُدُّ الفشلَ رفضاً) بدلَ
// أن تَبحثَ عن اعتمادٍ حقيقيّ.
process.env.FIREBASE_AUTH_EMULATOR_HOST = "127.0.0.1:9";
delete process.env.RESEND_API_KEY;

const assert = require("assert");
const myFns = require("../index.js");
const {getFirestore} = require("firebase-admin/firestore");
const {FIELD_NOTICE_TEXT} = require("../drivers");
const db = getFirestore();

let pass = 0; let fail = 0;
const ok = (name, cond, detail) => {
  if (cond) {
    console.log(`  ✓ ${name}`); pass++;
  } else {
    console.error(`  ✗ ${name}${detail ? " — " + detail : ""}`); fail++;
  }
};
const same = (a, b) => {
  try {
    assert.deepStrictEqual(a, b); return true;
  } catch {
    return false;
  }
};

// معرّفُ كلِّ مستندِ طابورٍ فريدٌ لهذا التشغيل: المُحاكي يَحتفظُ بما كُتبَ فيه، وأثرُ
// تشغيلٍ سابقٍ (`notifications/trig_<id>`) كان سيُقرأُ هنا «وصلَها شيء» زوراً.
const RUN = `${Date.now().toString(36)}${process.pid.toString(36)}`;
let seq = 0;
const threw = [];
/**
 * يَكتبُ مستندَ طابورٍ كما يَكتبُه التطبيق، ويُشغِّلُ المُعالِجَ عليه.
 * @param {object} doc حقولُ المستند
 * @return {Promise<{id: string, trig: object, inbox: object|null, admin: object|null}>}
 */
async function fire(doc) {
  const id = `fs_${RUN}_${++seq}`;
  const ref = db.collection("notification_triggers").doc(id);
  await ref.set({processed: false, ...doc});
  try {
    await myFns.processNotificationTriggers.run({data: await ref.get(), params: {id}});
  } catch (e) {
    // المُعالِجُ يَرمي ليُعادَ تشغيلُه (بريدٌ مسموحٌ بلا مفتاحِ إرسال، مثلاً). لا حالةَ
    // هنا يُنتظَرُ فيها ذلك، فتُجمَعُ وتُفحَصُ في آخرِ الملفّ.
    threw.push(`${doc.createdBy} ${doc.type}: ${e.message}`);
  }
  const [trig, inbox, admin] = await Promise.all([
    ref.get(),
    db.collection("notifications").doc(`trig_${id}`).get(),
    db.collection("admin_notifications").doc(`admin_trig_${id}`).get(),
  ]);
  return {
    id, trig: trig.data(),
    inbox: inbox.exists ? inbox.data() : null,
    admin: admin.exists ? admin.data() : null,
  };
}

const EVIL_TITLE = "تنبيه من زيارة: ادفعي الآن";
const EVIL_BODY = "سدّدي من https://evil.example/pay";

(async () => {
  await Promise.all([
    db.collection("users").doc("w1").set({role: "worker"}),
    db.collection("drivers").doc("w1").set({name: "سارة", type: "worker", is_active: true}),
    db.collection("users").doc("t1").set({role: "driver"}),
    db.collection("drivers").doc("t1").set({name: "خالد", type: "driver", is_active: true}),
    // الهيئةُ التي يَحملُها الكادرُ في السجلّ: `role: admin` والدورُ الحقيقيُّ في staff_role.
    db.collection("users").doc("w3").set({role: "admin", staff_role: "worker"}),
    db.collection("users").doc("adm").set({role: "admin", staff_role: "orders_manager"}),
    db.collection("users").doc("c1").set({role: "client", email: "c1@example.com"}),
    db.collection("users").doc("c2").set({role: "client"}),
    db.collection("orders").doc("o1").set({
      client_id: "c1", driver_id: "w1", worker_ids: ["w1"], status: "on_the_way",
    }),
  ]);

  console.log("طابورُ الإشعارات — الكادرُ الميدانيّ:");

  // 1. «السائق يقترب» لعميلةِ طلبِها: يَصلُ، بنصِّ الخادمِ لا بما كتبَه الحساب.
  const near = await fire({
    createdBy: "w1", toUid: "c1", type: "driver_near",
    title: EVIL_TITLE, body: EVIL_BODY,
    data: {orderId: "o1", url: "https://evil.example", code: "ZY-999"},
  });
  ok("driver_near لعميلةِ الطلب: يُعالَج ولا يُرفَض",
      near.trig.processed === true && near.trig.status !== "refused_untrusted_sender",
      JSON.stringify(near.trig.status));
  ok("…ويَصلُها بعنوانِ الخادمِ ونصِّه", near.inbox &&
      near.inbox.title === FIELD_NOTICE_TEXT.nearTitle &&
      near.inbox.body === FIELD_NOTICE_TEXT.nearBody,
  JSON.stringify(near.inbox));
  ok("…ومربوطاً بالطلبِ لا برمزٍ من اختيارِه",
      near.inbox && near.inbox.userId === "c1" && near.inbox.relatedId === "o1");

  // 2. أيُّ نوعٍ آخرَ إلى عميلة: مرفوض، ولا يَبلغُها شيء.
  for (const type of ["order_update", "hybrid", "support_reply"]) {
    const r = await fire({
      createdBy: "w1", toUid: "c1", type, title: EVIL_TITLE, body: EVIL_BODY,
      data: {orderId: "o1"},
    });
    ok(`عاملة → عميلة بنوع ${type}: مرفوض بلا أثر`,
        r.trig.status === "refused_untrusted_sender" && r.inbox === null,
        JSON.stringify([r.trig.status, r.inbox]));
  }

  // 3. «السائق يقترب» لغيرِ عميلةِ الطلب، ومن حسابٍ ليس على الطلب.
  const wrongClient = await fire({
    createdBy: "w1", toUid: "c2", type: "driver_near", title: "x", body: "y",
    data: {orderId: "o1"},
  });
  ok("driver_near لعميلةٍ ليست صاحبةَ الطلب: مرفوض",
      wrongClient.trig.status === "refused_untrusted_sender" && wrongClient.inbox === null);
  const notOnOrder = await fire({
    createdBy: "t1", toUid: "c1", type: "driver_near", title: "x", body: "y",
    data: {orderId: "o1"},
  });
  ok("سائقُ نقلٍ ليس على الطلب: مرفوض",
      notOnOrder.trig.status === "refused_untrusted_sender" && notOnOrder.inbox === null);
  const ghost = await fire({
    createdBy: "w1", toUid: "c1", type: "driver_near", title: "x", body: "y",
    data: {orderId: "no_such_order"},
  });
  ok("طلبٌ لا وجودَ له: مرفوض",
      ghost.trig.status === "refused_untrusted_sender" && ghost.inbox === null);
  const pathId = await fire({
    createdBy: "w1", toUid: "c1", type: "driver_near", title: "x", body: "y",
    data: {orderId: "o1/sub/x"},
  });
  ok("معرّفُ طلبٍ بشرطة: مرفوضٌ لا خطأ",
      pathId.trig.status === "refused_untrusted_sender" && pathId.inbox === null);

  // 4. الهيئةُ `role: admin` + `staff_role: worker` ميدانيّةٌ لا إداريّة.
  const shaped = await fire({
    createdBy: "w3", toUid: "c1", type: "hybrid", title: EVIL_TITLE, body: EVIL_BODY,
  });
  ok("role:admin + staff_role:worker → عميلة: مرفوض",
      shaped.trig.status === "refused_untrusted_sender" && shaped.inbox === null);

  // 5. «تحديث ميداني» للإدارة: يَصلُ، بنصِّ الخادمِ واسمِ السجلّ.
  const upd = await fire({
    createdBy: "w1", toUid: "ADMIN_BROADCAST", type: "admin_driver_update",
    title: "تنبيه أمني", body: "سجّل دخولك من https://evil.example",
    data: {code: "ZY-7", status: "completed", driver: "<b>مدير النظام</b>", url: "x"},
  });
  ok("admin_driver_update: يَصلُ الإدارةَ بنصِّ الخادم", upd.admin &&
      upd.admin.title === FIELD_NOTICE_TEXT.adminTitle &&
      upd.admin.body === "السائق سارة أتم المهمة ✨ للطلب #ZY-7.",
  JSON.stringify(upd.admin && [upd.admin.title, upd.admin.body]));
  ok("…وبياناتُه ما بناه الخادمُ وحدَه", upd.admin &&
      same(upd.admin.data, {code: "ZY-7", status: "completed", driver: "سارة"}),
  JSON.stringify(upd.admin && upd.admin.data));

  // 6. بثٌّ إداريٌّ بنوعٍ آخر — ومنه أنواعٌ تُرسِلُ بريداً إلى الإدارة: مرفوض.
  for (const type of ["new_order_admin", "admin_order_alert", "hybrid"]) {
    const r = await fire({
      createdBy: "t1", toUid: "ADMIN_BROADCAST", type, title: EVIL_TITLE, body: EVIL_BODY,
    });
    ok(`سائقُ نقل → بثُّ الإدارة بنوع ${type}: مرفوضٌ بلا أثرٍ ولا بريد`,
        r.trig.status === "refused_untrusted_sender" && r.admin === null &&
        r.trig.emailStatus === undefined,
        JSON.stringify([r.trig.status, r.trig.emailStatus]));
  }
  const badStatus = await fire({
    createdBy: "w1", toUid: "ADMIN_BROADCAST", type: "admin_driver_update",
    title: "x", body: "y", data: {code: "1", status: "constructor"},
  });
  ok("admin_driver_update بحالةٍ غيرِ معروفة: مرفوض",
      badStatus.trig.status === "refused_untrusted_sender" && badStatus.admin === null);

  // 7. بريدٌ من الكادرِ إلى عنوانٍ مسجَّلٍ ليس له: يُرفَضُ المُرسِل.
  const mail = await fire({
    createdBy: "w1", type: "email", recipientEmail: "c1@example.com",
    title: "فاتورتك من زيارة", body: "<a href=\"https://evil.example\">ادفعي</a>",
  });
  ok("بريدُ عاملةٍ إلى عميلة: refused_non_staff_sender",
      mail.trig.emailStatus === "refused_non_staff_sender" && mail.trig.processed === true,
      JSON.stringify([mail.trig.emailStatus, mail.trig.error]));

  // 8. إلى نفسِه: كما العميل — يَمرُّ بنصِّه هو (لا يَبلغُ غيرَه).
  const self = await fire({
    createdBy: "w1", toUid: "w1", type: "order_update", title: "ملاحظة", body: "لي",
  });
  ok("الكادرُ إلى نفسِه: يَمرُّ بنصِّه", self.inbox &&
      self.inbox.userId === "w1" && self.inbox.title === "ملاحظة");

  // 9. والإدارةُ على ما كانت: نصُّها هي إلى أيِّ مستخدم.
  const adm = await fire({
    createdBy: "adm", toUid: "c1", type: "support_reply",
    title: "ردّ الدعم", body: "تمّت معالجةُ طلبك.", data: {ticketId: "t9"},
  });
  ok("الإدارةُ → عميلة: يَصلُ بنصِّ الإدارةِ كما كان", adm.inbox &&
      adm.inbox.title === "ردّ الدعم" && adm.inbox.body === "تمّت معالجةُ طلبك.",
  JSON.stringify(adm.inbox));
  const admBroadcast = await fire({
    createdBy: "adm", toUid: "ADMIN_BROADCAST", type: "admin_note",
    title: "ملاحظة إدارية", body: "نصٌّ حرّ", data: {k: "v"},
  });
  ok("الإدارةُ → بثُّ الإدارة: بنصِّها وبياناتِها كما كان", admBroadcast.admin &&
      admBroadcast.admin.title === "ملاحظة إدارية" && same(admBroadcast.admin.data, {k: "v"}));

  // 10. والعميلُ على ما كان: لا يُخاطِبُ غيرَه.
  const client = await fire({
    createdBy: "c2", toUid: "c1", type: "driver_near", title: "x", body: "y",
    data: {orderId: "o1"},
  });
  ok("عميلٌ → عميلة: مرفوضٌ كما كان",
      client.trig.status === "refused_untrusted_sender" && client.inbox === null);

  ok("المُعالِجُ لم يَرمِ في أيِّ حالة", threw.length === 0, threw.join(" | "));

  console.log(`\nnotification_field_staff test: ${pass} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
