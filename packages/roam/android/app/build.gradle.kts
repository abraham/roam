plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.abraham.roam"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.abraham.roam"
        // Its made-up library must not get into the data of the real app.
        val target = project.findProperty("target")?.toString().orEmpty()
        if (target.endsWith("fake_main.dart")) {
            applicationIdSuffix = ".fake"
            manifestPlaceholders["label"] = "Roam fake"
        } else {
            manifestPlaceholders["label"] = "Roam"
        }
        // Android 14, the oldest version that still receives security patches. Check
        // https://source.android.com/docs/security/bulletin before each release.
        minSdk = 34
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // Set by .github/workflows/release.yml.
        System.getenv("ANDROID_KEYSTORE")?.let { keystore ->
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                // The key is from before the app was renamed.
                keyAlias = "libroam"
                keyPassword = storePassword
            }
        }
    }

    buildTypes {
        release {
            // The debug key is for `flutter run --release`, without the real one.
            signingConfig =
                signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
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
    val media3 = "1.11.2"
    implementation("androidx.browser:browser:1.10.0")
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-session:$media3")
    implementation("androidx.work:work-runtime:2.12.0")
}
