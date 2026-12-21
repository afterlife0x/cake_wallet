package com.cakewallet.cake_nearby;

import android.Manifest;
import android.app.Activity;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.Build;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import java.util.HashMap;
import java.util.Map;

/**
 * The Bluetooth LE transport on channel {@code cake.nearby.ble} (two devices) or
 * {@code cake.nearby.ble.hub}: the same methods and events as the local network channels, so
 * the Dart session does not change. Methods it does not own (haptics, the corner radius) go to
 * {@code fallback}. Error codes a host can show: bluetooth-unsupported (no BLE peripheral support,
 * or Android before 12), bluetooth-permission, bluetooth-off, bluetooth-unavailable.
 */
final class BleDriver implements MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener {
    private static final String[] PERMISSIONS = {
            Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE,
    };

    private final Context context;
    private final boolean hub;
    private final MethodChannel channel;
    private final MethodChannel.MethodCallHandler fallback;
    private final int requestCode;
    private ActivityPluginBinding activity;
    private BleSession session, lingering;
    private MethodCall pendingCall;
    private MethodChannel.Result pendingResult;
    private SensorEventListener motion;

    BleDriver(FlutterPlugin.FlutterPluginBinding binding, boolean hub, MethodChannel.MethodCallHandler fallback) {
        context = binding.getApplicationContext();
        this.hub = hub;
        this.fallback = fallback;
        requestCode = hub ? 0x4E42 : 0x4E41;
        channel = new MethodChannel(binding.getBinaryMessenger(), hub ? "cake.nearby.ble.hub" : "cake.nearby.ble");
        channel.setMethodCallHandler(this);
    }

    void attach(ActivityPluginBinding binding) {
        detachActivity();
        activity = binding;
        binding.addRequestPermissionsResultListener(this);
    }

    void detachActivity() {
        if (activity != null) activity.removeRequestPermissionsResultListener(this);
        activity = null;
    }

    void detach() {
        stop(true);
        detachActivity();
        channel.setMethodCallHandler(null);
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        Integer id = hub && call.arguments instanceof Map ? call.argument("link") : Integer.valueOf(0);
        switch (call.method) {
            case "start":
                if (session != null || pendingResult != null) {
                    result.error("invalid", "Nearby is already active", null);
                    return;
                }
                if (!hub && !"discover".equals(call.arguments) && !"advertise".equals(call.arguments)) {
                    result.error("invalid", "Unknown role", null);
                    return;
                }
                pendingCall = call;
                pendingResult = result;
                withPermissions();
                return;
            case "stop":
                stop(false);
                result.success(null);
                return;
            case "seek":
                if (!(session instanceof BleCentral) || !hub || id == null) {
                    result.error("invalid", null, null);
                    return;
                }
                try {
                    ((BleCentral) session).seek(id);
                    result.success(null);
                } catch (IllegalStateException error) {
                    result.error("invalid", null, null);
                }
                return;
            case "close":
                if (session instanceof BleCentral && id != null) ((BleCentral) session).closeLink(id);
                result.success(null);
                return;
            case "send": {
                Object data = hub ? call.argument("data") : call.arguments;
                if (session == null || id == null || !(data instanceof byte[]) || !session.send(id, (byte[]) data)) {
                    result.error("send", "Send failed", null);
                } else {
                    result.success(null);
                }
                return;
            }
            default:
                fallback.onMethodCall(call, result);
        }
    }

    // ---- start: Android 12+, the Nearby devices permission, Bluetooth on ----

    private void withPermissions() {
        if (Build.VERSION.SDK_INT < 31 || !context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) {
            finishStart("bluetooth-unsupported");
            return;
        }
        if (granted()) {
            begin();
            return;
        }
        Activity host = activity == null ? null : activity.getActivity();
        if (host == null) {
            finishStart("bluetooth-permission");
            return;
        }
        host.requestPermissions(PERMISSIONS, requestCode);
    }

    private boolean granted() {
        for (String p : PERMISSIONS) {
            if (context.checkSelfPermission(p) != PackageManager.PERMISSION_GRANTED) return false;
        }
        return true;
    }

    @Override public boolean onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        if (code != requestCode) return false;
        if (pendingResult == null) return true;
        if (granted()) begin();
        else finishStart("bluetooth-permission");
        return true;
    }

    private void begin() {
        BluetoothManager manager = context.getSystemService(BluetoothManager.class);
        BluetoothAdapter adapter = manager == null ? null : manager.getAdapter();
        if (adapter == null) {
            finishStart("bluetooth-unsupported");
            return;
        }
        if (!adapter.isEnabled()) {
            finishStart("bluetooth-off");
            return;
        }
        if (lingering != null) {
            lingering.close();
            lingering = null;
        }
        boolean discover = hub || "discover".equals(pendingCall.arguments);
        // Each session's events carry who posted them: one that Dart stopped, still lingering, stays silent.
        BleSession[] self = new BleSession[1];
        BleSession.Events events = (name, id, data) -> eventFrom(self[0], name, id, data);
        try {
            if (discover) {
                BleCentral central = new BleCentral(context, events, hub);
                self[0] = central;
                session = central;
                central.start();
                startMotion();
                finishStart(null);
            } else {
                BlePeripheral peripheral = new BlePeripheral(context, events);
                self[0] = peripheral;
                session = peripheral;
                peripheral.start(error -> {
                    if (session != peripheral) return;
                    if (error == null) startMotion();
                    else session = null;
                    finishStart(error);
                });
            }
        } catch (SecurityException denied) {
            dropSession();
            finishStart("bluetooth-permission");
        } catch (RuntimeException error) {
            dropSession();
            finishStart("bluetooth-off".equals(error.getMessage()) ? "bluetooth-off" : "bluetooth-unavailable");
        }
    }

    private void finishStart(String error) {
        MethodChannel.Result result = pendingResult;
        pendingResult = null;
        pendingCall = null;
        if (result == null) return;
        if (error == null) result.success(null);
        else result.error(error, "Bluetooth Nearby unavailable", null);
    }

    private void dropSession() {
        if (session != null) session.close();
        session = null;
        stopMotion();
    }

    private void stop(boolean now) {
        if (pendingResult != null) finishStart("cancelled");
        stopMotion();
        if (session == null) return;
        BleSession ending = session;
        session = null;
        if (now) {
            ending.close();
        } else {
            // Stored messages may still go out; it speaks to nobody now, and the next start ends it.
            ending.stop();
            lingering = ending;
        }
    }

    // ---- events ----

    private void eventFrom(BleSession source, String name, int id, Object data) {
        // Sessions post from the main looper. Only the current one speaks to Dart.
        if (source == null || source != session) return;
        if ("failed".equals(name)) {
            session = null;
            stopMotion();
        }
        emit(name, id, data);
    }

    @SuppressWarnings("unchecked")
    private void emit(String name, int id, Object data) {
        if (hub) {
            Map<String, Object> args = new HashMap<>();
            args.put("link", id);
            if ("rssi".equals(name) && data instanceof Map) args.putAll((Map<String, Object>) data);
            else if ("failed".equals(name) && data != null) args.put("code", data);
            else if (data != null) args.put("data", data);
            channel.invokeMethod(name, args);
        } else {
            channel.invokeMethod(name, data);
        }
    }

    // The touch gesture, as on the local network channel: a tap above 1.25 g, at most every 0.8 s.
    private void startMotion() {
        SensorManager manager = context.getSystemService(SensorManager.class);
        Sensor sensor = manager == null ? null : manager.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION);
        if (sensor == null) return; // Manual confirmation is always available.
        motion = new SensorEventListener() {
            long last;
            @Override public void onAccuracyChanged(Sensor sensor, int accuracy) {}
            @Override public void onSensorChanged(SensorEvent sample) {
                if (motion != this || sample.timestamp - last < 800_000_000L) return;
                float[] a = sample.values;
                double g = Math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]) / SensorManager.GRAVITY_EARTH;
                if (g > 1.25) {
                    last = sample.timestamp;
                    emit("bump", -1, null);
                }
            }
        };
        manager.registerListener(motion, sensor, 10000);
    }

    private void stopMotion() {
        if (motion == null) return;
        context.getSystemService(SensorManager.class).unregisterListener(motion);
        motion = null;
    }
}
