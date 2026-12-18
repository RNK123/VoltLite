# Keep kotlinx.serialization runtime descriptors & generated serializers
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.SerializationKt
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

# Compact DEX string table & allow tighter R8 inlining
-repackageclasses 'o'
-allowaccessmodification

# Strip verbose/debug/info log calls in release builds
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
