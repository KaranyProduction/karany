import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.karaoke_anything"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // NewPipeExtractor uses java.time and java.nio APIs missing on older Android.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Under the GitHub organisation that publishes the app. Never change it
        // after a release: Android would treat the app as a different one.
        // (The Kotlin package and namespace keep their old name.)
        applicationId = "io.github.karanyproduction.karany"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // The app targets ARM64 phones only. Flutter's Gradle plugin adds
        // armeabi-v7a and x86_64 by default, so replace its list.
        ndk {
            abiFilters.clear()
            abiFilters.add("arm64-v8a")
        }
    }

    // The release key comes from CI secrets (KARANY_KEYSTORE etc.) or, on a
    // developer machine, android/key.properties (not in git). Without one,
    // release builds fall back to the debug key and cannot update a
    // published install.
    val keys = Properties().apply {
        val file = rootProject.file("key.properties")
        if (file.exists()) file.inputStream().use { load(it) }
    }
    fun key(name: String, env: String): String? = System.getenv(env) ?: keys.getProperty(name)
    val storePath = key("storeFile", "KARANY_KEYSTORE")

    signingConfigs {
        if (storePath != null) {
            create("release") {
                storeFile = file(storePath)
                storePassword = key("storePassword", "KARANY_KEYSTORE_PASSWORD")
                keyAlias = key("keyAlias", "KARANY_KEY_ALIAS")
                keyPassword = key("keyPassword", "KARANY_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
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

dependencies {
    // YouTube extraction. GPLv3, which is why Karany is GPLv3. Update when
    // YouTube changes break it.
    implementation("com.github.TeamNewPipe:NewPipeExtractor:v0.27.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
    // FileProvider, to hand a downloaded update to the installer.
    implementation("androidx.core:core:1.9.0")
}
