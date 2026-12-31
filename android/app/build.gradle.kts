import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }
    namespace = "com.zyiarah.zyiarah"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // اسمُ الحزمةِ على Google Play صارَ com.zyiarah.app (2026-12-31): سجلٌّ
        // جديدٌ في حسابِ المؤسّسةِ مسارُ إنتاجِه مفتوحٌ من أوّلِ يوم، بينما
        // com.zyiarah.zyiarah المنقولُ يَحملُ معه قيدَ «إذن الإصدار العلني»
        // (١٢ مختبِراً/١٤ يوماً) الموروثَ من الحسابِ الشخصيّ. `namespace`
        // أعلاه باقٍ كما هو: هو حزمةُ شفرةِ Kotlin وR، لا هويّةَ المتجر.
        // عميلُ Firebase لهذه الحزمةِ موجودٌ أصلاً في google-services.json.
        applicationId = "com.zyiarah.app"
        minSdk = flutter.minSdkVersion // يُحَلُّ من Flutter (24 في 3.47.x)؛ لا يُكتَبُ رقمٌ هنا
        // Android 16 (API 36) — إلزامي في Google Play اعتباراً من 31 أغسطس 2026،
        // وإلا امتنع نشر أي تحديث. نأخذه من Flutter بدل رقمٍ ثابت (3.41.2 = 36)
        // كي لا يتخلّف عند الترقية القادمة ويُفاجئنا بالمهلة مرة أخرى.
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

// `kotlinOptions { jvmTarget = "…" }` صارَ خطأً في Kotlin 2.3؛ البديلُ compilerOptions.
kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
