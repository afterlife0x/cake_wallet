package com.cakewallet.cake_nearby;

import android.annotation.TargetApi;
import android.app.Activity;
import android.app.Application;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.nio.ByteBuffer;
import java.security.SecureRandom;
import java.util.UUID;

/**
 * One Bluetooth LE Nearby session, central or peripheral. Everything runs on the main looper;
 * platform callbacks copy their data and post. Requires Android 12 (API 31): earlier releases
 * would need location permission to scan, which the hosts do not ask for.
 */
@TargetApi(31)
abstract class BleSession {
    interface Events {
        /** {@code data}: message bytes, an error code (String) for "failed", or a Map for "rssi". */
        void post(String name, int id, Object data);
    }

    static final UUID CCCD = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb");
    static final long TICK_MS = 250;
    static final SecureRandom RANDOM = new SecureRandom();

    final Context context;
    final Handler main = new Handler(Looper.getMainLooper());
    final Events events;
    final BluetoothAdapter adapter;
    boolean closed;
    boolean foreground = true;
    private BroadcastReceiver stateReceiver;
    private Application.ActivityLifecycleCallbacks lifecycle;
    private int startedActivities = -1;
    private final Runnable ticker = new Runnable() {
        @Override public void run() {
            if (closed) return;
            tick();
            if (!closed) main.postDelayed(this, TICK_MS);
        }
    };

    BleSession(Context context, Events events) {
        this.context = context.getApplicationContext();
        this.events = events;
        BluetoothManager manager = this.context.getSystemService(BluetoothManager.class);
        adapter = manager == null ? null : manager.getAdapter();
    }

    /** Stores a message for link {@code id}. False when the link is not connected yet, closed, or full. */
    abstract boolean send(int id, byte[] data);

    /** Ends gracefully: stored messages may still go out for a bounded time, then everything stops. */
    abstract void stop();

    /** Ends at once, without a goodbye. */
    abstract void close();

    abstract void tick();

    void onForegroundChanged(boolean foreground) {}

    static long now() { return SystemClock.elapsedRealtime(); }

    void post(Runnable action) {
        main.post(() -> {
            if (!closed) action.run();
        });
    }

    void startCommon() {
        stateReceiver = new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent intent) {
                int state = intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR);
                if (state == BluetoothAdapter.STATE_TURNING_OFF || state == BluetoothAdapter.STATE_OFF) {
                    fail("bluetooth-off");
                }
            }
        };
        IntentFilter filter = new IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED);
        // A system broadcast: delivered to a receiver that is not exported.
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(stateReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            context.registerReceiver(stateReceiver, filter);
        }
        if (context instanceof Application) {
            lifecycle = new Application.ActivityLifecycleCallbacks() {
                @Override public void onActivityStarted(Activity a) { count(1); }
                @Override public void onActivityStopped(Activity a) { count(-1); }
                @Override public void onActivityCreated(Activity a, Bundle b) {}
                @Override public void onActivityResumed(Activity a) {}
                @Override public void onActivityPaused(Activity a) {}
                @Override public void onActivitySaveInstanceState(Activity a, Bundle b) {}
                @Override public void onActivityDestroyed(Activity a) {}
            };
            ((Application) context).registerActivityLifecycleCallbacks(lifecycle);
        }
        main.postDelayed(ticker, TICK_MS);
    }

    // The session starts from a visible screen: one started activity at least.
    private void count(int delta) {
        if (startedActivities < 0) startedActivities = 1;
        startedActivities = Math.max(0, startedActivities + delta);
        boolean now = startedActivities > 0;
        if (now != foreground && !closed) {
            foreground = now;
            onForegroundChanged(now);
        }
    }

    void stopCommon() {
        main.removeCallbacks(ticker);
        if (stateReceiver != null) {
            try { context.unregisterReceiver(stateReceiver); } catch (RuntimeException ignored) {}
            stateReceiver = null;
        }
        if (lifecycle != null) {
            ((Application) context).unregisterActivityLifecycleCallbacks(lifecycle);
            lifecycle = null;
        }
    }

    /** A failure of the whole session (Bluetooth off, radio error): everything stops and Dart hears "failed". */
    void fail(String code) {
        if (closed) return;
        close();
        events.post("failed", -1, code);
    }

    static UUID uuid(byte[] b) {
        ByteBuffer buffer = ByteBuffer.wrap(b);
        return new UUID(buffer.getLong(), buffer.getLong());
    }

    static byte[] bytes(UUID u) {
        return ByteBuffer.allocate(16).putLong(u.getMostSignificantBits()).putLong(u.getLeastSignificantBits()).array();
    }

    static UUID characteristic(UUID service, String label) {
        return uuid(BleFraming.characteristic(bytes(service), label));
    }

    /** A fresh random service for this session: nothing in it is stable or names the app. */
    static UUID freshService() { return UUID.randomUUID(); }

    static byte[] freshToken() {
        byte[] token = new byte[BleFraming.TOKEN];
        RANDOM.nextBytes(token);
        return token;
    }
}
