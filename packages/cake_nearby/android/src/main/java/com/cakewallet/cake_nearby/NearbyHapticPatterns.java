package com.cakewallet.cake_nearby;

import android.os.VibrationEffect;
import java.util.ArrayList;
import java.util.List;

/**
 * The haptic patterns of the nearby experience, the same events as the Core Haptics patterns of
 * NearbyHaptics in ios/Classes/NearbyLink.swift, and how each is played on Android:
 *
 * <ul>
 *   <li>a {@link VibrationEffect.Composition} of primitives where they match the pattern better
 *       and the vibrator supports them;
 *   <li>otherwise a waveform with amplitudes (API 26+) that traces the pattern's intensity over
 *       time;
 *   <li>on vibrators without amplitude control, short on/off pulses at the same times.
 * </ul>
 *
 * Only plain Java here, so the mapping is tested on the JVM.
 */
final class NearbyHapticPatterns {
    private NearbyHapticPatterns() {}

    /** A Core Haptics event: transient when {@code duration} is 0. Times in ms, values 0..1. */
    static final class Event {
        final int at, duration, attack, decay;
        final float intensity, sharpness;

        Event(int at, int duration, float intensity, float sharpness, int attack, int decay) {
            this.at = at;
            this.duration = duration;
            this.intensity = intensity;
            this.sharpness = sharpness;
            this.attack = attack;
            this.decay = decay;
        }

        boolean isTransient() {
            return duration == 0;
        }
    }

    /** One primitive of a composition, at {@code at} ms from the start. */
    static final class Primitive {
        final int id, at;
        final float scale;

        Primitive(int id, float scale, int at) {
            this.id = id;
            this.scale = scale;
            this.at = at;
        }
    }

    private static Event tap(int at, float intensity, float sharpness) {
        return new Event(at, 0, intensity, sharpness, 0, 0);
    }

    private static Event hum(int at, int duration, float intensity, float sharpness, int attack, int decay) {
        return new Event(at, duration, intensity, sharpness, attack, decay);
    }

    /** The events of {@code name}, as NearbyLink.swift defines them; null for an unknown name. */
    static Event[] events(String name) {
        if (name == null) return null;
        switch (name) {
            // A calm heartbeat while waiting for the touch: a soft, low "lub"
            // and a weaker "dub" a quarter of a second later.
            case "pulse": return new Event[] {tap(0, .42f, .08f), tap(240, .24f, .05f)};
            // The other phone appeared: a gentle swell.
            case "approach": return new Event[] {hum(0, 450, .45f, .25f, 400, 50)};
            // Phones touched: a crisp knock followed by a fading rumble.
            case "connect": return new Event[] {tap(0, 1f, .75f), hum(20, 380, .55f, .12f, 0, 360)};
            // Each verification symbol settling into place.
            case "tick": return new Event[] {tap(0, .55f, .6f)};
            case "success":
                return new Event[] {tap(0, .6f, .45f), tap(140, 1f, .7f), hum(160, 300, .3f, .1f, 0, 280)};
            case "error":
                return new Event[] {tap(0, .85f, .9f), tap(100, .85f, .9f), tap(200, .85f, .9f)};
            default: return null;
        }
    }

    /**
     * Primitives for the patterns they reproduce better than a waveform: short taps (CLICK for
     * crisp ones, LOW_TICK for the dull heartbeat) and the swell (SLOW_RISE). Null for the
     * patterns with a long fading rumble (connect, success), which no primitive has: those use
     * the waveform.
     */
    static Primitive[] composition(String name) {
        if (name == null) return null;
        switch (name) {
            case "pulse":
                return new Primitive[] {
                    new Primitive(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, .42f, 0),
                    new Primitive(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, .24f, 240),
                };
            case "approach":
                return new Primitive[] {new Primitive(VibrationEffect.Composition.PRIMITIVE_SLOW_RISE, .45f, 0)};
            case "tick":
                return new Primitive[] {new Primitive(VibrationEffect.Composition.PRIMITIVE_CLICK, .55f, 0)};
            case "error":
                return new Primitive[] {
                    new Primitive(VibrationEffect.Composition.PRIMITIVE_CLICK, .85f, 0),
                    new Primitive(VibrationEffect.Composition.PRIMITIVE_CLICK, .85f, 100),
                    new Primitive(VibrationEffect.Composition.PRIMITIVE_CLICK, .85f, 200),
                };
            default: return null;
        }
    }

    /**
     * The delay before each primitive. Android counts it from the end of the previous primitive,
     * so the primitive durations the vibrator reports place each one at its iOS start time.
     */
    static int[] delays(Primitive[] primitives, int[] durations) {
        int[] delays = new int[primitives.length];
        int end = 0;
        for (int i = 0; i < primitives.length; i++) {
            delays[i] = Math.max(0, primitives[i].at - end);
            end = Math.max(end, primitives[i].at) + Math.max(0, durations[i]);
        }
        return delays;
    }

    /** How long a transient lasts on an actuator: about 12 ms when crisp, 28 ms when dull. */
    static int tapMs(float sharpness) {
        return Math.round(30 - 20 * Math.max(0, Math.min(1, sharpness)));
    }

    /** Amplitude steps of a continuous event, so the vibrator is not asked to change every ms. */
    static final int STEP_MS = 20;

    private static float level(Event e, int t) {
        if (e.isTransient()) {
            return t >= e.at && t < e.at + tapMs(e.sharpness) ? e.intensity : 0;
        }
        int local = t - e.at;
        if (local < 0 || local >= e.duration) return 0;
        // The intensity at the middle of this step: a linear rise over the
        // attack, then, not sustained, a linear fall over the decay.
        int mid = Math.min(e.duration - 1, local / STEP_MS * STEP_MS + STEP_MS / 2);
        if (e.attack == 0 && e.decay == 0) return e.intensity;
        if (mid < e.attack) return e.intensity * (mid + .5f) / e.attack;
        int fall = mid - e.attack;
        if (e.decay == 0) return e.intensity;
        return fall < e.decay ? e.intensity * (1 - (fall + .5f) / e.decay) : 0;
    }

    static int amplitude(float intensity) {
        return intensity <= 0 ? 0 : Math.max(1, Math.min(255, Math.round(intensity * 255)));
    }

    /** A waveform for {@link VibrationEffect#createWaveform(long[], int[], int)}. */
    static final class Waveform {
        final long[] timings;
        final int[] amplitudes;

        Waveform(long[] timings, int[] amplitudes) {
            this.timings = timings;
            this.amplitudes = amplitudes;
        }
    }

    private static int length(Event[] events) {
        int end = 0;
        for (Event e : events) {
            end = Math.max(end, e.at + (e.isTransient() ? tapMs(e.sharpness) : e.duration));
        }
        return end;
    }

    /** The pattern's intensity over time; overlapping events take the stronger, as when mixed. */
    static Waveform waveform(String name) {
        Event[] events = events(name);
        if (events == null) return null;
        int end = length(events);
        List<Long> timings = new ArrayList<>();
        List<Integer> amplitudes = new ArrayList<>();
        int previous = -1;
        for (int t = 0; t < end; t++) {
            float strongest = 0;
            for (Event e : events) strongest = Math.max(strongest, level(e, t));
            int amplitude = amplitude(strongest);
            if (amplitude == previous) {
                timings.set(timings.size() - 1, timings.get(timings.size() - 1) + 1);
            } else {
                timings.add(1L);
                amplitudes.add(amplitude);
                previous = amplitude;
            }
        }
        long[] t = new long[timings.size()];
        int[] a = new int[amplitudes.size()];
        for (int i = 0; i < t.length; i++) {
            t[i] = timings.get(i);
            a[i] = amplitudes.get(i);
        }
        return new Waveform(t, a);
    }

    /** Pulse length on a vibrator without amplitude control, for a continuous event. */
    static final int HUM_MS = 30;

    /**
     * On/off timings, starting with an off time, for vibrators without amplitude control: each
     * transient as a short pulse, each continuous event as one pulse at its strongest point.
     */
    static long[] onOff(String name) {
        Event[] events = events(name);
        if (events == null) return null;
        List<long[]> pulses = new ArrayList<>();
        for (Event e : events) {
            if (e.isTransient()) {
                pulses.add(new long[] {e.at, tapMs(e.sharpness)});
            } else {
                int peak = e.at + Math.min(e.attack, Math.max(0, e.duration - HUM_MS));
                pulses.add(new long[] {peak, Math.min(HUM_MS, e.duration)});
            }
        }
        pulses.sort((x, y) -> Long.compare(x[0], y[0]));
        List<Long> timings = new ArrayList<>();
        long cursor = 0;
        for (long[] p : pulses) {
            long start = Math.max(p[0], cursor);
            long stop = Math.max(p[0] + p[1], cursor);
            if (stop <= cursor) continue;
            if (start > cursor || timings.isEmpty()) {
                timings.add(start - cursor);
                timings.add(stop - start);
            } else {
                // Overlaps the previous pulse: extend it.
                timings.set(timings.size() - 1, timings.get(timings.size() - 1) + stop - cursor);
            }
            cursor = stop;
        }
        long[] out = new long[timings.size()];
        for (int i = 0; i < out.length; i++) out[i] = timings.get(i);
        return out;
    }
}
