# NewPipeExtractor runs YouTube's player JavaScript through Rhino, which loads
# classes by reflection. Rules follow NewPipe's own app/proguard-rules.pro.
-keep class org.schabi.newpipe.extractor.timeago.patterns.** { *; }
-keep class org.mozilla.javascript.** { *; }
-keep class org.mozilla.classfile.ClassFileWriter
-dontwarn org.mozilla.javascript.JavaToJSONConverters
-dontwarn org.mozilla.javascript.tools.**
-keep class javax.script.** { *; }
-dontwarn javax.script.**
-keep class jdk.dynalink.** { *; }
-dontwarn jdk.dynalink.**
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageLite {
    <fields>;
}

# MainActivity removes the media notification through audio_service's
# service object, found by name.
-keepclassmembers class com.ryanheise.audioservice.AudioService {
    static ** instance;
}
