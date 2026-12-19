package io.fortisnet.probe;

import java.util.Locale;

final class Energy {
    static boolean virtual(String hardware, String product, String fingerprint) {
        String id = (hardware + " " + product + " " + fingerprint).toLowerCase(Locale.ROOT);
        return id.contains("ranchu") || id.contains("goldfish") || id.contains("sdk_gphone")
                || id.contains("emulator") || id.contains("generic/sdk");
    }

    static String report(String link, int seconds, long elapsedMs, long startCharge,
                         long endCharge, long startEnergy, long endEnergy, int startTemp, int endTemp) {
        if (!("wifi".equals(link) || "cellular".equals(link)) || seconds < 600 || seconds > 7200)
            throw new IllegalArgumentException("invalid_parameters");
        if (elapsedMs < seconds * 1000L || elapsedMs > seconds * 1100L)
            throw new IllegalArgumentException("outside_time_window");
        if (startCharge <= endCharge || endCharge <= 0)
            throw new IllegalArgumentException("charge_unavailable_or_not_decreasing");
        double hours = elapsedMs / 3600000.0;
        double mah = (startCharge - endCharge) / 1000.0;
        String power = startEnergy > endEnergy && endEnergy > 0
                ? Double.toString((startEnergy - endEnergy) / 1000000.0 / hours) : "null";
        return String.format(Locale.ROOT,
                "{\"status\":\"ok\",\"link\":\"%s\",\"requested_s\":%d,\"elapsed_ms\":%d,"
                + "\"device_mAh\":%.6f,\"device_mAh_per_hour\":%.6f,\"device_mean_mW\":%s,"
                + "\"start_deciC\":%d,\"end_deciC\":%d}",
                link, seconds, elapsedMs, mah, mah / hours, power, startTemp, endTemp);
    }
}
