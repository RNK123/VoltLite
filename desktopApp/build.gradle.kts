import org.jetbrains.compose.desktop.application.dsl.TargetFormat
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("org.jetbrains.kotlin.jvm")
    id("org.jetbrains.compose")
    id("org.jetbrains.kotlin.plugin.compose")
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_21)
    }
}

dependencies {
    implementation(project(":shared"))
    implementation(compose.desktop.currentOs)
}

val appVersion = (project.findProperty("appVersionName") ?: "1.0.0").toString()
    .substringBefore('-')
    .ifBlank { "1.0.0" }

compose.desktop {
    application {
        mainClass = "com.voltlite.desktop.MainKt"

        nativeDistributions {
            targetFormats(TargetFormat.Deb, TargetFormat.AppImage)
            packageName = "VoltLite"
            packageVersion = appVersion
            description = "Contrôle domotique Tuya / Smart Life ultra-rapide en Wi-Fi local"
            modules("java.desktop", "java.logging", "java.naming", "jdk.crypto.ec")

            linux {
                iconFile.set(project.file("assets/voltlite.png"))
                menuGroup = "Utility"
            }
        }
    }
}
