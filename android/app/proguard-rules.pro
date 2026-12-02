# PDFBox references optional JPEG2000 codecs that are not bundled.
-dontwarn com.gemalto.jp2.JP2Decoder
-dontwarn com.gemalto.jp2.JP2Encoder

# ML Kit instantiates the ComponentRegistrars declared in its manifest via reflection.
-keep,allowoptimization class com.google.mlkit.** implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
