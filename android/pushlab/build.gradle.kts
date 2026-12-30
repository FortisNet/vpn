plugins { id("com.android.application") }

// Keep the dedicated lab's Google configuration outside the checkout.
// Only public client values enter the disposable APK. The sender uses ADC.
val config = providers.gradleProperty("fortisPushConfig").orNull?.let { path ->
    val file = file(path)
    require(!file.canonicalFile.toPath().startsWith(rootDir.parentFile.canonicalFile.toPath()))
    val raw = groovy.json.JsonSlurper().parse(file) as Map<*, *>
    val project = raw["project_info"] as Map<*, *>
    val client = (raw["client"] as List<*>).map { it as Map<*, *> }.single {
        val info = it["client_info"] as Map<*, *>
        (info["android_client_info"] as Map<*, *>)["package_name"] == "io.fortisnet.pushlab"
    }
    val key = (client["api_key"] as List<*>).first() as Map<*, *>
    mapOf(
        "google_app_id" to (client["client_info"] as Map<*, *>)["mobilesdk_app_id"],
        "google_api_key" to key["current_key"],
        "gcm_defaultSenderId" to project["project_number"],
        "project_id" to project["project_id"]
    ).mapValues { (_, v) -> (v as String).also { require(it.matches(Regex("[A-Za-z0-9_:-]+"))) } }
}

android {
    namespace = "io.fortisnet.pushlab"
    compileSdk = 36
    buildFeatures { resValues = true }
    defaultConfig {
        applicationId = "io.fortisnet.pushlab"
        minSdk = 28
        targetSdk = 36
        config?.forEach { (k, v) -> resValue("string", k, v) }
    }
}
androidComponents {
    beforeVariants { if (it.buildType != "debug") it.enable = false }
}
dependencies { implementation("com.google.firebase:firebase-messaging:25.1.3") }
