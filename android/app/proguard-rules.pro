# The DTLS adapter resolves the signing callback by name through JNI.
-keep class io.fortisnet.vpn.SigningMaterial { public byte[] sign(byte[]); public java.lang.String getAdmission(); }
-keepclasseswithmembernames,includedescriptorclasses class * { native <methods>; }
