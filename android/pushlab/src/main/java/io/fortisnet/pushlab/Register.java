package io.fortisnet.pushlab;

import android.app.Activity;
import android.os.Bundle;
import com.google.firebase.FirebaseApp;
import com.google.firebase.messaging.FirebaseMessaging;

/** ADB reads the current registration only inside this dedicated debug app. */
public final class Register extends Activity {
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        if (FirebaseApp.getApps(this).isEmpty()) {
            finish();
            return;
        }
        FirebaseMessaging.getInstance().getToken().addOnCompleteListener(task -> {
            if (task.isSuccessful()) Receipt.storeRegistration(this, task.getResult());
            finish();
        });
    }
}
