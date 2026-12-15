# The DTLS adapter resolves the signing callback by name through JNI.
-keep class io.fortisnet.vpn.SigningMaterial { public byte[] sign(byte[]); }
-keepclasseswithmembernames,includedescriptorclasses class * { native <methods>; }
