// قواعدُ `transport_rides` على المُحاكي — رحلاتُ سائقي المؤسّسة.
// تشغيل: محاكي Firestore على :8080 ثمّ `node test/rules.fleet.test.js`.
//
// ما يَحرسُه: القراءةُ لسائقِ نقلٍ **نشطٍ** وحدَه — دورُ حسابِ الدخول **و**
// تصنيفُ مستندِ الكادر (`type`) **و** لا معطَّلٌ ولا موقوف — في الاستعلامَين
// كليهما، ولرحلتِه **ما دامت بيدِه** (accepted/driving/arrived). كان فرعُ
// «رحلتي» بلا شرطٍ غيرِ المعرّف: سائقٌ أُوقِفَ يَظلُّ يَقرأُ جوّالَ العميلة،
// ورحلةٌ انتهت تَبقى مقروءةً. والاستعلامانِ هنا **بشكلِ ما يُرسِلُه التطبيق**
// (`lib/widgets/driver_transport_rides.dart`)، فقاعدةٌ تَرفضُهما تُفرِغُ شاشتَه.
const fs = require("fs");
const path = require("path");
const {initializeTestEnvironment, assertFails, assertSucceeds} =
    require("@firebase/rules-unit-testing");
const {setDoc, updateDoc, deleteDoc, doc, getDoc, getDocs, collection, query, where} =
    require("firebase/firestore");

/** حالاتُ «رحلاتي» كما في `kFleetMineStatuses` بالتطبيق. */
const MINE_STATUSES = ["accepted", "driving", "arrived"];

(async () => {
  const env = await initializeTestEnvironment({
    projectId: "demo-zyiarah-rules",
    firestore: {rules: fs.readFileSync(path.resolve(__dirname, "../../firestore.rules"), "utf8"),
      host: "127.0.0.1", port: 8080},
  });
  let pass = 0; let fail = 0;
  const check = async (name, promise, ok) => {
    try {
      await (ok ? assertSucceeds(promise) : assertFails(promise));
      console.log(`  ✓ ${name}`);
      pass++;
    } catch (e) {
      console.error(`  ✗ ${name} — ${e.message}`);
      fail++;
    }
  };

  // مَن ليس سائقَ نقلٍ نشطاً، ولكلٍّ رحلةٌ مقبولةٌ باسمِه (`held_<uid>`): الرفضُ
  // يَشملُ العروضَ **ورحلتَه هو**، لا العروضَ وحدَها.
  const NOT_DRIVERS = {
    fdOff: ["موقوف", {role: "driver"}, {type: "driver", is_suspended: true}],
    fdInactive: ["معطَّل", {role: "driver"}, {type: "driver", is_active: false}],
    fdNoType: ["مستندُ كادرٍ بلا تصنيف", {role: "driver"}, {role: "driver", is_active: true}],
    fdTypeWorker: ["صُنِّفَ عاملةً وحسابُه سائق", {role: "driver"}, {type: "worker"}],
    fwTypeDriver: ["صُنِّفَ سائقاً وحسابُه عاملة", {role: "worker"}, {type: "driver"}],
    fdStaffWorker: ["staff_role عاملة فوقَ role سائق", {role: "driver", staff_role: "worker"}, {type: "driver"}],
    fdNoDoc: ["حسابُ سائقٍ بلا مستندِ كادر", {role: "driver"}, null],
  };

  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const put = (p, d) => setDoc(doc(db, p), d);
    await put("users/fd1", {role: "driver"});
    await put("drivers/fd1", {type: "driver", is_active: true});
    await put("users/fd2", {role: "driver"});
    await put("drivers/fd2", {type: "driver"});
    await put("users/fdStaff", {role: "client", staff_role: "driver"});
    await put("drivers/fdStaff", {type: "driver"});
    for (const [uid, [, user, driver]] of Object.entries(NOT_DRIVERS)) {
      await put(`users/${uid}`, user);
      if (driver) await put(`drivers/${uid}`, driver);
      await put(`transport_rides/held_${uid}`, {status: "accepted", driver_uid: uid, client_phone: "05"});
    }
    await put("users/fw", {role: "worker"});
    await put("drivers/fw", {type: "worker"});
    await put("users/fc", {role: "client"});
    await put("users/fadmin", {role: "admin", staff_role: "super_admin"});
    await put("transport_rides/open", {status: "offered", driver_uid: null});
    await put("transport_rides/mine", {status: "accepted", driver_uid: "fd1", client_phone: "05"});
    await put("transport_rides/mineDriving", {status: "driving", driver_uid: "fd1", client_phone: "05"});
    await put("transport_rides/mineArrived", {status: "arrived", driver_uid: "fd1", client_phone: "05"});
    await put("transport_rides/done", {status: "completed", driver_uid: "fd1"});
    await put("transport_rides/gone", {status: "cancelled", driver_uid: "fd1"});
    await put("transport_rides/staffs", {status: "driving", driver_uid: "fdStaff"});
  });
  const as = (u) => env.authenticatedContext(u).firestore();
  const rides = (db) => collection(db, "transport_rides");
  const offers = (u) => getDocs(query(rides(as(u)), where("status", "==", "offered")));
  const mine = (u, of, statuses = MINE_STATUSES) => getDocs(query(rides(as(u)),
      where("driver_uid", "==", of), where("status", "in", statuses)));
  const ride = (u, id) => getDoc(doc(as(u), `transport_rides/${id}`));

  console.log("transport_rides:");
  await check("سائقٌ نشطٌ يَقرأُ العروضَ المفتوحة", offers("fd1"), true);
  await check("وسائقٌ بلا حقلِ is_active (مستندٌ قديم) كذلك", offers("fd2"), true);
  await check("ومَن دورُه في staff_role (يَسبقُ role) كذلك", offers("fdStaff"), true);
  await check("ويَقرأُ العرضَ الواحد", ride("fd1", "open"), true);
  await check("السائقُ يَقرأُ رحلاتِه باستعلامِ التطبيق", mine("fd1", "fd1"), true);
  await check("ومَن دورُه في staff_role يَقرأُ رحلاتِه", mine("fdStaff", "fdStaff"), true);
  for (const id of ["mine", "mineDriving", "mineArrived"]) {
    await check(`ويَقرأُ رحلتَه وهي بيدِه (${id})`, ride("fd1", id), true);
  }

  for (const [uid, [why]] of Object.entries(NOT_DRIVERS)) {
    await check(`${why} ⇒ لا عروض`, offers(uid), false);
    await check(`${why} ⇒ ولا العرضُ الواحد`, ride(uid, "open"), false);
    await check(`${why} ⇒ ولا «رحلاتي»`, mine(uid, uid), false);
    await check(`${why} ⇒ ولا رحلتُه المقبولة (فيها جوّالُ العميلة)`, ride(uid, `held_${uid}`), false);
  }
  await check("عاملةٌ ⇒ مرفوضة", offers("fw"), false);
  await check("عميلةٌ ⇒ مرفوضة", offers("fc"), false);
  await check("عميلةٌ ⇒ ولا العرضُ الواحد", ride("fc", "open"), false);
  await check("بلا دخولٍ ⇒ مرفوض",
      getDocs(query(rides(env.unauthenticatedContext().firestore()), where("status", "==", "offered"))), false);

  await check("رحلتُه انتهت ⇒ لا يَقرؤها", ride("fd1", "done"), false);
  await check("رحلتُه أُلغيت ⇒ لا يَقرؤها", ride("fd1", "gone"), false);
  await check("ولا يَستعلمُ ما انتهى من رحلاتِه", mine("fd1", "fd1", ["completed", "cancelled"]), false);
  await check("ولا ما انتهى مخلوطاً بما بيدِه", mine("fd1", "fd1", ["accepted", "completed"]), false);
  await check("ولا رحلاتِه بلا شرطِ الحالة",
      getDocs(query(rides(as("fd1")), where("driver_uid", "==", "fd1"))), false);
  await check("ولا المجموعةَ كلَّها", getDocs(rides(as("fd1"))), false);
  await check("ولا يَستعلمُ رحلاتِ غيرِه", mine("fd2", "fd1"), false);
  await check("ولا يَقرأُ رحلةً مقبولةً لغيرِه (فيها جوّالُ العميلة)", ride("fd2", "mine"), false);

  await check("الإدارةُ تَقرأُ الكلّ", getDocs(rides(as("fadmin"))), true);
  await check("والمنتهيةَ منها", ride("fadmin", "done"), true);

  await check("ولا سائقَ يَكتبُ رحلتَه بيدِه",
      updateDoc(doc(as("fd1"), "transport_rides/mine"), {status: "completed"}), false);
  await check("ولا يَقبلُ عرضاً بكتابةٍ مباشرة",
      updateDoc(doc(as("fd1"), "transport_rides/open"), {driver_uid: "fd1", status: "accepted"}), false);
  await check("ولا يُنشئُ رحلة",
      setDoc(doc(as("fd1"), "transport_rides/forged"), {status: "accepted", driver_uid: "fd1"}), false);
  await check("ولا يَحذفُها", deleteDoc(doc(as("fd1"), "transport_rides/mine")), false);
  await check("ولا الأدمن", updateDoc(doc(as("fadmin"), "transport_rides/open"), {status: "x"}), false);

  await env.cleanup();
  console.log(`\nfleet rules: ${pass} passed, ${fail} failed`);
  process.exit(fail ? 1 : 0);
})();
