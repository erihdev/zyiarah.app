# قواعد R8 لإصدار أندرويد.
#
# حتى 2027-01-02 كان هذا الملف يُبقي كلَّ شيء: io.flutter.** وcom.google.firebase.**
# وcom.google.android.gms.** وkotlin.** وkotlinx.coroutines.** وokhttp3.** وokio.**
# وcom.google.gson.** وandroidx.browser.** كلُّها بـ { *; } — فكان التصغير مفعَّلاً
# اسمياً (isMinifyEnabled = true) وعاطلاً فعلياً، وGoogle Play حذّر على الإصدار 351
# أنّ نسبة إخفاء الرموز 20% دون الحدّ الأدنى 25% («تحسين رمز DEX أقل من الحدّ
# الأدنى»، المهلة فبراير 2027، وقد يؤثّر على الظهور في المتجر).
#
# كلُّ تلك المكتبات تشحن قواعدها الاستهلاكية (consumer rules) داخل حزمها، وإضافة
# Flutter لـGradle تُطبّق flutter_proguard_rules.pro بنفسها (تُبقي كلَّ ما ينفّذ
# FlutterPlugin). فالمطلوب هنا هو ما لا يُبقيه أحد غيرنا فقط.
# test/r8_shrink_guard_test.dart يثبّت مجموعة الأهداف كاملةً: إضافة -keep جديدة
# قرار يُراجَع لا سطر يُلصَق.

# ─── نقطة الدخول ──────────────────────────────────────────────────────────────
# يُشار إليها من AndroidManifest فيُبقيها R8 أصلاً؛ تُسمّى هنا صراحةً توثيقاً.
-keep class com.zyiarah.zyiarah.MainActivity { *; }

# ─── سمات مطلوبة للانعكاس والتسلسل (Firestore/Gson) ───────────────────────────
-keepattributes Signature
-keepattributes *Annotation*
-keepattributes EnclosingMethod
-keepattributes InnerClasses

# ─── flutter_local_notifications ──────────────────────────────────────────────
# الإضافة تُسلسل الإشعارات المجدولة بـGson وتطلب في README إبقاء نماذجها وقواعد
# Gson (TypeToken) — وهي الوحيدة في التطبيق بلا قواعد استهلاكية مرفقة.
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep public class * implements java.lang.reflect.Type
-keepclassmembers,allowobfuscation class * {
    @com.google.gson.annotations.SerializedName <fields>;
}
-dontwarn sun.misc.**

# ─── WebView (webview_flutter + صفحات الدفع) ─────────────────────────────────
-keepattributes JavascriptInterface
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keepclassmembers class * extends android.webkit.WebViewClient {
    public void *(android.webkit.WebView, java.lang.String, android.graphics.Bitmap);
    public boolean *(android.webkit.WebView, java.lang.String);
}

# ─── عامّ: enum وParcelable وSerializable ─────────────────────────────────────
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
-keep class * implements android.os.Parcelable {
    public static final android.os.Parcelable$Creator *;
}
-keepclassmembers class * implements java.io.Serializable {
    static final long serialVersionUID;
    private static final java.io.ObjectStreamField[] serialPersistentFields;
    private void writeObject(java.io.ObjectOutputStream);
    private void readObject(java.io.ObjectInputStream);
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}

# ─── تحذيرات مكتبات اختيارية غير مشحونة ──────────────────────────────────────
-dontwarn javax.annotation.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**

# المكوّنات المؤجّلة في Flutter تشير إلى Play Core — غير مستخدمة هنا
-dontwarn com.google.android.play.core.tasks.**
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**

# Samsung Pay SDK (samsungpay_2.22.00.jar داخل moyasar 3.0.5): ملفُّ jar خامٌ بلا
# قواعدِ مستهلكٍ مرفقة، ويَستخدمُ الانعكاسَ (Class.forName وgetDeclaredField على
# BuildConfig الخاصّ به)، فتقليصُ R8 الحقيقيُّ (2027-01-02) يُفشلُ تهيئتَه على
# أجهزةِ جالاكسي. هذه هي الحزمةُ الوحيدةُ المحفوظةُ بكاملها عمداً.
-keep class com.samsung.android.sdk.samsungpay.** { *; }
-dontwarn com.samsung.android.sdk.samsungpay.**
