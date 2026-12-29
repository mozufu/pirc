plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeystore = System.getenv("PIRC_ANDROID_KEYSTORE")
val requireReleaseSigning = System.getenv("PIRC_ANDROID_REQUIRE_SIGNING") == "1"
val unsignedCheck = System.getenv("PIRC_ANDROID_UNSIGNED_CHECK") == "1"
if (unsignedCheck && (requireReleaseSigning || !releaseKeystore.isNullOrBlank())) {
    error("Unsigned checks cannot use release signing")
}
if (requireReleaseSigning && releaseKeystore.isNullOrBlank()) {
    error("CI release builds require PIRC_ANDROID_KEYSTORE; run Release setup first")
}
fun signingEnvironment(name: String): String = System.getenv(name)
    ?.takeIf { it.isNotBlank() } ?: error("Missing release signing setting: $name")

android {
    namespace = "org.mozufu.pirc"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // The old app used dev.pirc.mobile.preview and can remain installed beside
        // this one until removed (plans/client.md).
        applicationId = "org.mozufu.pirc"
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Two builds ship for every release (plans/client.md, Embedded Tailscale).
    // Pick one with `--flavor standard|tailscale` together with
    // `--dart-define=PIRC_TAILSCALE=false|true`; the Dart side refuses a mismatch.
    // Until M12 the flavors differ only in application ID.
    flavorDimensions += "network"
    productFlavors {
        create("standard") {
            dimension = "network"
        }
        create("tailscale") {
            dimension = "network"
            applicationIdSuffix = ".tailscale"
            // M12: the embedded node's loopback proxy is plain HTTP; give this
            // flavor its own network_security_config then, not before.
        }
    }

    // Robolectric tests read the app's strings and layouts (notifications, M8 step 3).
    testOptions {
        unitTests {
            isIncludeAndroidResources = true
        }
    }

    signingConfigs {
        if (!releaseKeystore.isNullOrBlank()) {
            create("ciRelease") {
                storeFile = file(releaseKeystore)
                storePassword = signingEnvironment("PIRC_ANDROID_STORE_PASSWORD")
                keyAlias = signingEnvironment("PIRC_ANDROID_KEY_ALIAS")
                keyPassword = signingEnvironment("PIRC_ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Local installs keep the debug identity. CI requires the explicitly
            // configured persistent key instead of generating one (plans/roadmap.md M8).
            signingConfig = when {
                unsignedCheck -> null
                !releaseKeystore.isNullOrBlank() -> signingConfigs.getByName("ciRelease")
                else -> signingConfigs.getByName("debug")
            }
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

// Releases ship arm64-v8a only (P70). `flutter build apk --target-platform android-arm64`
// drops the engine and app code for other ABIs, but plugins still carry small native
// libraries for them, and those would make a 32-bit phone install an app that cannot start.
// Debug builds keep x86_64 for emulators.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(
            "lib/armeabi-v7a/**", "lib/armeabi/**", "lib/x86/**", "lib/x86_64/**", "lib/mips/**", "lib/mips64/**"
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// The Kotlin side of M8, added once (the versions of the old app).
dependencies {
    // OkHttp 5.5 needs compileSdk 37, which AGP 9.0.1 (Flutter 3.44) does not offer.
    implementation("com.squareup.okhttp3:okhttp:5.4.0")
    implementation("org.unifiedpush.android:connector:3.3.6") {
        // flutter_secure_storage (macOS keeps it) brings tink-android; the connector's
        // plain tink would duplicate its classes.
        exclude(group = "com.google.crypto.tink", module = "tink")
    }
    // The connector needs Tink; take the Android build directly, at the version
    // flutter_secure_storage brings, instead of through that plugin.
    implementation("com.google.crypto.tink:tink-android:1.23.0")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    implementation("androidx.javascriptengine:javascriptengine:1.1.1")
    // javascriptengine 1.1.1 asks for guava 32.0.1-android, which GHSA-xxph-c9ww-hj94
    // covers (fixed from 33.7.2-android). Drop this once the library asks for a fixed one.
    constraints {
        implementation("com.google.guava:guava:33.8.0-android") {
            because("GHSA-xxph-c9ww-hj94")
        }
    }
    // FileProvider for the files channel's share cache (the version share_plus brings).
    implementation("androidx.core:core:1.16.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation("com.squareup.okhttp3:mockwebserver3:5.4.0")
}

// Android assets are unavailable in local JVM tests. Use OkHttp's published JVM
// runtime (including its public suffix list); the app keeps okhttp-android.
configurations.matching { it.name.endsWith("UnitTestCompileClasspath") || it.name.endsWith("UnitTestRuntimeClasspath") }.configureEach {
    resolutionStrategy.dependencySubstitution {
        substitute(module("com.squareup.okhttp3:okhttp")).using(module("com.squareup.okhttp3:okhttp-jvm:5.4.0"))
    }
}

// With Android resources in unit tests, packaging them reads the merged assets that the
// Flutter plugin's copyFlutterAssets* tasks also write. Order the two without making the
// Kotlin tests build the Dart side.
tasks.configureEach {
    val variant = Regex("package(\\w+)UnitTestForUnitTest").matchEntire(name)?.groupValues?.get(1) ?: return@configureEach
    mustRunAfter("copyFlutterAssets$variant")
}
