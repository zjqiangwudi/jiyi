# The map engine uses JNI and reflection into vendor classes.
-keep class com.amap.api.** { *; }
-keep class com.autonavi.** { *; }
-keep class com.loc.** { *; }
-dontwarn com.amap.api.**
-dontwarn com.autonavi.**
-dontwarn com.loc.**
# Optional soft-GNSS component of the bundled location SDK; this app never starts that SDK.
-dontwarn com.amap.ams.gnss.GnssSoftLocator
