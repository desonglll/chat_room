-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.AnnotationsKt

# kotlinx.serialization
-keep,includedescriptorclasses class com.shinoda.chat.core.models.**$$serializer { *; }
-keepclassmembers class com.shinoda.chat.core.models.** {
    *** Companion;
}
-keepclasseswithmembers class com.shinoda.chat.core.models.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keepclassmembers class com.shinoda.chat.core.network.** {
    *** Companion;
}
-keepclasseswithmembers class com.shinoda.chat.core.network.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# OkHttp / Okio
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn javax.annotation.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
-dontwarn org.bouncycastle.**
