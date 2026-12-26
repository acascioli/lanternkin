plugins {
    id("com.android.application")
    kotlin("plugin.compose")
}

android {
    namespace = "app.porchlightmap.mobile"
    compileSdk = 37
    buildToolsVersion = "36.0.0"

    defaultConfig {
        applicationId = "app.porchlightmap.mobile"
        minSdk = 34
        // From 37 a server on the home network needs one more permission, and the app is tested on 36.
        targetSdk = 36
        versionCode = 3
        versionName = "0.10"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }
    // The map styles are the ones of the iPhone app, and so is the map to try the app with.
    sourceSets["main"].assets.directories += listOf("../../ios/App/Resources/Styles", "../../ios/App/Resources/Demo")
    buildFeatures {
        buildConfig = true
        compose = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }
    lint {
        abortOnError = true
        // The versions are chosen by hand, and the app is not on the Play Store.
        disable += listOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "BatteryLife", "OldTargetApi")
    }
}

kotlin {
    compilerOptions { allWarningsAsErrors = true }
}

dependencies {
    implementation(project(":kit"))
    implementation(platform("androidx.compose:compose-bom:2026.09.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.camera:camera-camera2:1.6.2")
    implementation("androidx.camera:camera-lifecycle:1.6.2")
    implementation("androidx.camera:camera-view:1.6.2")
    implementation("com.google.zxing:core:3.6.0")
    implementation("org.maplibre.gl:android-sdk:13.8.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    constraints {
        implementation("com.google.guava:guava:33.7.2-android") { because("the one that CameraX asks for has CVE-2026-102554") }
    }
}
