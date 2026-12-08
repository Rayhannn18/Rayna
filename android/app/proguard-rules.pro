# Keep Flutter wrapper & generated classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep Rayna native Android components & widgets
-keep class com.rayhan.rayna.** { *; }

# Keep flutter_local_notifications & Gson serialization
-keep class com.dexterous.** { *; }
-keep class com.google.gson.** { *; }
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod

# Keep Firebase & Google Play Services reflection targets
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
# Ignore optional Play Store deferred-components references from Flutter engine
-dontwarn com.google.android.play.core.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn org.joda.time.**
