package io.fortisnet.probe;

import org.junit.Test;
import static org.junit.Assert.*;

public class EnergyTest {
    @Test public void usesActualElapsedTimeAndCounterUnits() {
        String report = Energy.report("wifi", 1750, 1800000, 3112500, 3100000,
                8200000000L, 8150000000L, 270, 280);
        assertTrue(report.contains("\"device_mAh\":12.500000"));
        assertTrue(report.contains("\"device_mAh_per_hour\":25.000000"));
        assertTrue(report.contains("\"device_mean_mW\":100.0"));
    }

    @Test public void missingOrFlatEnergyDoesNotInventPower() {
        for (long end : new long[]{Long.MIN_VALUE, 0, 10, 20}) {
            assertTrue(Energy.report("cellular", 600, 600000, 100, 99, 10, end, 280, 280)
                    .contains("\"device_mean_mW\":null"));
        }
    }

    @Test public void rejectsInvalidIntervalsAndCounters() {
        for (long elapsed : new long[]{599999, 660001})
            assertThrows(IllegalArgumentException.class, () ->
                    Energy.report("wifi", 600, elapsed, 100, 50, 0, 0, 280, 280));
        for (long end : new long[]{Long.MIN_VALUE, 0, 100, 101})
            assertThrows(IllegalArgumentException.class, () ->
                    Energy.report("wifi", 600, 600000, 100, end, 0, 0, 280, 280));
    }

    @Test public void detectsAndroidVirtualDevices() {
        assertTrue(Energy.virtual("ranchu", "", ""));
        assertTrue(Energy.virtual("", "sdk_gphone64_arm64", ""));
        assertFalse(Energy.virtual("tensor", "oriole", "google/oriole/oriole"));
    }
}
