# flutter_local_notifications lit des types génériques par réflexion (Gson,
# TypeToken). Le réducteur R8 d'une version release en retirait les
# signatures : `cancel()` échouait avec « TypeToken must be created with a type
# argument » (40 erreurs sur 6 comptes Android depuis le 30/11/2026), et les
# rappels programmés pouvaient ne jamais se retrouver au redémarrage.
# Règles recommandées par le plugin.
-keepattributes Signature
-keepattributes *Annotation*
-keep class com.dexterous.** { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken
