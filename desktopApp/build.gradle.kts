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

val fullAppVersion = (project.findProperty("appVersionName") ?: "1.0.0").toString().ifBlank { "1.0.0" }
val appVersion = fullAppVersion
    .substringBefore('-')
    .ifBlank { "1.0.0" }

val generateVersionResource by tasks.registering {
    val outputDir = layout.buildDirectory.dir("generated/resources/voltliteVersion")
    val versionText = fullAppVersion
    inputs.property("appVersion", versionText)
    outputs.dir(outputDir)
    doLast {
        val outFile = outputDir.get().file("voltlite-version.txt").asFile
        outFile.parentFile.mkdirs()
        outFile.writeText(versionText)
    }
}

sourceSets {
    main {
        resources.srcDir(generateVersionResource.map { it.outputs.files.singleFile })
    }
}

tasks.withType<Jar>().configureEach {
    manifest {
        attributes(
            "Implementation-Title" to "VoltLite",
            "Implementation-Version" to fullAppVersion
        )
    }
}

compose.desktop {
    application {
        mainClass = "com.voltlite.desktop.MainKt"
        jvmArgs(
            "-Dvoltlite.version=$fullAppVersion",
            "-Xms16m",
            "-Xmx192m",
            "-XX:MinHeapFreeRatio=10",
            "-XX:MaxHeapFreeRatio=30",
            "-XX:TieredStopAtLevel=1",
            "-XX:+UseSerialGC"
        )

        buildTypes.release.proguard {
            version.set("7.6.1")
            obfuscate.set(false)
            optimize.set(true)
            joinOutputJars.set(true)
            configurationFiles.from(project.file("proguard-rules.pro"))
        }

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
