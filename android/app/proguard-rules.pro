# Flutter wrapper & native audio bridge
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn com.google.android.play.core.**
-keep class com.rivibe.app.** { *; }

# Media3 ExoPlayer & MediaSession reflection/service lookups
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# TeamNewPipe NewPipeExtractor + Rhino JS deobfuscation
-keep class org.schabi.newpipe.** { *; }
-keepclassmembers class org.schabi.newpipe.** { *; }
-keep class org.mozilla.javascript.** { *; }
-keep class org.mozilla.classfile.** { *; }
-keep class org.jsoup.** { *; }
-keep class com.grack.nanojson.** { *; }

-dontwarn org.schabi.newpipe.**
-dontwarn org.mozilla.**
-dontwarn org.jsoup.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
-dontwarn org.slf4j.**
-dontwarn sun.misc.Unsafe
-dontwarn java.awt.**
-dontwarn javax.swing.**
-dontwarn javax.script.**
-dontwarn javax.naming.**
-dontwarn javax.annotation.**
-dontwarn org.codehaus.mojo.animal_sniffer.IgnoreJRERequirement
