plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

val isWithoutTouch = providers.gradleProperty("withoutTouch").isPresent

android {
    namespace = "bringback.app"
    compileSdk = 37

    defaultConfig {
        applicationId = "io.github.darkangel007_design.bringback"
        minSdk = 31
        targetSdk = 37
        // Every phone with Android 12 has one of these two. The virtual phone on a Mac uses the first.
        // The virtual phone has no finger. With -PforVirtualPhone, its PIN opens the control of the Mac, and
        // tests can take pictures of it. Never install such a build on a real phone.
        val isForVirtualPhone = providers.gradleProperty("forVirtualPhone").isPresent
        buildConfigField("boolean", "IS_FOR_VIRTUAL_PHONE", isForVirtualPhone.toString())
        // With -PwithoutTouch, the app has no accessibility service, or Google would block the download in some
        // countries. See decision 081.
        buildConfigField("boolean", "HAS_TOUCH", (!isWithoutTouch).toString())
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }
        // The Mac app and the changelog name the same version. scripts/tests/test_versions.py says how the
        // number is counted.
        versionCode = 10005
        versionName = "0.1.0-beta.5"
    }

    if (!isWithoutTouch) {
        for (type in listOf("debug", "release")) {
            sourceSets[type].manifest.srcFile("src/touch/AndroidManifest.xml")
            sourceSets[type].res.srcDir("src/touch/res")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        // Made for phones. A Chromebook would need code for one more kind of processor.
        disable += "ChromeOsAbiSupport"
        warningsAsErrors = true
        abortOnError = true
        // New versions come out every week. Updating is a change of its own, not a reason to fail.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion")
    }
}

kotlin {
    compilerOptions {
        allWarningsAsErrors = true
    }
}

dependencies {
    implementation(project(":link"))
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.compose.tooling.preview)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.viewmodel)
    implementation(libs.lifecycle.runtime)
    implementation(libs.coroutines.android)
    implementation(libs.camera.camera2)
    implementation(libs.camera.lifecycle)
    implementation(libs.camera.view)
    implementation(libs.zxing)
    // Pinned, because the Mac has to speak the same version. See decision 053.
    implementation(libs.iroh)
    constraints {
        implementation(libs.guava) {
            because("the camera library brings an older one, with a known hole (GHSA-xxph-c9ww-hj94)")
        }
    }
    debugImplementation(libs.compose.tooling)
    testImplementation(kotlin("test-junit"))
    testImplementation(libs.coroutines.test)
}
