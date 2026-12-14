package io.fortisnet.vpn

import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var waiting = false
    private companion object { val updating = java.util.concurrent.atomic.AtomicBoolean() }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val dir = java.io.File(noBackupFilesDir, "wire")
        if (android.os.Build.HARDWARE == "ranchu" &&
            (java.io.File(dir, "challenge").isFile || java.io.File(dir, "activate").isFile)) {
            kotlin.concurrent.thread {
                try {
                    if (java.io.File(dir, "activate").isFile) DeviceIdentity.activate(dir)
                    else DeviceIdentity.enroll(dir)
                } catch (_: Exception) {
                    android.util.Log.e("FortisWire", "Device enrollment failed")
                }
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "fortiswire/android")
            .setMethodCallHandler { call, result ->
                val managed = ManagedDevice(applicationContext)
                when (call.method) {
                    "enroll", "forget", "revocationID" -> {
                        if (waiting || FortisService.state !in listOf("down", "denied", "failed") ||
                            !updating.compareAndSet(false, true)) {
                            result.error("busy", "Disconnect first", null)
                            return@setMethodCallHandler
                        }
                        kotlin.concurrent.thread {
                            val response = try {
                                when (call.method) {
                                    "enroll" -> { managed.enroll(call.arguments as String); "ok" }
                                    "forget" -> { managed.forget(); "ok" }
                                    else -> managed.read().revocationID
                                }
                            } catch (_: Exception) { "failed" }
                            runOnUiThread {
                                updating.set(false)
                                result.success(response)
                            }
                        }
                        return@setMethodCallHandler
                    }
                    "scope" -> {
                        result.success(when {
                            managed.present() -> "managed"
                            !FortisService.deviceScope(this) -> "app"
                            java.io.File(dir, "dual").isFile -> "dual"
                            java.io.File(dir, "public").isFile -> "public"
                            else -> "device"
                        })
                        return@setMethodCallHandler
                    }
                    "status" -> Unit
                    "connect" -> if (!updating.get() && !waiting && FortisService.state in listOf("down", "denied", "failed")) {
                        if (!FortisService.provisioned(this)) {
                            result.error("missing_profile", "Start the staging launcher first", null)
                            return@setMethodCallHandler
                        }
                        val prompt = VpnService.prepare(this)
                        if (prompt == null) launch() else {
                            waiting = true
                            startActivityForResult(prompt, 718)
                        }
                    }
                    "disconnect" -> {
                        waiting = false
                        if (FortisService.state in listOf("opening", "active", "blocked", "reconnecting")) {
                            startService(Intent(this, FortisService::class.java).setAction("disconnect"))
                        } else FortisService.state = "down"
                    }
                    else -> { result.notImplemented(); return@setMethodCallHandler }
                }
                result.success(if (waiting) "permission" else FortisService.snapshot())
            }
    }

    private fun launch() {
        FortisService.state = "opening"
        try {
            startForegroundService(Intent(this, FortisService::class.java))
        } catch (_: Exception) {
            FortisService.state = "failed"
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 718 || !waiting) return
        waiting = false
        if (resultCode == RESULT_OK) launch() else FortisService.state = "denied"
    }
}
