# R8 rules for 180 Social Studio (keeps Flutter, Media3, ML Kit & LiteRT-LM reflection hooks intact)
-dontwarn com.google.android.play.core.**

-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

-keep class com.workspace180.socialmanager.** { *; }

# Media3 / ExoPlayer Transformer
-keepclassmembers class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# Google ML Kit / LiteRT / JNA / JNI native bridges
-dontwarn kotlinx.coroutines.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-keepclassmembers class * {
    @androidx.annotation.Keep *;
}

# Google Sign-In & Android Credential Manager (keep Play Services Auth / GoogleId reflection intact)
-keep class io.flutter.plugins.googlesignin.** { *; }
-keep class androidx.credentials.** { *; }
-keep class com.google.android.libraries.identity.googleid.** { *; }
-dontwarn androidx.credentials.**
