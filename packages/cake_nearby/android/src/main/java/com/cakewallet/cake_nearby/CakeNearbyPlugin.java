package com.cakewallet.cake_nearby;

import android.content.Context;
import android.hardware.Sensor;
import android.hardware.display.DisplayManager;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.Build;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.view.Display;
import android.view.RoundedCorner;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.HashMap;
import java.util.Map;

public final class CakeNearbyPlugin implements FlutterPlugin, ActivityAware {
    private Driver single, hub;
    // Bluetooth LE on cake.nearby.ble and cake.nearby.ble.hub (docs/bluetooth.md). Haptics and
    // the corner radius go to the local network drivers.
    private BleDriver ble, bleHub;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        single = new Driver(binding, false);
        hub = new Driver(binding, true);
        ble = new BleDriver(binding, false, single);
        bleHub = new BleDriver(binding, true, hub);
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        single.detach();
        hub.detach();
        ble.detach();
        bleHub.detach();
    }

    // The Bluetooth drivers need the activity to ask for the Nearby devices permission.
    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        ble.attach(binding);
        bleHub.attach(binding);
    }

    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override public void onDetachedFromActivity() {
        ble.detachActivity();
        bleHub.detachActivity();
    }

    private static final class Driver implements MethodChannel.MethodCallHandler {
        final Context context;
        final boolean hub;
        final MethodChannel channel;
        LanSession session;
        SensorEventListener motion;

        Driver(FlutterPluginBinding binding, boolean hub) {
            context = binding.getApplicationContext();
            this.hub = hub;
            channel = new MethodChannel(binding.getBinaryMessenger(), hub ? "cake.nearby.hub" : "cake.nearby");
            channel.setMethodCallHandler(this);
        }

        private void event(String name, int id, byte[] data) {
            if (hub) {
                Map<String, Object> args = new HashMap<>();
                args.put("link", id);
                if (data != null) args.put("data", data);
                channel.invokeMethod(name, args);
            } else {
                channel.invokeMethod(name, data);
            }
        }

        @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
            Integer id = hub && call.arguments instanceof Map ? call.argument("link") : Integer.valueOf(0);
            try {
                switch (call.method) {
                    case "start":
                        if (session != null) throw new IllegalStateException();
                        boolean discover = hub || "discover".equals(call.arguments);
                        if (!discover && !"advertise".equals(call.arguments)) throw new IllegalArgumentException();
                        session = new LanSession(context, this::event);
                        try {
                            session.start(discover, hub);
                            startMotion();
                        } catch (RuntimeException error) {
                            stop();
                            throw error;
                        }
                        break;
                    case "stop": stop(); break;
                    case "seek": active(id).seek(id); break;
                    case "close": active(id).closeLink(id); break;
                    case "send":
                        byte[] data = hub ? call.argument("data") : (byte[]) call.arguments;
                        active(id).send(id, data, result);
                        return;
                    case "haptic": haptic(call.arguments); break;
                    case "cornerRadius": result.success(cornerRadius()); return;
                    default: result.notImplemented(); return;
                }
                result.success(null);
            } catch (RuntimeException error) {
                result.error("unavailable", "Nearby operation unavailable", null);
            }
        }

        private LanSession active(Integer id) {
            if (session == null || id == null || id < 0) throw new IllegalStateException();
            return session;
        }

        private void startMotion() {
            SensorManager manager = context.getSystemService(SensorManager.class);
            Sensor sensor = manager.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION);
            if (sensor == null) return; // Manual confirmation is always available.
            motion = new SensorEventListener() {
                long last;
                @Override public void onAccuracyChanged(Sensor sensor, int accuracy) {}
                @Override public void onSensorChanged(SensorEvent sample) {
                    if (motion != this || sample.timestamp - last < 800_000_000L) return;
                    float[] a = sample.values;
                    double g = Math.sqrt(a[0]*a[0] + a[1]*a[1] + a[2]*a[2]) / SensorManager.GRAVITY_EARTH;
                    if (g > 1.25) {
                        last = sample.timestamp;
                        event("bump", -1, null);
                    }
                }
            };
            manager.registerListener(motion, sensor, 10000);
        }

        /** Plays one of the named patterns of NearbyHapticPatterns, as close to iOS as the vibrator allows. */
        @SuppressWarnings("deprecation")
        private void haptic(Object argument) {
            String name = argument instanceof String ? (String) argument : null;
            if (NearbyHapticPatterns.events(name) == null) return;
            Vibrator vibrator = Build.VERSION.SDK_INT >= 31
                    ? context.getSystemService(VibratorManager.class).getDefaultVibrator()
                    : context.getSystemService(Vibrator.class);
            if (vibrator == null || !vibrator.hasVibrator()) return;
            VibrationEffect composed = Build.VERSION.SDK_INT >= 30 ? composition(vibrator, name) : null;
            if (composed != null) {
                vibrator.vibrate(composed);
            } else if (Build.VERSION.SDK_INT >= 26 && vibrator.hasAmplitudeControl()) {
                NearbyHapticPatterns.Waveform wave = NearbyHapticPatterns.waveform(name);
                vibrator.vibrate(VibrationEffect.createWaveform(wave.timings, wave.amplitudes, -1));
            } else if (Build.VERSION.SDK_INT >= 26) {
                vibrator.vibrate(VibrationEffect.createWaveform(NearbyHapticPatterns.onOff(name), -1));
            } else {
                vibrator.vibrate(NearbyHapticPatterns.onOff(name), -1);
            }
        }

        /**
         * The pattern's primitives when the vibrator has all of them. Several primitives need
         * their durations (API 31) to start at the iOS times; otherwise the waveform plays.
         */
        private static VibrationEffect composition(Vibrator vibrator, String name) {
            if (Build.VERSION.SDK_INT < 30) return null;
            NearbyHapticPatterns.Primitive[] primitives = NearbyHapticPatterns.composition(name);
            if (primitives == null) return null;
            if (primitives.length > 1 && Build.VERSION.SDK_INT < 31) return null;
            int[] ids = new int[primitives.length];
            for (int i = 0; i < ids.length; i++) ids[i] = primitives[i].id;
            try {
                if (!vibrator.areAllPrimitivesSupported(ids)) return null;
                int[] durations = Build.VERSION.SDK_INT >= 31
                        ? vibrator.getPrimitiveDurations(ids)
                        : new int[ids.length];
                int[] delays = NearbyHapticPatterns.delays(primitives, durations);
                VibrationEffect.Composition composition = VibrationEffect.startComposition();
                for (int i = 0; i < primitives.length; i++) {
                    composition.addPrimitive(primitives[i].id, primitives[i].scale, delays[i]);
                }
                return composition.compose();
            } catch (RuntimeException unsupported) {
                // A primitive this release does not know: the waveform plays instead.
                return null;
            }
        }

        /** The display's top corner radius in pixels (API 31+), 0 when square, null when unknown. */
        private Integer cornerRadius() {
            if (Build.VERSION.SDK_INT < 31) return null;
            DisplayManager displays = context.getSystemService(DisplayManager.class);
            Display display = displays == null ? null : displays.getDisplay(Display.DEFAULT_DISPLAY);
            if (display == null) return null;
            RoundedCorner corner = display.getRoundedCorner(RoundedCorner.POSITION_TOP_LEFT);
            return corner == null ? 0 : corner.getRadius();
        }

        private void stop() {
            if (motion != null) {
                context.getSystemService(SensorManager.class).unregisterListener(motion);
                motion = null;
            }
            if (session != null) session.close();
            session = null;
        }

        void detach() {
            stop();
            channel.setMethodCallHandler(null);
        }
    }
}
