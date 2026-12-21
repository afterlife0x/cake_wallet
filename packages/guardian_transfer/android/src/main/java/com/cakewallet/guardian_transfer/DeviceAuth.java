package com.cakewallet.guardian_transfer;

import android.annotation.TargetApi;
import android.app.Activity;
import android.app.KeyguardManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.os.Build;
import android.os.CancellationSignal;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.security.keystore.UserNotAuthenticatedException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Device owner authentication, the counterpart of the LAContext session in
 * GuardianTransferPlugin.swift.
 *
 * <p>iOS: "authorize" evaluates {@code .deviceOwnerAuthentication} (biometry or passcode) and
 * keeps the context as the session for at most 600 s or until "endSession"; key operations pass
 * it to the Secure Enclave, and if the system no longer accepts it they run once more with a
 * fresh context, which asks the user.
 *
 * <p>Android: "authorize" shows BiometricPrompt with strong biometrics or the device credential
 * (the authenticators the recipient keys accept) and starts the same 600 s session. A key
 * operation inside the session runs directly; outside it, or when the Keystore reports that the
 * authentication is too old, the plugin shows the prompt again and retries once. "endSession"
 * ends the plugin's session, but cannot revoke the Keystore's own 600 s authorization: that is a
 * difference from iOS (and the Keystore also accepts a recent device unlock), so the plugin never
 * uses a key without its own prompt or session.
 */
@TargetApi(31)
final class DeviceAuth implements Operations.Authentication {
    static final long SESSION_MILLIS = RecipientKeys.AUTH_SECONDS * 1000L;
    private static final long PROMPT_TIMEOUT_MINUTES = 10;
    private static final Object LOCK = new Object();
    private static long sessionSince = -1;

    enum Outcome { GRANTED, DENIED, NO_CREDENTIAL }

    interface Callback {
        void done(Outcome outcome);
    }

    static final class Denied extends Exception {
        Denied() { super("authentication"); }
    }

    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile Activity activity;
    // Main thread only: callers waiting on the prompt that is showing.
    private List<Callback> waiting;
    private CancellationSignal cancel;

    void attach(Activity activity) {
        this.activity = activity;
    }

    void detach() {
        activity = null;
        if (cancel != null) cancel.cancel();
    }

    static boolean sessionActive() {
        synchronized (LOCK) {
            return sessionSince >= 0 && SystemClock.elapsedRealtime() - sessionSince < SESSION_MILLIS;
        }
    }

    static void startSession() {
        synchronized (LOCK) {
            sessionSince = SystemClock.elapsedRealtime();
        }
    }

    static void endSession() {
        synchronized (LOCK) {
            sessionSince = -1;
        }
    }

    static boolean notAuthenticated(Throwable error) {
        for (Throwable cause = error; cause != null; cause = cause.getCause()) {
            if (cause instanceof UserNotAuthenticatedException) return true;
        }
        return false;
    }

    /** Main thread. Concurrent requests share one prompt. */
    void prompt(String reason, Callback callback) {
        if (waiting != null) {
            waiting.add(callback);
            return;
        }
        Activity current = activity;
        if (current == null || Build.VERSION.SDK_INT < 31) {
            callback.done(Outcome.DENIED);
            return;
        }
        KeyguardManager keyguard = current.getSystemService(KeyguardManager.class);
        if (keyguard == null || !keyguard.isDeviceSecure()) {
            callback.done(Outcome.NO_CREDENTIAL);
            return;
        }
        waiting = new ArrayList<>();
        waiting.add(callback);
        cancel = new CancellationSignal();
        try {
            BiometricPrompt prompt = new BiometricPrompt.Builder(current)
                    .setTitle(reason)
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG
                            | BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    .build();
            prompt.authenticate(cancel, current.getMainExecutor(),
                    new BiometricPrompt.AuthenticationCallback() {
                        @Override public void onAuthenticationSucceeded(
                                BiometricPrompt.AuthenticationResult result) {
                            finish(Outcome.GRANTED);
                        }

                        @Override public void onAuthenticationError(int code, CharSequence message) {
                            finish(code == BiometricPrompt.BIOMETRIC_ERROR_NO_DEVICE_CREDENTIAL
                                    ? Outcome.NO_CREDENTIAL : Outcome.DENIED);
                        }
                        // onAuthenticationFailed: one rejected attempt; the prompt stays open.
                    });
        } catch (RuntimeException e) {
            finish(Outcome.DENIED);
        }
    }

    private void finish(Outcome outcome) {
        List<Callback> callbacks = waiting;
        waiting = null;
        cancel = null;
        if (callbacks == null) return;
        for (Callback callback : callbacks) callback.done(outcome);
    }

    /** Executor thread only: shows the prompt on the main thread and waits for it. */
    private Outcome promptAndWait(String reason) throws InterruptedException {
        if (Looper.myLooper() == Looper.getMainLooper()) return Outcome.DENIED;
        CountDownLatch latch = new CountDownLatch(1);
        Outcome[] result = {Outcome.DENIED};
        main.post(() -> prompt(reason, outcome -> {
            result[0] = outcome;
            latch.countDown();
        }));
        if (!latch.await(PROMPT_TIMEOUT_MINUTES, TimeUnit.MINUTES)) {
            main.post(() -> {
                if (cancel != null) cancel.cancel();
            });
            return Outcome.DENIED;
        }
        return result[0];
    }

    @Override public <T> T run(String reason, Operations.Action<T> action) throws Exception {
        if (sessionActive()) {
            try {
                return action.run();
            } catch (Exception error) {
                if (!notAuthenticated(error)) throw error;
                // The Keystore no longer accepts the authentication: ask again, once.
                endSession();
            }
        }
        if (promptAndWait(reason) != Outcome.GRANTED) throw new Denied();
        try {
            return action.run();
        } catch (Exception error) {
            if (notAuthenticated(error)) throw new Denied();
            throw error;
        }
    }
}
