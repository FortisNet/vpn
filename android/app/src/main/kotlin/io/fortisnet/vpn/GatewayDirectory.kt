package io.fortisnet.vpn

import com.google.gson.JsonObject
import com.google.gson.JsonParser

internal object GatewayDirectory {
    private data class Candidate(val ip: String, val cpu: Int, val seen: Long, val busy: Boolean)

    private fun JsonObject.number(key: String): Long? =
        get(key)?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isNumber }?.asString?.toLongOrNull()

    fun best(raw: String, location: String, allowed: Set<String>, failed: Set<String>, now: Long): String? {
        val root = JsonParser.parseString(raw).asJsonObject
        val time = root.number("serverTime") ?: return null
        val nodes = root.getAsJsonArray("nodes")
        if (root.number("version") != 1L || time !in now-30..now+5 || nodes.size() > 256) return null
        return nodes.mapNotNull { entry ->
            val node = entry.asJsonObject
            val ip = node["ipv4"].asString
            val seen = node.number("lastSeen") ?: return@mapNotNull null
            val cpu = node.number("cpuPercent") ?: return@mapNotNull null
            if (ip !in allowed || ip in failed || node["location"].asString != location ||
                !node["vpnReady"].asJsonPrimitive.isBoolean || !node["vpnReady"].asBoolean ||
                seen !in time-29..time+5 || seen !in now-29..now+5 || cpu !in 0L..100L) null
            else Candidate(ip, cpu.toInt(), seen, node["sustainedLoad"]?.asBoolean == true)
        }.minWithOrNull(compareBy<Candidate> { it.busy }.thenBy { it.cpu }.thenByDescending { it.seen }.thenBy { it.ip })?.ip
    }
}
