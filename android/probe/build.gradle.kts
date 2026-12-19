plugins { id("com.android.application") }

android {
    namespace = "io.fortisnet.probe"
    compileSdk = 36
    defaultConfig {
        applicationId = "io.fortisnet.probe"
        minSdk = 28
        targetSdk = 36
    }
}

androidComponents {
    beforeVariants { variant -> if (variant.buildType != "debug") variant.enable = false }
}

dependencies { testImplementation("junit:junit:4.13.2") }
