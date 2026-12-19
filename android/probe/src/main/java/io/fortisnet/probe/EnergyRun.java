package io.fortisnet.probe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Bundle;
import android.os.PowerManager;
import android.os.SystemClock;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** Shell-launched, screen-off whole-device sampling in the isolated debug probe. */
public final class EnergyRun extends Instrumentation {
    private String link;
    private int seconds;
    private final CountDownLatch stop = new CountDownLatch(1);
    private volatile String failure;
    private volatile long deadline;

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        link = args.getString("link", "");
        try { seconds = Integer.parseInt(args.getString("seconds", "")); }
        catch (NumberFormatException ignored) { seconds = 0; }
        start();
    }

    private void save(String json) throws IOException {
        try (FileOutputStream out = getTargetContext().openFileOutput("energy.json", Context.MODE_PRIVATE)) {
            out.write((json + "\n").getBytes(StandardCharsets.UTF_8));
        }
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        int code = Activity.RESULT_CANCELED;
        try {
            save("{\"status\":\"incomplete\"}");
            String report;
            try {
                report = measure(getTargetContext());
            } catch (IllegalStateException | IllegalArgumentException e) {
                // Only expose the probe's fixed reason codes.
                String reason = String.valueOf(e.getMessage());
                if (!reason.matches("[a-z_]+")) reason = "measurement_error";
                report = "{\"status\":\"rejected\",\"reason\":\"" + reason + "\"}";
            }
            save(report);
            result.putString("result", report);
            if (report.startsWith("{\"status\":\"ok\"")) code = Activity.RESULT_OK;
        } catch (IOException | InterruptedException | RuntimeException e) {
            result.putString("result", "incomplete");
        }
        finish(code, result);
    }

    private boolean matches(NetworkCapabilities caps) {
        return caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == link.equals("wifi")
                && caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == link.equals("cellular");
    }

    private void reject(String reason) {
        failure = reason;
        stop.countDown();
    }

    private int temperature(Context ctx) {
        Intent battery = ctx.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (battery == null || battery.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) != 0
                || battery.getIntExtra(BatteryManager.EXTRA_STATUS, -1) != BatteryManager.BATTERY_STATUS_DISCHARGING)
            throw new IllegalStateException("not_discharging");
        if (!battery.hasExtra(BatteryManager.EXTRA_TEMPERATURE))
            throw new IllegalStateException("temperature_unavailable");
        return battery.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0);
    }

    private String measure(Context ctx) throws InterruptedException {
        if (Energy.virtual(Build.HARDWARE, Build.PRODUCT, Build.FINGERPRINT))
            throw new IllegalStateException("virtual_device");
        if (!(link.equals("wifi") || link.equals("cellular")) || seconds < 600 || seconds > 7200)
            throw new IllegalArgumentException("invalid_parameters");
        PowerManager power = ctx.getSystemService(PowerManager.class);
        BatteryManager battery = ctx.getSystemService(BatteryManager.class);
        ConnectivityManager cm = ctx.getSystemService(ConnectivityManager.class);
        long readyBy = SystemClock.elapsedRealtime() + 90000;
        while (true) {
            Intent state = ctx.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (!power.isInteractive() && state != null
                    && state.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) == 0
                    && state.getIntExtra(BatteryManager.EXTRA_STATUS, -1) == BatteryManager.BATTERY_STATUS_DISCHARGING)
                break;
            if (SystemClock.elapsedRealtime() >= readyBy) throw new IllegalStateException("setup_timeout");
            Thread.sleep(1000);
        }
        Network vpn = cm.getActiveNetwork();
        if (vpn == null || !matches(cm.getNetworkCapabilities(vpn)))
            throw new IllegalStateException("vpn_transport_unconfirmed");
        ConnectivityManager.NetworkCallback callback = new ConnectivityManager.NetworkCallback() {
            @Override public void onAvailable(Network network) {
                if (!vpn.equals(network)) reject("route_changed");
            }
            @Override public void onLost(Network network) { reject("route_lost"); }
            @Override public void onCapabilitiesChanged(Network network, NetworkCapabilities caps) {
                if (!vpn.equals(network) || !matches(caps)) reject("transport_changed");
            }
        };
        BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) {
                if (Intent.ACTION_POWER_CONNECTED.equals(intent.getAction())) reject("power_connected");
                else if (deadline == 0 || SystemClock.elapsedRealtime() < deadline) reject("early_screen_wake");
                else stop.countDown();
            }
        };
        IntentFilter filter = new IntentFilter(Intent.ACTION_POWER_CONNECTED);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        ctx.registerReceiver(receiver, filter);
        try {
            cm.registerDefaultNetworkCallback(callback);
            try {
                int temp = temperature(ctx);
                if (power.isInteractive()) throw new IllegalStateException("screen_on");
                long charge = battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER);
                if (charge <= 0) throw new IllegalStateException("charge_unavailable");
                long energy = battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_ENERGY_COUNTER);
                long start = SystemClock.elapsedRealtime();
                deadline = start + seconds * 1000L;
                // No wake lock or periodic sampling. A late screen wake may end deep sleep.
                stop.await(seconds, TimeUnit.SECONDS);
                long elapsed = SystemClock.elapsedRealtime() - start;
                long endCharge = battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER);
                long endEnergy = battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_ENERGY_COUNTER);
                int endTemp = temperature(ctx);
                if (!vpn.equals(cm.getActiveNetwork()) || !matches(cm.getNetworkCapabilities(vpn)))
                    throw new IllegalStateException("vpn_transport_unconfirmed");
                if (failure != null) throw new IllegalStateException(failure);
                return Energy.report(link, seconds, elapsed, charge, endCharge, energy, endEnergy, temp, endTemp);
            } finally { cm.unregisterNetworkCallback(callback); }
        } finally { ctx.unregisterReceiver(receiver); }
    }
}
