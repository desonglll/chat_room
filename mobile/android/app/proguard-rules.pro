# Keep Capacitor bridge & EchoNative plugin methods intact under R8 minification.
-keep @com.getcapacitor.annotation.CapacitorPlugin class * { *; }
-keepclassmembers class * {
    @com.getcapacitor.PluginMethod <methods>;
}
-keep class online.sdmachine.chat.plugins.** { *; }
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
