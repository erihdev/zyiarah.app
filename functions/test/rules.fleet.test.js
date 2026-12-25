// قواعدُ `transport_rides` على المُحاكي — رحلاتُ سائقي المؤسّسة.
// تشغيل: محاكي Firestore على :8080 ثمّ `node test/rules.fleet.test.js`.
const fs = require("fs");
const path = require("path");
const {initializeTestEnvironment, assertFails, assertSucceeds} =
    require("@firebase/rules-unit-testing");
const {setDoc, updateDoc, doc, getDoc, getDocs, collection, query, where} =
    require("firebase/firestore");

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
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const put = (p, d) => setDoc(doc(db, p), d);
    await put("users/fd1", {role: "driver"});
    await put("drivers/fd1", {role: "driver", is_active: true});
    await put("users/fd2", {role: "driver"});
    await put("drivers/fd2", {role: "driver"});
    await put("users/fdOff", {role: "driver"});
    await put("drivers/fdOff", {role: "driver", is_suspended: true});
    await put("users/fw", {role: "worker"});
    await put("drivers/fw", {role: "worker"});
    await put("users/fc", {role: "client"});
    await put("users/fadmin", {role: "admin", staff_role: "super_admin"});
    await put("transport_rides/open", {status: "offered", driver_uid: null});
    await put("transport_rides/mine", {status: "accepted", driver_uid: "fd1", client_phone: "05"});
  });
  const as = (u) => env.authenticatedContext(u).firestore();
  const offers = (u) => getDocs(query(collection(as(u), "transport_rides"), where("status", "==", "offered")));
  const mine = (u, of) => getDocs(query(collection(as(u), "transport_rides"),
      where("driver_uid", "==", of), where("status", "in", ["accepted", "driving", "arrived"])));

  console.log("transport_rides:");
  await check("سائقٌ نشطٌ يَقرأُ العروضَ المفتوحة", offers("fd1"), true);
  await check("وسائقٌ بلا حقلِ is_active (مستندٌ قديم) كذلك", offers("fd2"), true);
  await check("موقوفٌ ⇒ مرفوض", offers("fdOff"), false);
  await check("عاملةٌ ⇒ مرفوضة", offers("fw"), false);
  await check("عميلةٌ ⇒ مرفوضة", offers("fc"), false);
  await check("السائقُ يَقرأُ رحلاتِه", mine("fd1", "fd1"), true);
  await check("ولا يَستعلمُ رحلاتِ غيرِه", mine("fd2", "fd1"), false);
  await check("ولا يَقرأُ رحلةً مقبولةً لغيرِه (فيها جوّالُ العميلة)",
      getDoc(doc(as("fd2"), "transport_rides/mine")), false);
  await check("الإدارةُ تَقرأُ الكلّ", getDocs(collection(as("fadmin"), "transport_rides")), true);
  await check("ولا سائقَ يَكتبُ رحلتَه بيدِه",
      updateDoc(doc(as("fd1"), "transport_rides/mine"), {status: "completed"}), false);
  await check("ولا يَقبلُ عرضاً بكتابةٍ مباشرة",
      updateDoc(doc(as("fd1"), "transport_rides/open"), {driver_uid: "fd1", status: "accepted"}), false);
  await check("ولا الأدمن", updateDoc(doc(as("fadmin"), "transport_rides/open"), {status: "x"}), false);

  await env.cleanup();
  console.log(`\nfleet rules: ${pass} passed, ${fail} failed`);
  process.exit(fail ? 1 : 0);
})();
