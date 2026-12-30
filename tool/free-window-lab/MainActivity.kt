package io.fortisnet.vpn

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import java.io.File

// Compiled only into a throwaway emulator copy. Finish the activity after
// every command so the actual service runs without a foreground UI.
class MainActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val device = ManagedDevice(this)
        val service = Intent(this, FortisService::class.java)
        when (intent.getStringExtra("step")) {
            "key" -> File(filesDir, "public").writeText(device.accountProof("A".repeat(43)).getValue("device"))
            "start", "alternate", "paid" -> {
                check(VpnService.prepare(this) == null)
                device.installProduct(File(filesDir, "fixture").readText())
                when (intent.getStringExtra("step")) {
                    "start" -> startForegroundService(service)
                    "alternate" -> startForegroundService(service.putExtra("gateway", "127.0.0.2"))
                }
            }
            "alerts" -> {
                SessionAlerts.update(this, "set", mapOf("ready" to true))
                SessionAlerts.update(this, "sync", mapOf("next" to 8000L))
            }
            "resetAlerts" -> {
                SessionAlerts.update(this, "clear")
                SessionAlerts.update(this, "set", mapOf("ready" to false))
            }
            "resume" -> startForegroundService(service)
            "stop" -> startService(service.setAction("disconnect"))
        }
        finish()
    }
}
