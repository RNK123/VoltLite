# Keep Desktop entry point & Compose/Skiko runtime hooks
-keep class com.voltlite.desktop.MainKt { public static void main(java.lang.String[]); }
-keep class com.voltlite.app.platform.DesktopVoltPlatform { *; }

# Keep kotlinx.serialization serializers & models
-keepattributes *Annotation*, InnerClasses, Signature, EnclosingMethod
-dontnote kotlinx.serialization.**
-dontwarn kotlinx.serialization.**
-keep,includedescriptorclasses class com.voltlite.app.model.**$$serializer { *; }
-keepclassmembers class com.voltlite.app.model.** {
    *** Companion;
}
-keepclasseswithmembers class com.voltlite.app.model.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keepclassmembers enum com.voltlite.app.model.** {
    public static **[] values();
    public static ** valueOf(java.lang.String);
    <fields>;
}
-keep,includedescriptorclasses class com.voltlite.app.protocol.SmartLifeTokenInfo** { *; }
-keep,includedescriptorclasses class com.voltlite.app.update.AppReleaseInfo** { *; }
-keep,includedescriptorclasses class com.voltlite.app.update.ReleaseAsset** { *; }

# Keep Skiko native JNI callbacks & Compose Desktop internals
-dontwarn org.jetbrains.skiko.**
-dontwarn org.jetbrains.skia.**
-dontwarn androidx.compose.**
-dontwarn kotlinx.coroutines.**
-dontwarn java.awt.**
-dontwarn javax.swing.**
-dontwarn sun.**
-keep class org.jetbrains.skiko.** { *; }
-keep class org.jetbrains.skia.** { *; }
-keep class androidx.compose.ui.platform.** { *; }
-keepclassmembers class * {
    @androidx.compose.runtime.Composable *;
}
