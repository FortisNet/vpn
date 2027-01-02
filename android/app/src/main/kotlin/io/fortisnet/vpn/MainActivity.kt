package io.fortisnet.vpn

import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var statusCallback: (() -> Unit)? = null

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        if (FortisService.changed === statusCallback) FortisService.changed = null
        statusCallback = null
        super.cleanUpFlutterEngine(engine)
    }

    private var localPermission: MethodChannel.Result? = null
    private var notificationRequest: MethodChannel.Result? = null

    private fun notificationToken(result: MethodChannel.Result, prompt: Boolean) {
        if (com.google.firebase.FirebaseApp.getApps(this).isEmpty()) {
            result.error("configuration", "Push is not configured", null)
            return
        }
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            if (!prompt || notificationRequest != null || localPermission != null) {
                result.success(null)
                return
            }
            notificationRequest = result
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 4829)
            return
        }
        if (!getSystemService(android.app.NotificationManager::class.java).areNotificationsEnabled()) {
            result.success(null)
            return
        }
        com.google.firebase.messaging.FirebaseMessaging.getInstance().token.addOnCompleteListener {
            if (it.isSuccessful) result.success(it.result)
            else result.error("token", "Push unavailable", null)
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 4830) {
            val pending = localPermission
            localPermission = null
            pending?.success(SessionAlerts.settings(this))
        }
        if (code == 4829) {
            val result = notificationRequest ?: return
            notificationRequest = null
            notificationToken(result, false)
        }
    }

    // Permission must precede a billable window. The ordinary connect still
    // checks consent in case Android revoked it between these two steps.
    private var permissionReply: MethodChannel.Result? = null
    private var waiting = false
    private var selectedGateway: String? = null
    private companion object { val updating = java.util.concurrent.atomic.AtomicBoolean() }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "io.fortisnet.vpn/integrity").setMethodCallHandler { call, result ->
            val challenge = call.arguments as? String
            if (call.method != "evidence" || challenge == null || !challenge.matches(Regex("[A-Za-z0-9_-]{43}"))) {
                result.notImplemented()
            } else {
                val request = com.google.android.play.core.integrity.IntegrityTokenRequest.builder().setNonce(challenge).build()
                com.google.android.play.core.integrity.IntegrityManagerFactory.create(applicationContext)
                    .requestIntegrityToken(request).addOnCompleteListener {
                        if (it.isSuccessful) result.success(it.result.token())
                        else result.error("integrity", "Device verification unavailable", null)
                    }
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "io.fortisnet.vpn/notifications").setMethodCallHandler { call, result ->
            if (call.method == "token") notificationToken(result, call.arguments == true)
            else result.notImplemented()
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "io.fortisnet.vpn/session-alerts").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "request" -> if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED &&
                        localPermission == null && notificationRequest == null &&
                        SessionAlerts.shouldAsk(this, call.arguments == true)) {
                        localPermission = result
                        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 4830)
                        return@setMethodCallHandler
                    }
                    "sync", "clear", "set" -> SessionAlerts.update(this, call.method, call.arguments as? Map<*, *>)
                    "settings" -> Unit
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(SessionAlerts.settings(this))
            } catch (_: Exception) {
                if (localPermission === result) localPermission = null
                result.error("alerts", "Session alerts unavailable", null)
            }
        }
        Provisioning.initialize(applicationContext)
        FortisService.reconcile(applicationContext)
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "fortiswire/android")
        statusCallback = { channel.invokeMethod("statusChanged", null) }
        FortisService.changed = statusCallback
        channel.setMethodCallHandler { call, result ->
                val managed = ManagedDevice(applicationContext)
                when (call.method) {
                    "openAppSettings" -> {
                        val settings = Intent(
                            android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            android.net.Uri.fromParts("package", packageName, null)
                        )
                        result.success(runCatching { startActivity(settings) }.isSuccess)
                        return@setMethodCallHandler
                    }
                    "prepareVpn" -> {
                        val prompt = VpnService.prepare(this)
                        when {
                            waiting || permissionReply != null -> result.success("busy")
                            prompt == null -> result.success("ok")
                            else -> {
                                permissionReply = result
                                startActivityForResult(prompt, 719)
                            }
                        }
                        return@setMethodCallHandler
                    }
                    "coverageExtended" -> {
                        FortisService.coverageExtended?.invoke()
                        result.success("ok")
                        return@setMethodCallHandler
                    }
                    "devicePublicKey" -> {
                        kotlin.concurrent.thread {
                            val publicKey = runCatching { managed.devicePublicKey() }.getOrNull()
                            runOnUiThread { result.success(publicKey) }
                        }
                        return@setMethodCallHandler
                    }
                    "renewAccount", "recoverAccount", "productExpiry", "installProduct", "accountProof", "activateAccount", "enroll", "forget", "revocationID" -> {
                        val renewal = call.method == "productExpiry" || (managed.hasProduct() &&
                            call.method in setOf("installProduct", "accountProof"))
                        if ((!renewal && (waiting || !FortisService.idle)) ||
                            !updating.compareAndSet(false, true)) {
                            result.error("busy", "Disconnect first", null)
                            return@setMethodCallHandler
                        }
                        kotlin.concurrent.thread {
                            val response = try {
                                when (call.method) {
                                    "renewAccount", "recoverAccount" -> managed.renewAccount(call.arguments as String)
                                    "productExpiry" -> managed.productExpiry()
                                    "installProduct" -> { managed.installProduct(call.arguments as String); "ok" }
                                    "accountProof" -> managed.accountProof(call.arguments as String)
                                    "activateAccount" -> { managed.activateAccount(); "ok" }
                                    "enroll" -> { managed.enroll(call.arguments); "ok" }
                                    "forget" -> { managed.forget(); "ok" }
                                    else -> managed.read().revocationID
                                }
                            } catch (_: Exception) { "failed" }
                            runOnUiThread {
                                updating.set(false)
                                result.success(response)
                                if (response == "installed" || response == "ok" && call.method in setOf("enroll", "forget", "activateAccount", "installProduct")) {
                                    channel.invokeMethod("profileChanged", null)
                                }
                            }
                        }
                        return@setMethodCallHandler
                    }
                    "lastAdmission" -> {
                        result.success(getSharedPreferences("protection", MODE_PRIVATE).getLong("lastAdmission", 0L))
                        return@setMethodCallHandler
                    }
                    "protectionPolicy" -> {
                        result.success(FortisService.policy(this))
                        return@setMethodCallHandler
                    }
                    "withholdRequests" -> {
                        result.success(FortisService.withholds(this))
                        return@setMethodCallHandler
                    }
                    "vpnSettings" -> {
                        // Viewing system settings never requires an enrolled profile.
                        val opened = runCatching {
                            startActivity(Intent(android.provider.Settings.ACTION_VPN_SETTINGS))
                        }.isSuccess
                        result.success(opened)
                        return@setMethodCallHandler
                    }
                    "gateways" -> {
                        val checkPool = call.argument<Boolean>("checkPool") == true &&
                            FortisService.state == "down"
                        kotlin.concurrent.thread {
                            val addresses = try { if (managed.present()) managed.authorizedGateways(checkPool) else null } catch (_: Exception) { emptyList() }
                            runOnUiThread { result.success(addresses) }
                        }
                        return@setMethodCallHandler
                    }
                    "scope" -> {
                        result.success(if (managed.present()) "managed" else Provisioning.scope(this))
                        return@setMethodCallHandler
                    }
                    "switch" -> {
                        val address = call.argument<String>("gateway")
                        if (address == null || !FortisService.requestSwitch(address, call.argument("origin"), call.argument("product")) { result.success(it) }) {
                            result.success("switchFailed")
                        }
                        return@setMethodCallHandler
                    }
                    "sessionOrigin" -> {
                        result.success(FortisService.sessionOrigin(call.argument("id"), call.argument("address")))
                        return@setMethodCallHandler
                    }
                    "processMetrics" -> {
                        result.success(processMetrics())
                        return@setMethodCallHandler
                    }
                    "status" -> Unit
                    "connect" -> if (!updating.get() && !waiting && FortisService.idle) {
                        if (!FortisService.provisioned(this)) {
                            result.error("missing_profile", "Enroll a device before connecting", null)
                            return@setMethodCallHandler
                        }
                        selectedGateway = call.argument<String>("gateway")
                        if (call.arguments != null && (selectedGateway == null || !managed.present())) {
                            result.error("missing_profile", "Managed device required", null)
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
                        if (!FortisService.idle) {
                            startService(Intent(this, FortisService::class.java).setAction("disconnect"))
                        } else FortisService.advance(ConnectionEvent.DISCONNECT_REQUESTED)
                    }
                    else -> { result.notImplemented(); return@setMethodCallHandler }
                }
                val snapshot = if (waiting) "permission" else FortisService.snapshot()
                val metrics = if (snapshot.startsWith("active/")) {
                    processMetrics()?.joinToString("/", prefix = "/metrics/").orEmpty()
                } else ""
                val tag = if (snapshot.startsWith("active/")) FortisService.displayTag() else ""
                result.success(snapshot + metrics + tag)
            }
    }

    // The Android VPN service and the UI share a process.
    private fun processMetrics(): List<Long>? = runCatching {
        val pages = java.io.File("/proc/self/statm").readText().split(' ')[1].toLong()
        val rss = pages * android.system.Os.sysconf(android.system.OsConstants._SC_PAGESIZE)
        val cpu = android.os.Process.getElapsedCpuTime() * 1000L
        listOf(android.os.SystemClock.elapsedRealtimeNanos(), cpu, rss)
    }.getOrNull()

    private fun launch() {
        FortisService.advance(ConnectionEvent.START_REQUESTED)
        try {
            startForegroundService(Intent(this, FortisService::class.java).putExtra("gateway", selectedGateway))
        } catch (_: Exception) {
            FortisService.advance(ConnectionEvent.STARTUP_FAILED)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 719) {
            val reply = permissionReply
            permissionReply = null
            reply?.success(if (resultCode == RESULT_OK) "ok" else "denied")
            return
        }
        if (requestCode != 718 || !waiting) return
        waiting = false
        if (resultCode == RESULT_OK) launch() else FortisService.advance(ConnectionEvent.CONSENT_DENIED)
    }
}
