// Emulator rules test: verifies the deployed role-model fix — staff are separated
// by their real sub-role (staff_role) instead of every staff = super_admin.
// Run: firestore emulator on :8080, then `node test/rules.roles.test.js`.
const fs = require("fs");
const path = require("path");
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require("@firebase/rules-unit-testing");
const {setDoc, doc, updateDoc, getDoc, getDocs, collection, query, addDoc,
  where, limit, serverTimestamp, deleteDoc} = require("firebase/firestore");

(async () => {
  const testEnv = await initializeTestEnvironment({
    projectId: "demo-zyiarah-roles",
    firestore: {
      rules: fs.readFileSync(path.resolve(__dirname, "../../firestore.rules"), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });

  // Seed users + a couple of target docs with rules disabled.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    // staff created the buggy way: role='admin', real role in staff_role
    await setDoc(doc(db, "users/ordersMgr"), {role: "admin", staff_role: "orders_manager"});
    await setDoc(doc(db, "users/marketer"), {role: "admin", staff_role: "marketing_admin"});
    await setDoc(doc(db, "users/accountant"), {role: "admin", staff_role: "accountant_admin"});
    // bootstrapped super admin: role='admin', NO staff_role
    await setDoc(doc(db, "users/superA"), {role: "admin"});
    // a plain client
    await setDoc(doc(db, "users/client1"), {role: "client"});
    // هدفا «حذفِ حسابِ الكادر» (2026-12-30): مديرٌ عامٌّ وعميلةٌ لا يَمَسُّهما
    // فحصٌ آخر.
    await setDoc(doc(db, "users/delSuper"), {role: "admin"});
    await setDoc(doc(db, "admins/delSuper"), {role: "admin"});
    await setDoc(doc(db, "users/delClient"), {role: "client"});
    // ── موظّفونَ «معطَّلون» (2026-10-05) ───────────────────────────────────
    // مفتاحُ الإيقافِ كان يَكتبُ `admins/{id}.is_active` ولا قارئَ له في
    // المستودعِ كلِّه، فالمعطَّلُ يَعملُ كأنّ شيئاً لم يَكن. وُسِمَ الآن في
    // `users` (حيث تَقرأُ القواعدُ) — والبذرُ هنا بالصيغتَين: مستندُ
    // `admins` موجودٌ أيضاً، لأنّ `isAdmin()` يُجيزُ بمجرّدِ وجودِه.
    await setDoc(doc(db, "users/offMgr"),
        {role: "admin", staff_role: "orders_manager", is_active: false});
    await setDoc(doc(db, "admins/offMgr"),
        {role: "admin", staff_role: "orders_manager", is_active: false});
    await setDoc(doc(db, "users/offSuper"), {role: "admin", is_active: false});
    await setDoc(doc(db, "users/offMarketer"),
        {role: "admin", staff_role: "marketing_admin", is_active: false});
    // وعميلةٌ بالحقلِ نفسِه: لا يَمَسُّها الشرطُ (محصورٌ بمُعيِّناتِ الموظّفين).
    await setDoc(doc(db, "users/clientOff"),
        {role: "client", is_active: false});
    // عميلٌ له كودُ إحالةٍ مكتوبٌ سلفاً، وآخرُ بلا كود (أوّلُ توليد).
    await setDoc(doc(db, "users/refOwner"), {role: "client", referral_code: "AAAA1111"});
    await setDoc(doc(db, "users/refNew"), {role: "client"});
    // سائقٌ موقوفٌ إداريّاً (تدقيق 2026-11-11).
    await setDoc(doc(db, "users/drvSusp"), {role: "driver"});
    await setDoc(doc(db, "drivers/drvSusp"),
        {name: "س", is_active: false, is_suspended: true, is_available: false});
    // target docs
    await setDoc(doc(db, "system_configs/hourly_settings"), {max_orders_per_day: 10});
    await setDoc(doc(db, "products/p1"), {name: "x", price: 10});
    await setDoc(doc(db, "orders/o1"), {client_id: "someone", status: "pending", amount: 100});
    await setDoc(doc(db, "payroll_records/r1"), {amount: 100});
    await setDoc(doc(db, "store_orders/s1"), {client_id: "someone", is_paid: true, amount: 50});
    // كوبوناتٌ ثلاثة: مُعلَنٌ، مخفيٌّ (قناةٌ خاصّة)، وموجَّهٌ إلى client1.
    await setDoc(doc(db, "promo_codes/shown"),
        {code: "SHOWN10", status: "active", show_in_offers: true, value: 10});
    await setDoc(doc(db, "promo_codes/hidden"),
        {code: "PARTNER50", status: "active", show_in_offers: false, value: 50});
    await setDoc(doc(db, "promo_codes/mine"),
        {code: "REFabc10", status: "active", target_user_id: "client1", value: 10});
  });

  const asUser = (uid) => testEnv.authenticatedContext(uid).firestore();
  // مع ادّعاءِ بريدٍ في الرمز — قواعدُ `users` تُقارِنُ `email` بـ
  // `request.auth.token.email`.
  const asUserEmail = (uid, email) =>
    testEnv.authenticatedContext(uid, {email}).firestore();
  let pass = 0; let fail = 0;
  const check = async (name, promise, shouldSucceed) => {
    try {
      await (shouldSucceed ? assertSucceeds(promise) : assertFails(promise));
      console.log(`  ✓ ${name}`); pass++;
    } catch (e) {
      console.error(`  ✗ ${name} — ${e.message}`); fail++;
    }
  };

  console.log("Role separation via staff_role (deployed rules):");

  // orders_manager: manages orders, NOT super (system_configs), NOT marketing (products)
  await check("orders_mgr CAN update orders",
      updateDoc(doc(asUser("ordersMgr"), "orders/o1"), {status: "scheduled"}), true);
  await check("orders_mgr CANNOT write system_configs (super only)",
      updateDoc(doc(asUser("ordersMgr"), "system_configs/hourly_settings"), {max_orders_per_day: 99}), false);
  await check("orders_mgr CANNOT write products (marketing only)",
      updateDoc(doc(asUser("ordersMgr"), "products/p1"), {price: 5}), false);

  // marketing_admin: manages products, NOT orders
  await check("marketing CAN write products",
      updateDoc(doc(asUser("marketer"), "products/p1"), {price: 7}), true);
  await check("marketing CANNOT update orders (orders_mgr only)",
      updateDoc(doc(asUser("marketer"), "orders/o1"), {status: "completed"}), false);

  // accountant_admin: reads payroll, NOT orders, NOT products
  await check("accountant CAN read payroll",
      getDoc(doc(asUser("accountant"), "payroll_records/r1")), true);
  await check("accountant CANNOT update orders",
      updateDoc(doc(asUser("accountant"), "orders/o1"), {status: "completed"}), false);
  // سجل الفواتير الإلكترونية يجمع فواتير المتجر أيضاً — قراءة فقط.
  await check("accountant CAN read store_orders (invoice log)",
      getDoc(doc(asUser("accountant"), "store_orders/s1")), true);
  await check("accountant CANNOT update store_orders",
      updateDoc(doc(asUser("accountant"), "store_orders/s1"), {status: "processing"}), false);
  await check("marketing CANNOT read store_orders",
      getDoc(doc(asUser("marketer"), "store_orders/s1")), false);

  // bootstrapped super admin (no staff_role): can do everything
  await check("super CAN write system_configs",
      updateDoc(doc(asUser("superA"), "system_configs/hourly_settings"), {max_orders_per_day: 20}), true);
  await check("super CAN write products",
      updateDoc(doc(asUser("superA"), "products/p1"), {price: 9}), true);

  // plain client: none of the above
  await check("client CANNOT write products",
      updateDoc(doc(asUser("client1"), "products/p1"), {price: 1}), false);
  await check("client CANNOT write system_configs",
      updateDoc(doc(asUser("client1"), "system_configs/hourly_settings"), {max_orders_per_day: 1}), false);

  // ── حسابُ الدخولِ لا يَمحوه مديرُ الطلبات (2026-12-30) ─────────────────
  //
  // `deleteDriverAccount` نداءٌ يُجيزُ مديرَ الطلبات، وكان يَمحو حسابَ الدخولِ
  // لأيِّ معرّفٍ له مستندٌ في `drivers`. والفحصُ الأوّلُ هنا هو سببُ الثقب:
  // ذلك المستندُ يَكتبُه مديرُ الطلباتِ بأيِّ معرّف، فلا يَشهدُ على شيء. فصار
  // النداءُ يَحكمُ بـ`users/{id}` و`admins/{id}` (`isDeletableStaffAccount`)،
  // وسلامةُ ذلك الحكمِ قائمةٌ على ما يَليه: لو كتبَ مديرُ الطلباتِ أيّاً منها
  // لاجتازَه — فمَن وسَّعَ قاعدةً منها فتحَ الحذفَ من جديد.
  await check("orders_mgr CAN write a drivers doc under ANY id (so it proves nothing)",
      setDoc(doc(asUser("ordersMgr"), "drivers/delSuper"),
          {name: "x", role: "driver", type: "driver", is_active: true}), true);
  await check("orders_mgr CANNOT change a user's role",
      updateDoc(doc(asUser("ordersMgr"), "users/delClient"), {role: "driver"}), false);
  await check("orders_mgr CANNOT set a user's staff_role",
      updateDoc(doc(asUser("ordersMgr"), "users/delClient"), {staff_role: "driver"}), false);
  await check("orders_mgr CANNOT overwrite an existing user doc as a driver",
      setDoc(doc(asUser("ordersMgr"), "users/delClient"), {role: "driver"}), false);
  await check("orders_mgr CANNOT delete a user doc",
      deleteDoc(doc(asUser("ordersMgr"), "users/delClient")), false);
  await check("orders_mgr CANNOT delete an admins doc",
      deleteDoc(doc(asUser("ordersMgr"), "admins/delSuper")), false);
  await check("orders_mgr CANNOT request another account's deletion",
      setDoc(doc(asUser("ordersMgr"), "account_deletions/delClient"),
          {requested_at: serverTimestamp()}), false);

  // ── الإحالة: الكودُ يُكتب مرّةً، والرابطُ خادميٌّ بحت ──────────────────
  //
  // `applyReferralCode` يحلّ المُحيلَ بـ
  // `where('referral_code','==',code).limit(1)`. فمن يستطيع **تغيير** كوده
  // يضبطه على كود غيره فتُرجِع الاستعلامةُ أحدَ المستندَين، وقد تُنسب إحالةٌ
  // ومكافأتُها (50 ر.س) إلى غير صاحبها. والتوليدُ الأوّل يجب أن يبقى ممكناً:
  // `getOrCreateReferralCode` يكتبه من العميل.
  // (2026-11-11) الكودُ خادميٌّ بحت (`ensureReferralCode`): حتى الكتابةُ الأولى
  // مرفوضة، فهي كانت تُجيز لحسابٍ جديدٍ كتابةَ كودِ غيرِه.
  await check("client CANNOT write referral_code even when absent",
      updateDoc(doc(asUser("refNew"), "users/refNew"), {referral_code: "BBBB2222"}), false);

  // ── بريدُ السجلِّ يَجبُ أن يُطابقَ بريدَ المصادقة ──────────────────────
  //
  // `isAllowedEmailRecipient` يُجيزُ وجهةَ بريدٍ بالاستعلامِ
  // `users.where('email','==',…)`، وحارسُ المُرسِلِ كان يُقارِنُ الحقلَ
  // نفسَه بـ`recipientEmail` ليُجيزَ «عميلٌ يُرسلُ لبريدِه هو». فمن يَكتبُ
  // بريدَه `victim@x.com` يَجتازُ الحارسَين، ويُرسِلُ الخادمُ بريداً من
  // `no-reply@zyiarah.com` بعنوانٍ ونصٍّ من اختيارِه إلى أيِّ عنوان:
  // مُرحِّلٌ مفتوحٌ بنطاقِ الشركة.
  // ── `promo_codes`: السِرُّ هو الحارس ─────────────────────────────────
  //
  // كانت القراءةُ `if isLoggedIn()`: أيُّ عميلةٍ مسجَّلةٍ تَقرأُ **كلَّ** كودِ
  // خصمٍ من الـSDK، ومنها ما وسَمَته الإدارةُ `show_in_offers: false` كي
  // **لا** يُكشَف (تعليقُ `PromoCoupon`: «كي لا يُكشَفَ كودُ قناةٍ خاصّة…
  // لعمومِ العملاء»). قرارٌ في الواجهةِ وحدَها، والبياناتُ مكشوفةٌ خلفَها.
  //
  // وقواعدُ Firestore تُجيزُ استعلامَ قائمةٍ متى أثبتَ مُرشِّحُه الشرط:
  const promo = (db) => collection(db, "promo_codes");
  await check("promo: client lists show_in_offers==true -> ALLOWED",
      getDocs(query(promo(asUser("client1")),
          where("show_in_offers", "==", true))), true);
  await check("promo: client lists own targeted coupons -> ALLOWED",
      getDocs(query(promo(asUser("client1")),
          where("target_user_id", "==", "client1"))), true);
  // وما لا يُثبِتُ الشرطَ يُرفَض — وهذا هو جوهرُ التضييق.
  await check("promo: client lists the whole collection -> DENIED",
      getDocs(promo(asUser("client1"))), false);
  await check("promo: client queries by code (the old payment path) -> DENIED",
      getDocs(query(promo(asUser("client1")),
          where("code", "==", "PARTNER50"))), false);
  await check("promo: client lists another user's targeted coupons -> DENIED",
      getDocs(query(promo(asUser("client1")),
          where("target_user_id", "==", "refOwner"))), false);
  // وقراءةُ مستندٍ بعينِه تَتبعُ القاعدةَ نفسَها.
  await check("promo: client gets a hidden coupon by id -> DENIED",
      getDoc(doc(asUser("client1"), "promo_codes/hidden")), false);
  await check("promo: client gets an advertised coupon by id -> ALLOWED",
      getDoc(doc(asUser("client1"), "promo_codes/shown")), true);
  await check("promo: client gets own targeted coupon by id -> ALLOWED",
      getDoc(doc(asUser("client1"), "promo_codes/mine")), true);
  // والإدارةُ تَقرأُ المجموعةَ كلَّها — شاشةُ الكوبوناتِ تَعتمدُ عليه.
  await check("promo: admin lists the whole collection -> ALLOWED",
      getDocs(promo(asUser("superA"))), true);

  await check("email: client writes a foreign email on own doc -> DENIED",
      updateDoc(doc(asUserEmail("client1", "me@zyiarah.com"), "users/client1"),
          {email: "victim@example.com"}), false);
  await check("email: client writes her own auth email -> ALLOWED",
      updateDoc(doc(asUserEmail("client1", "me@zyiarah.com"), "users/client1"),
          {email: "me@zyiarah.com"}), true);
  // والمسارُ الشرعيُّ كما يَكتبُه التطبيقُ عند التسجيل (الجوّال مع البريد).
  await check("email: the signup update (phone + auth email) -> ALLOWED",
      updateDoc(doc(asUserEmail("client1", "me@zyiarah.com"), "users/client1"),
          {phone: "0501234567", email: "me@zyiarah.com"}), true);
  // ولا يُكسَرُ تعديلُ حقولٍ أخرى بلا لمسِ البريد.
  await check("email: unrelated profile field, email untouched -> ALLOWED",
      updateDoc(doc(asUser("client1"), "users/client1"), {name: "عميلة"}), true);
  await check("client CANNOT change an existing referral_code",
      updateDoc(doc(asUser("refOwner"), "users/refOwner"), {referral_code: "AAAA1111X"}), false);
  await check("client CANNOT hijack another user's code onto their own doc",
      updateDoc(doc(asUser("refNew"), "users/refNew"), {referral_code: "AAAA1111"}), false);
  await check("client CANNOT self-set referred_by",
      updateDoc(doc(asUser("client1"), "users/client1"), {referred_by: "refOwner"}), false);
  await check("client CANNOT self-set used_referral_code",
      updateDoc(doc(asUser("client1"), "users/client1"), {used_referral_code: "AAAA1111"}), false);
  // ولا يُمنع ما كان مسموحاً: حقولُ الملفّ العاديّة.
  await check("client CAN still edit their own name",
      updateDoc(doc(asUser("client1"), "users/client1"), {name: "سارة"}), true);

  // ─── رسائلُ التذاكر: ردٌّ مُلفَّقٌ باسمِ الفريق ──────────────────────
  //
  // قاعدةُ `messages` كانت `allow create` بلا قيدٍ على المحتوى، وأربعةُ
  // قُرّاءٍ يُقرّرونَ الكاتبَ من `senderRole`/`senderId`. وأثقلُها
  // `sendNotificationOnTicketReply`: الادّعاءُ يُدخِلُ الرسالةَ في فرعِ «ردُّ
  // الدعم» فيُسقِطُ تنبيهَ الإدارةِ عنها كلَّه.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "support_tickets/tk1"),
        {userId: "client1", subject: "س", status: "open"});
  });
  const tkMsgs = (uid) =>
    collection(asUser(uid), "support_tickets/tk1/messages");
  await check("ticket: client CANNOT forge a team reply in her own ticket",
      addDoc(tkMsgs("client1"), {
        text: "تم استرداد المبلغ كاملاً إلى بطاقتك ✅",
        senderRole: "admin", senderName: "فريق زيارة", senderId: "admin",
        sentAt: new Date(),
      }), false);
  await check("ticket: nor claim the admin role alone",
      addDoc(tkMsgs("client1"),
          {text: "x", senderRole: "admin", sentAt: new Date()}), false);
  await check("ticket: nor forge senderId=admin alone",
      addDoc(tkMsgs("client1"),
          {text: "x", senderId: "admin", sentAt: new Date()}), false);
  // ولا تَنتحلُ uid غيرِها (فالمِعيارُ البنيويُّ يُقرأُ «من الفريق»).
  await check("ticket: nor a foreign senderId",
      addDoc(tkMsgs("client1"),
          {text: "x", senderId: "someoneElse", sentAt: new Date()}), false);
  // ولا تُضيفُ `senderUid` — وهو المِعيارُ الذي يَكتبُه الأدمنُ وحدَه.
  await check("ticket: nor smuggle senderUid",
      addDoc(tkMsgs("client1"),
          {text: "x", senderUid: "a9", sentAt: new Date()}), false);
  // ولا يُكسَرُ مسارُ التطبيقِ: الحقولُ التي تَكتبُها الشاشةُ فعلاً تمرّ.
  await check("ticket: the app's own client reply -> ALLOWED",
      addDoc(tkMsgs("client1"), {
        senderId: "client1", senderRole: "user", text: "مرحباً",
        sentAt: new Date(),
      }), true);
  await check("ticket: and the first message (no senderRole) -> ALLOWED",
      addDoc(tkMsgs("client1"),
          {senderId: "client1", text: "نصّ التذكرة", sentAt: new Date()}),
      true);
  // ومَن ليست صاحبةَ التذكرةِ لا تَكتبُ فيها أصلاً.
  await check("ticket: a stranger CANNOT post in someone else's ticket",
      addDoc(tkMsgs("client2"),
          {senderId: "client2", senderRole: "user", text: "x",
            sentAt: new Date()}), false);

  // ─── وثيقةُ التذكرةِ نفسُها: حقلانِ لا غير ──────────────────────────
  //
  // شرطُ المِلكيّةِ يَقرأُ المستندَ **القائمَ**، و`request.resource` كان بلا
  // قيد. وما تَكتبُه الشاشةُ `status: 'open'` و`updatedAt` عند ردِّها.
  //
  // **ومستندٌ لكلِّ فحص** عن قصد: تلفيقُ `userId` ينقلُ المِلكيّةَ، فلو
  // تَشاركت الفحوصُ مستنداً واحداً لَرُفِضَ ما بعدَه بشرطِ المِلكيّةِ لا
  // بتقييدِ الحقول — أي نتيجةٌ صحيحةٌ **بالمصادفة**.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const id of ["tkA", "tkB", "tkC", "tkD", "tkE", "tkF"]) {
      await setDoc(doc(db, `support_tickets/${id}`), {
        userId: "client1", userEmail: "real@c.com", subject: "س",
        status: "replied",
      });
    }
  });
  const tkDoc = (uid, id) => doc(asUser(uid), `support_tickets/${id}`);
  await check("ticket doc: client CANNOT forge userEmail (هُويّةُ المشتكية)",
      updateDoc(tkDoc("client1", "tkA"),
          {userEmail: "victim@example.com"}), false);
  await check("ticket doc: nor reassign userId to someone else",
      updateDoc(tkDoc("client1", "tkB"), {userId: "client2"}), false);
  await check("ticket doc: nor resolve her own ticket out of the queue",
      updateDoc(tkDoc("client1", "tkC"),
          {status: "resolved", updatedAt: new Date()}), false);
  await check("ticket doc: nor rewrite the subject after it was read",
      updateDoc(tkDoc("client1", "tkD"), {subject: "شيء آخر"}), false);
  // ولا يُكسَرُ مسارُ التطبيق: إعادةُ الفتحِ عند إرسالِ ردِّها.
  await check("ticket doc: the app's own reopen -> ALLOWED",
      updateDoc(tkDoc("client1", "tkE"),
          {status: "open", updatedAt: new Date()}), true);
  // والأدمنُ بلا قيدٍ (يَكتبُ `replied`/`resolved` و`lastMessage`).
  await check("ticket doc: admin CAN resolve",
      updateDoc(tkDoc("superA", "tkF"),
          {status: "resolved", lastMessage: "تم", updatedAt: new Date()}),
      true);
  // ومَن ليست صاحبةَ التذكرةِ لا تُحدّثُها بحال.
  await check("ticket doc: a stranger CANNOT update it",
      updateDoc(tkDoc("client2", "tkE"),
          {status: "open", updatedAt: new Date()}), false);

  // ═══ موظّفٌ موقوفٌ لا يَعملُ (STAGE-C) ═══
  //
  // الحالةُ قبلَ الإصلاح: `admins/{id}.is_active` بلا قارئٍ في المستودعِ
  // كلِّه، فمفتاحُ «الإيقاف» زينةٌ — ومَن أوقفَه المالكُ يُحدِّثُ الطلباتَ
  // ويَحذفُ المناطقَ ويَبثُّ كأنّه نشط. واختبارُ قضمٍ يُثبِتُ ذلك: بإزالةِ
  // `staffEnabled()` تَنجحُ الأربعةُ التاليةُ كلُّها.
  // ─── عقود: «الاعتمادُ لِما لم يُدفَع بعد» ────────────────────────────
  // زرُّ «اعتماد العقد» كان مشروطاً بـ`status == 'pending'` وحدَها، وعقدٌ
  // فشلَ تفعيلُه يَسكنُ تلك الحالةَ — فالكتابةُ تُطالِبُ مَن دفعَ بالدفعِ
  // و**تُخرِجُه من نافذةِ الإنقاذ** (`is_paid == true && status == pending`).
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "contracts/cPaid"),
        {userId: "client1", status: "pending", is_paid: true, planPrice: 500,
          planVisits: 4});
    await setDoc(doc(db, "contracts/cUnpaid"),
        {userId: "client1", status: "pending", is_paid: false, planPrice: 500,
          planVisits: 4});
    await setDoc(doc(db, "contracts/cPaidApproved"),
        {userId: "client1", status: "approved_waiting_payment", is_paid: true,
          planPrice: 500, planVisits: 4});
    await setDoc(doc(db, "contracts/cOld"),
        {userId: "client1", status: "pending", planPrice: 500, planVisits: 4});
  });

  await check("contract: approving a PAID pending contract -> DENIED",
      updateDoc(doc(asUser("ordersMgr"), "contracts/cPaid"),
          {status: "approved_waiting_payment"}), false);
  // غيرُ المدفوعِ هو موضعُ الاعتمادِ الشرعيُّ — وهذا ما يَمنعُ أن يكونَ
  // التضييقُ إقفالاً لخطوةِ الاعتمادِ كلِّها.
  await check("contract: approving an UNPAID pending contract -> ALLOWED",
      updateDoc(doc(asUser("ordersMgr"), "contracts/cUnpaid"),
          {status: "approved_waiting_payment"}), true);
  // والمنعُ على **الانتقالِ** لا على الحالةِ الناتجة: تعديلٌ آخرُ على عقدٍ
  // مدفوعٍ يَحملُها سلفاً يَبقى مسموحاً، وإلّا حُجِبَ كلُّ عملٍ إداريٍّ عليه.
  await check("contract: another field on a paid approved contract -> ALLOWED",
      updateDoc(doc(asUser("ordersMgr"), "contracts/cPaidApproved"),
          {adminNote: "x"}), true);
  // ومستندٌ قديمٌ بلا `is_paid` لا يُحجَبُ: قراءةُ غائبٍ في القواعدِ تَرفضُ
  // الكتابةَ، فـ`.get('is_paid', false)` لا القوسُ المباشر.
  await check("contract: approving a legacy contract with no is_paid -> ALLOWED",
      updateDoc(doc(asUser("ordersMgr"), "contracts/cOld"),
          {status: "approved_waiting_payment"}), true);

  // ─── عقود: فرعُ تحديثِ المالكِ يَحجبُ ما يَحجبُه الإنشاء ──────────────
  // `contractServerFields()` كانت قائمةَ الإنشاءِ وحدَه، وفرعُ المالكِ يَمنعُ
  // سبعةَ حقولٍ — فتلفيقُ `plan_validation_failed` (يُظهِرُ للأدمنِ سبباً لم
  // يُكتَب ويُخرِجُ العقدَ من مكنسةِ الإنقاذ) أو `contract_visits_pending` أو
  // نقلُ العقدِ بـ`userId` كان يَمُرُّ بالتحديثِ بعد الإنشاء. مستندٌ لكلِّ فحص.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const id of ["cOwn1", "cOwn2", "cOwn3", "cOwn4", "cOwn5", "cOwn6", "cOwn7"]) {
      await setDoc(doc(db, `contracts/${id}`),
          {userId: "client1", status: "pending", is_paid: false,
            planPrice: 500, planVisits: 4});
    }
  });
  await check("contract owner: CANNOT set plan_validation_failed",
      updateDoc(doc(asUser("client1"), "contracts/cOwn1"),
          {plan_validation_failed: true}), false);
  await check("contract owner: CANNOT change userId",
      updateDoc(doc(asUser("client1"), "contracts/cOwn2"),
          {userId: "client2"}), false);
  await check("contract owner: CANNOT set visits_remaining",
      updateDoc(doc(asUser("client1"), "contracts/cOwn3"),
          {visits_remaining: 99}), false);
  await check("contract owner: CANNOT set contract_visits_pending",
      updateDoc(doc(asUser("client1"), "contracts/cOwn4"),
          {contract_visits_pending: true}), false);
  // زرُّ الاسترداد يُرسِلُ `moyasar_payment_id` المخزَّنَ إلى ميسر — فكتابتُه
  // بيدِ المالكِ كانت تُوجِّهُ الاسترداد إلى دفعةِ غيرِه.
  await check("contract owner: CANNOT plant moyasar_payment_id",
      updateDoc(doc(asUser("client1"), "contracts/cOwn6"),
          {moyasar_payment_id: "pay_someone_else"}), false);
  await check("contract owner: CANNOT pre-mark payment_status refunded",
      updateDoc(doc(asUser("client1"), "contracts/cOwn7"),
          {payment_status: "refunded"}), false);
  // والفاتورةُ تُكتَبُ من شاشةِ الدفعِ على مستندِ العقد — التضييقُ لا يَمسُّها.
  await check("contract owner: CAN write invoice_pdf fields",
      updateDoc(doc(asUser("client1"), "contracts/cOwn5"),
          {invoice_pdf_url: "https://x", invoice_pdf_status: "ready"}), true);

  await check("staff off: orders_manager CANNOT update an order",
      updateDoc(doc(asUser("offMgr"), "orders/o1"), {status: "assigned"}),
      false);
  await check("staff off: super_admin CANNOT write system_configs",
      setDoc(doc(asUser("offSuper"), "system_configs/hourly_settings"),
          {max_orders_per_day: 7}, {merge: true}), false);
  await check("staff off: marketing_admin CANNOT write a product",
      setDoc(doc(asUser("offMarketer"), "products/p1"), {price: 1},
          {merge: true}), false);
  // و`isAdmin()` يُجيزُ بمجرّدِ وجودِ مستندِ `admins` — فالشرطُ يَسبقُ ذلك.
  await check("staff off: an existing admins doc does NOT revive access",
      getDoc(doc(asUser("offMgr"), "users/client1")), false);
  // والعميلةُ بالحقلِ نفسِه لا يَمَسُّها الشرط: تَقرأُ مستندَها كما كانت.
  await check("client with is_active:false is untouched by the staff gate",
      getDoc(doc(asUser("clientOff"), "users/clientOff")), true);
  // والنشطُ ما زال يَعمل — فالتضييقُ ليس إقفالاً للإدارة.
  await check("an active orders_manager still updates an order",
      updateDoc(doc(asUser("ordersMgr"), "orders/o1"), {status: "scheduled"}),
      true);

  // ══════════════════════════════════════════════════════════════════
  // استعلامُ قائمةٍ لا يُثبِتُ قاعدتَه يُرفَضُ كلُّه (2026-10-06)
  // ══════════════════════════════════════════════════════════════════
  // قواعدُ Firestore ليست مُرشِّحات: استعلامُ قائمةٍ يُرفَضُ ما لم تَضمَنْ
  // قيودُه أنّ كلَّ مستندٍ يُعيدُه يُحقّقُ الشرط. وهذه الفحوصُ هي **البرهانُ**
  // على ثلاثةِ استعلاماتٍ كانت في العميلِ — لا استنتاجاً من القاعدة:
  //   • `users` بـ`referral_code`: فحصُ تصادمِ كودِ الإحالة. كان يَرمي بلا
  //     `try`، فلا عميلةَ تَحصلُ على كودٍ أبداً وبرنامجُ الإحالةِ كلُّه
  //     يَبدأُ بذلك الكود. انتقلَ إلى `exports.ensureReferralCode`.
  //   • `orders` بـ`contract_id` وحدَه: جدولُ زياراتِ العقدِ في الـPDF. يَسقطُ
  //     على `catch` موثَّقٍ فيُطبَعُ العقدُ بلا مواعيد — **للأدمنِ يَعملُ
  //     ولها لا**. وإضافةُ `client_id` تُثبِتُ القاعدةَ (الفحصُ الثالث).
  //   • `drivers` بـ`phone`: احتياطُ تحديدِ الدور. يَفشلُ مُغلَقاً إلى شاشةِ
  //     «الدورُ غيرُ متاح»، وبقي موثَّقاً أنّه غيرُ قابلٍ للنجاح.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "users/refOther"),
        {role: "client", referral_code: "ZZZZ9999"});
    await setDoc(doc(db, "contracts/kProve"),
        {userId: "client1", status: "active"});
    await setDoc(doc(db, "orders/oProve"),
        {client_id: "client1", contract_id: "kProve", visit_index: 1});
  });
  await check("client CANNOT list users by referral_code (collision check)",
      getDocs(query(collection(asUser("client1"), "users"),
          where("referral_code", "==", "ZZZZ9999"), limit(1))), false);
  await check("client CANNOT list orders by contract_id alone (PDF visits)",
      getDocs(query(collection(asUser("client1"), "orders"),
          where("contract_id", "==", "kProve"))), false);
  await check("client CAN list orders by contract_id + own client_id",
      getDocs(query(collection(asUser("client1"), "orders"),
          where("contract_id", "==", "kProve"),
          where("client_id", "==", "client1"))), true);
  await check("client CANNOT list drivers by phone (role fallback)",
      getDocs(query(collection(asUser("client1"), "drivers"),
          where("phone", "==", "500000000"), limit(1))), false);

  // ══════════════════════════════════════════════════════════════════
  // تجربةُ الواجهةِ: مستمعٌ مرفوضٌ في كلِّ جلسة (2026-10-06)
  // ══════════════════════════════════════════════════════════════════
  // `ZyiarahConfigProvider` كان يُنشَأُ في `main.dart` لكلِّ جلسةٍ ويَفتحُ
  // مستمعاً على `config/ux_experiments` ليَقرأَ لونَ زرِّ الدفع. وقاعدةُ
  // `config/{configId}` هي `isSuperAdmin()` وحدَه — فالقراءةُ مرفوضةٌ لكلِّ
  // عميلةٍ وسائق، و`onError` كان `debugPrint`اً وحدَه (لا يُجمَع). وهذا هو
  // **البرهانُ** على الرفضِ لا استنتاجاً من نصِّ القاعدة، وهو ما يُفسِّرُ
  // حذفَ المُزوِّدِ في `test/checkout_button_color_test.dart`.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "config/ux_experiments"),
        {checkout_button_color: "#2563EB"});
  });
  await check("client CANNOT read config/ux_experiments (UX experiment)",
      getDoc(doc(asUser("client1"), "config/ux_experiments")), false);
  await check("orders_manager CANNOT read it either (super_admin only)",
      getDoc(doc(asUser("ordersMgr"), "config/ux_experiments")), false);
  await check("super_admin CAN read it — القاعدةُ ليست إقفالاً تامّاً",
      getDoc(doc(asUser("superA"), "config/ux_experiments")), true);

  // ── تدقيق 2026-11-11 ────────────────────────────────────────────────
  await check("suspended driver CANNOT lift own suspension",
      updateDoc(doc(asUser("drvSusp"), "drivers/drvSusp"),
          {is_active: true, is_suspended: false}), false);
  await check("driver CAN still toggle own availability",
      updateDoc(doc(asUser("drvSusp"), "drivers/drvSusp"),
          {is_available: true}), true);
  await check("self-signup CANNOT carry a referral_code",
      setDoc(doc(asUser("newbie1"), "users/newbie1"),
          {name: "ن", role: "client", referral_code: "AAAA1111"}), false);
  await check("self-signup without it still ALLOWED",
      setDoc(doc(asUser("newbie2"), "users/newbie2"),
          {name: "ن", role: "client"}), true);
  await check("ticket create with a foreign userEmail -> DENIED",
      setDoc(doc(asUser("client1"), "support_tickets/tkForged"),
          {userId: "client1", userEmail: "victim@example.com",
            subject: "x", status: "open"}), false);
  await check("ticket create without userEmail -> ALLOWED",
      setDoc(doc(asUser("client1"), "support_tickets/tkPlain"),
          {userId: "client1", subject: "x", status: "open"}), true);

  await check("self-signup with an invented role -> DENIED",
      setDoc(doc(asUser("newbie3"), "users/newbie3"),
          {name: "ن", role: "x"}), false);
  await check("self-signup with a foreign email -> DENIED",
      setDoc(doc(asUser("newbie4"), "users/newbie4"),
          {name: "ن", role: "client", email: "victim@example.com"}), false);
  await check("ticket created already resolved -> DENIED",
      setDoc(doc(asUser("client1"), "support_tickets/tkClosed"),
          {userId: "client1", subject: "x", status: "resolved"}), false);
  await check("ticket with a future createdAt -> DENIED",
      setDoc(doc(asUser("client1"), "support_tickets/tkFuture"),
          {userId: "client1", subject: "x", status: "open",
            createdAt: new Date(Date.now() + 864e5 * 365)}), false);
  await check("ticket with server createdAt -> ALLOWED",
      setDoc(doc(asUser("client1"), "support_tickets/tkNow"),
          {userId: "client1", subject: "x", status: "open",
            createdAt: serverTimestamp()}), true);

  await testEnv.cleanup();
  console.log(`\nRole test: ${pass} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
