plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.voltlite.app"
    compileSdk = 36

    buildFeatures {
        compose = true
        buildConfig = false
    }

    val appVersionName = (project.findProperty("appVersionName") ?: "1.0.0").toString()
    val appVersionCode = (project.findProperty("appVersionCode") ?: "1").toString().toInt()

    defaultConfig {
        applicationId = "com.voltlite.app"
        minSdk = 28
        targetSdk = 36
        versionCode = appVersionCode
        versionName = appVersionName
    }

    androidResources {
        localeFilters.add("fr")
    }

    val releaseStorePath = System.getenv("ANDROID_KEYSTORE_PATH")
    val releaseStorePass = System.getenv("ANDROID_KEYSTORE_PASSWORD")
    val releaseKeyAlias = System.getenv("ANDROID_KEY_ALIAS")
    val releaseKeyPass = System.getenv("ANDROID_KEY_PASSWORD")
    val hasReleaseSigning = !releaseStorePath.isNullOrEmpty() && file(releaseStorePath).exists() &&
        !releaseStorePass.isNullOrEmpty() && !releaseKeyAlias.isNullOrEmpty() && !releaseKeyPass.isNullOrEmpty()

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStorePath!!)
                storePassword = releaseStorePass
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPass
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            isCrunchPngs = true
            vcsInfo.include = false
            signingConfig = if (hasReleaseSigning) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    packaging {
        resources {
            excludes.addAll(
                listOf(
                    "/META-INF/{AL2.0,LGPL2.1}",
                    "/META-INF/LICENSE*",
                    "/META-INF/NOTICE*",
                    "/META-INF/androidx/**",
                    "/META-INF/*.version",
                    "/META-INF/*.kotlin_module",
                    "/kotlin/**/*.kotlin_builtins",
                    "/DebugProbesKt.bin",
                )
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    lint {
        abortOnError = false
        checkReleaseBuilds = false
    }
}

androidComponents {
    onVariants(selector().all()) { variant ->
        variant.outputs.forEach { output ->
            (output as? com.android.build.api.variant.impl.VariantOutputImpl)
                ?.outputFileName
                ?.set("VoltLite-${variant.name}.apk")
        }
    }
}

dependencies {
    implementation(project(":shared"))
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.10.0")
}
