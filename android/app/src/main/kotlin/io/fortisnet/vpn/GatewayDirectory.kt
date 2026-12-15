package io.fortisnet.vpn

import com.google.gson.JsonObject
import com.google.gson.JsonParser

internal object GatewayDirectory {
    private data class Candidate(val ip: String, val cpu: Int, val seen: Long, val busy: Boolean)

    private fun JsonObject.number(key: String): Long? =
        get(key)?.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isNumber }?.asString?.toLongOrNull()

    fun recovery(raw: String, location: String, allowed: Set<String>, failed: Set<String>, now: Long): String? =
        best(raw, location, allowed, failed, now) ?: best(raw, location, allowed, emptySet(), now)

    fun best(raw: String, location: String, allowed: Set<String>, failed: Set<String>, now: Long): String? {
        val root = JsonParser.parseString(raw).asJsonObject
        val time = root.number("serverTime") ?: return null
        val nodes = root.getAsJsonArray("nodes")
        if (root.number("version") != 1L || time !in now-30..now+5 || nodes.size() > 256) return null
        return nodes.mapNotNull { entry ->
            val node = entry.asJsonObject
            val ip = node["ipv4"].asString
            val seen = node.number("lastSeen") ?: return@mapNotNull null
            val maxAge = if (node.has("availableSlots")) {
                if (node.number("availableSlots") !in 0L..32L) return@mapNotNull null
                19
            } else 29
            val cpu = if (!node.has("cpuPercent") || node["cpuPercent"].isJsonNull) 101L
                      else node.number("cpuPercent")?.takeIf { it in 0L..100L } ?: return@mapNotNull null
            if (ip !in allowed || ip in failed || node["location"].asString != location ||
                !node["vpnReady"].asJsonPrimitive.isBoolean || !node["vpnReady"].asBoolean ||
                seen !in time-maxAge..time+5 || seen !in now-maxAge..now+5) null
            else Candidate(ip, cpu.toInt(), seen, node["sustainedLoad"]?.asBoolean == true)
        }.minWithOrNull(compareBy<Candidate> { it.cpu == 101 }.thenBy { it.busy }.thenBy { it.cpu }.thenByDescending { it.seen }.thenBy { it.ip })?.ip
    }
}
