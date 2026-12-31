# Play Core stubs referenced by Flutter's deferred-components code.
-dontwarn com.google.android.play.core.**

# ONNX Runtime JNI classes used by flutter_onnxruntime.
-keep class ai.onnxruntime.** { *; }

# Keep JNI/FFI classes referenced by llamadart, pdfium_dart, sqlite3, and native bridges.
-keep class com.github.dart_lang.jni.** { *; }
-keepclassmembers class * {
    native <methods>;
}

# FolioAgent Android MethodChannel handlers, SAF bridge, WorkManager workers, and foreground service.
-keep class dev.agapa.folioagent.** { *; }
-keep class dev.agapa.folioagent.FolioForegroundSyncService { *; }
-keep class dev.agapa.folioagent.BackgroundSyncHandler$* { *; }

# Optional reflection-based Tesseract OCR & ML Kit classes referenced by OcrHandler.kt.
-dontwarn com.googlecode.tesseract.android.**
-keep class com.googlecode.tesseract.android.** { *; }
-dontwarn com.google.mlkit.**
-keep class com.google.mlkit.** { *; }

# AndroidX WorkManager worker/initializer & Room (WorkDatabase_Impl) reflection guarantees.
# AGP 9 / R8 full mode strips no-arg constructors on bare `-keep class` rules (room-runtime 2.6.x).
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
-keep class * extends androidx.work.Worker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class * extends androidx.work.CoroutineWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

# Preserve attributes needed for reflection, JNI signatures, and stack traces.
-keepattributes Signature, InnerClasses, EnclosingMethod, *Annotation*, SourceFile, LineNumberTable
