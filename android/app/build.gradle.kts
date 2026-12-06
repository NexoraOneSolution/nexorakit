plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

// Release version comes from the tag (v1.2.3 or android-v1.2.3 -> -PappVersion=1.2.3) in android-release.yml.
val appVersion = (findProperty("appVersion") as String?) ?: "0.1.0"
val appVersionCode = appVersion.split(".").map { it.toInt() }.let { (major, minor, patch) ->
    major * 10_000 + minor * 100 + patch
}

// The official release certificate (SHA-256). Compiled in so the app can tell whether it is the
// official build and only accept updates signed with this key.
val officialCertSha256: String = rootProject.file("signing-cert.sha256").readLines()
    .map { it.trim() }
    .first { it.isNotEmpty() && !it.startsWith("#") }
    .replace(":", "").lowercase()
    .also { require(Regex("^[0-9a-f]{64}$").matches(it)) { "signing-cert.sha256 has no valid SHA-256 pin" } }

// Release signing: only from environment variables set by CI (never committed).
val keystorePath: String? = System.getenv("ANDROID_KEYSTORE_PATH")

android {
    namespace = "com.nexoraonesolution.nexorakit"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.nexoraonesolution.nexorakit"
        minSdk = 26
        targetSdk = 35
        versionCode = appVersionCode
        versionName = appVersion
        buildConfigField("String", "OFFICIAL_CERT_SHA256", "\"$officialCertSha256\"")
    }

    signingConfigs {
        if (keystorePath != null) {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Unsigned when no key is configured (local builds); CI refuses to publish unsigned files.
            signingConfig = signingConfigs.findByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    dependenciesInfo {
        // F-Droid cannot verify the encrypted dependency block Google adds; it is not needed outside Play.
        includeInApk = false
        includeInBundle = true
    }
    lint {
        abortOnError = true
        checkReleaseBuilds = true
        // Dependency versions are kept current by Dependabot, not by failing the build.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "OldTargetApi")
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.ui)
    implementation(libs.androidx.ui.graphics)
    implementation(libs.androidx.ui.tooling.preview)
    implementation(libs.androidx.material3)
    implementation(libs.zxing.core)
    implementation(libs.androidx.camera.core)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.camera.view)
    implementation(libs.androidx.biometric)
    debugImplementation(libs.androidx.ui.tooling)
    testImplementation(libs.junit)
}
