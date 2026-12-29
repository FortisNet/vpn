plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.fortisnet.vpn"
    buildFeatures { buildConfig = true }
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Ignore stale output from the former debug-only transport build.
    sourceSets.getByName("debug").jniLibs.setSrcDirs(emptyList<String>())

    // path_provider and Firebase's AndroidX DataStore ship extra ABIs.
    for (abi in listOf("armeabi-v7a", "x86", "x86_64")) {
        packaging.jniLibs.excludes += setOf("**/$abi/libdartjni.so", "**/$abi/libdatastore_shared_counter.so")
    }

    buildTypes {
        // Lab switch for the lifecycle harness only. `-Pfortis-always-on=true`
        // lets a disposable emulator select the debug build as the always-on
        // VPN. Without the property both variants keep their defaults.
        if (providers.gradleProperty("fortis-always-on").orNull == "true") {
            getByName("debug") { manifestPlaceholders["supportsAlwaysOn"] = "true" }
        }
        getByName("release") {
            manifestPlaceholders["supportsAlwaysOn"] = "true"
            signingConfig = null
            proguardFiles("proguard-rules.pro")
        }
    }

    defaultConfig {
        manifestPlaceholders["supportsAlwaysOn"] = "false"
        applicationId = "io.fortisnet.vpn"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 28
        ndk { abiFilters += "arm64-v8a" }
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

}

// Release artifacts are unsigned. Never fall back to debug signing.
androidComponents {
    beforeVariants { variant -> if (variant.buildType == "profile") variant.enable = false }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
dependencies {
    implementation("com.google.android.play:integrity:1.6.0")
    implementation("com.google.firebase:firebase-messaging:25.1.3")
    implementation("com.google.code.gson:gson:2.11.0")
    testImplementation("junit:junit:4.13.2")
}

// Rebuild from the matching sibling Node headers before packaging either variant.
val buildFortisWireNative by tasks.registering(Exec::class) {
    workingDir(project.file("../.."))
    commandLine("sh", "tool/build-android-wire.sh")
}
tasks.matching { it.name == "preReleaseBuild" || it.name == "mergeDebugJniLibFolders" }.configureEach {
    dependsOn(buildFortisWireNative)
}
