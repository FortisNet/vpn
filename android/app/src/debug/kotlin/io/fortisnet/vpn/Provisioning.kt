package io.fortisnet.vpn

import android.content.Context
import android.os.Build
import java.io.File

internal object Provisioning {
    private fun dir(ctx: Context) = File(ctx.noBackupFilesDir, "wire")
    fun initialize(ctx: Context) {
        val dir = java.io.File(ctx.noBackupFilesDir, "wire")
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
    }

    fun hasFixture(ctx: Context) = Build.HARDWARE == "ranchu" && DeviceIdentity.available(dir(ctx))

    fun scope(ctx: Context): String {
        val root = dir(ctx)
        if (Build.HARDWARE != "ranchu" || File(root, "scope").takeIf { it.isFile }?.readText()?.trim() != "device") return "app"
        if (File(root, "dual").isFile) return "dual"
        return if (File(root, "public").isFile) "public" else "device"
    }

    fun fixture(ctx: Context): GatewaySession {
        check(hasFixture(ctx))
        val root = dir(ctx)
        DeviceIdentity.verify(root)
        val full = scope(ctx) != "app"
        return GatewaySession(File(root, "endpoint").readText().trim(), 1, "192.0.2.1",
            full, File(root, "dual").isFile, full && File(root, "handover").isFile, false) {
            root to DeviceIdentity.load(root)
        }
    }
}
