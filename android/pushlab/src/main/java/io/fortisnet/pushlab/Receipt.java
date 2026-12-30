package io.fortisnet.pushlab;

import android.content.Context;
import android.os.SystemClock;
import com.google.firebase.FirebaseApp;
import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import static java.nio.charset.StandardCharsets.UTF_8;

public final class Receipt extends FirebaseMessagingService {
    static void storeRegistration(Context context, String token) {
        String project = FirebaseApp.getInstance().getOptions().getProjectId();
        try {
            Files.write(new File(context.getNoBackupFilesDir(), "registration").toPath(),
                    (project + "\n" + token).getBytes(UTF_8));
        } catch (IOException ignored) { /* Missing evidence cannot pass the lab. */ }
    }

    @Override public void onNewToken(String token) { storeRegistration(this, token); }

    @Override public void onMessageReceived(RemoteMessage message) {
        long elapsed = SystemClock.elapsedRealtime();
        String id = message.getData().get("trial");
        if (id == null || !id.matches("[0-9a-f]{32}")) return;
        try {
            File dir = getNoBackupFilesDir();
            String expected = new String(Files.readAllBytes(new File(dir, "expected").toPath()), UTF_8);
            if (!id.equals(expected)) return;
            Files.write(new File(dir, "receipt").toPath(), (id + " " + elapsed).getBytes(UTF_8));
        } catch (IOException ignored) { /* No pending test, or storage unavailable. */ }
    }
}
