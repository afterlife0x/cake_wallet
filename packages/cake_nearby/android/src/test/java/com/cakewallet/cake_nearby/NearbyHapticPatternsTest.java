package com.cakewallet.cake_nearby;

import android.os.VibrationEffect;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.junit.Assume;
import org.junit.Test;
import static org.junit.Assert.*;

public class NearbyHapticPatternsTest {
    private static final String[] NAMES = {"pulse", "approach", "connect", "tick", "success", "error"};

    /** The plugin's directory: Gradle runs unit tests from the module (android/). */
    private static File plugin() {
        return new File(System.getProperty("user.dir")).getAbsoluteFile().getParentFile();
    }

    private static String read(String path) throws Exception {
        File file = new File(plugin(), path);
        Assume.assumeTrue(path + " is next to the module", file.isFile());
        return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
    }

    /** Amplitude at each millisecond of a waveform. */
    private static int[] perMs(NearbyHapticPatterns.Waveform wave) {
        int total = 0;
        for (long t : wave.timings) total += (int) t;
        int[] out = new int[total];
        int at = 0;
        for (int i = 0; i < wave.timings.length; i++) {
            for (int k = 0; k < wave.timings[i]; k++) out[at++] = wave.amplitudes[i];
        }
        return out;
    }

    @Test public void everyNameTheDartSideSendsHasAPattern() throws Exception {
        String dart = read("lib/src/transport.dart");
        Matcher block = Pattern.compile("class NearbyHaptics \\{(.*?)static Future", Pattern.DOTALL).matcher(dart);
        assertTrue(block.find());
        Matcher name = Pattern.compile("static const \\w+ = \"(\\w+)\"").matcher(block.group(1));
        Set<String> sent = new LinkedHashSet<>();
        while (name.find()) sent.add(name.group(1));
        assertEquals(Set.of(NAMES), sent);
        for (String n : sent) {
            assertNotNull(n, NearbyHapticPatterns.events(n));
            assertNotNull(n, NearbyHapticPatterns.waveform(n));
            assertNotNull(n, NearbyHapticPatterns.onOff(n));
        }
        assertNull(NearbyHapticPatterns.events("unknown"));
        assertNull(NearbyHapticPatterns.waveform(null));
    }

    /** The Android events are the Core Haptics events of NearbyLink.swift, value for value. */
    @Test public void eventsMatchTheIosPatterns() throws Exception {
        String swift = read("ios/Classes/NearbyLink.swift");
        Pattern call = Pattern.compile(
                "(transient|continuous)\\(([0-9.]+), ([0-9.]+), ([0-9.]+)(?:, ([0-9.]+))?"
                        + "(?:, attack: ([0-9.]+))?(?:, decay: ([0-9.]+))?\\)");
        for (String name : NAMES) {
            Matcher line = Pattern.compile("case \"" + name + "\":\\s*return \\[(.*?)\\]\\n").matcher(swift);
            assertTrue(name, line.find());
            List<NearbyHapticPatterns.Event> ios = new ArrayList<>();
            Matcher m = call.matcher(line.group(1));
            while (m.find()) {
                int at = ms(m.group(2));
                if (m.group(1).equals("transient")) {
                    ios.add(new NearbyHapticPatterns.Event(at, 0, f(m.group(3)), f(m.group(4)), 0, 0));
                } else {
                    ios.add(new NearbyHapticPatterns.Event(at, ms(m.group(3)), f(m.group(4)), f(m.group(5)),
                            m.group(6) == null ? 0 : ms(m.group(6)), m.group(7) == null ? 0 : ms(m.group(7))));
                }
            }
            NearbyHapticPatterns.Event[] android = NearbyHapticPatterns.events(name);
            assertEquals(name, ios.size(), android.length);
            for (int i = 0; i < android.length; i++) {
                NearbyHapticPatterns.Event a = android[i], b = ios.get(i);
                String at = name + "[" + i + "]";
                assertEquals(at, b.at, a.at);
                assertEquals(at, b.duration, a.duration);
                assertEquals(at, b.intensity, a.intensity, 1e-6);
                assertEquals(at, b.sharpness, a.sharpness, 1e-6);
                assertEquals(at, b.attack, a.attack);
                assertEquals(at, b.decay, a.decay);
            }
        }
    }

    private static int ms(String seconds) {
        return Math.round(Float.parseFloat(seconds) * 1000);
    }

    private static float f(String value) {
        return Float.parseFloat(value);
    }

    @Test public void waveformsAreValidAndFollowTheEvents() {
        for (String name : NAMES) {
            NearbyHapticPatterns.Waveform wave = NearbyHapticPatterns.waveform(name);
            assertEquals(name, wave.timings.length, wave.amplitudes.length);
            for (int i = 0; i < wave.timings.length; i++) {
                assertTrue(name, wave.timings[i] > 0);
                assertTrue(name, wave.amplitudes[i] >= 0 && wave.amplitudes[i] <= 255);
                if (i > 0) assertNotEquals(name, wave.amplitudes[i - 1], wave.amplitudes[i]);
            }
            int[] amp = perMs(wave);
            // Each transient starts at its iOS time with its intensity.
            for (NearbyHapticPatterns.Event e : NearbyHapticPatterns.events(name)) {
                if (!e.isTransient()) continue;
                assertEquals(name + "@" + e.at, NearbyHapticPatterns.amplitude(e.intensity), amp[e.at]);
                assertEquals(name + "@" + e.at, NearbyHapticPatterns.tapMs(e.sharpness),
                        runLength(amp, e.at));
            }
        }
    }

    private static int runLength(int[] amp, int from) {
        int n = 0;
        while (from + n < amp.length && amp[from + n] == amp[from]) n++;
        return n;
    }

    @Test public void heartbeatIsLubThenDubAQuarterSecondLater() {
        int[] amp = perMs(NearbyHapticPatterns.waveform("pulse"));
        assertEquals(107, amp[0]); // 0.42
        assertEquals(0, amp[100]);
        assertEquals(61, amp[240]); // 0.24
        assertEquals(240 + NearbyHapticPatterns.tapMs(.05f), amp.length);
    }

    @Test public void approachSwellsForFourHundredMsThenFades() {
        int[] amp = perMs(NearbyHapticPatterns.waveform("approach"));
        assertEquals(450, amp.length);
        for (int t = 1; t < 400; t++) assertTrue("rise at " + t, amp[t] >= amp[t - 1]);
        for (int t = 401; t < 450; t++) assertTrue("fall at " + t, amp[t] <= amp[t - 1]);
        assertTrue(amp[399] >= 110 && amp[399] <= 115); // close to 0.45
        assertTrue(amp[10] < 10);
        assertTrue(amp[449] < 10);
    }

    @Test public void connectIsAKnockThenAFadingRumble() {
        int[] amp = perMs(NearbyHapticPatterns.waveform("connect"));
        assertEquals(255, amp[0]);
        assertTrue(amp[25] > 120 && amp[25] <= 140); // the rumble starts near 0.55
        for (int t = 21; t < amp.length; t++) assertTrue("fade at " + t, amp[t] <= amp[t - 1]);
        assertEquals(0, amp[amp.length - 1]);
        assertEquals(400, amp.length);
    }

    @Test public void successAndErrorKeepTheirRhythm() {
        int[] success = perMs(NearbyHapticPatterns.waveform("success"));
        assertEquals(153, success[0]);
        assertEquals(255, success[140]);
        assertTrue(success[170] > 60 && success[170] < 80); // the 0.3 tail
        assertEquals(460, success.length);
        int[] error = perMs(NearbyHapticPatterns.waveform("error"));
        for (int at : new int[] {0, 100, 200}) assertEquals(217, error[at]);
        assertEquals(0, error[50]);
        assertEquals(0, error[150]);
        assertEquals(200 + NearbyHapticPatterns.tapMs(.9f), error.length);
    }

    @Test public void compositionsPlacePrimitivesAtTheIosTimes() {
        NearbyHapticPatterns.Primitive[] pulse = NearbyHapticPatterns.composition("pulse");
        assertEquals(2, pulse.length);
        assertEquals(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, pulse[0].id);
        assertEquals(.42f, pulse[0].scale, 1e-6);
        assertEquals(.24f, pulse[1].scale, 1e-6);
        assertArrayEquals(new int[] {0, 228}, NearbyHapticPatterns.delays(pulse, new int[] {12, 12}));
        NearbyHapticPatterns.Primitive[] error = NearbyHapticPatterns.composition("error");
        assertArrayEquals(new int[] {0, 90, 90}, NearbyHapticPatterns.delays(error, new int[] {10, 10, 10}));
        // A primitive longer than the gap: the next one follows at once.
        assertArrayEquals(new int[] {0, 0, 0}, NearbyHapticPatterns.delays(error, new int[] {150, 150, 150}));
        assertEquals(VibrationEffect.Composition.PRIMITIVE_SLOW_RISE,
                NearbyHapticPatterns.composition("approach")[0].id);
        assertEquals(VibrationEffect.Composition.PRIMITIVE_CLICK, NearbyHapticPatterns.composition("tick")[0].id);
        // No primitive fades over 300 ms or more: these use the waveform.
        assertNull(NearbyHapticPatterns.composition("connect"));
        assertNull(NearbyHapticPatterns.composition("success"));
    }

    @Test public void onOffPulsesFallAtTheSameTimes() {
        // off, on, off, on...
        assertArrayEquals(new long[] {0, 28, 212, 29}, NearbyHapticPatterns.onOff("pulse"));
        assertArrayEquals(new long[] {0, 12, 88, 12, 88, 12}, NearbyHapticPatterns.onOff("error"));
        // A continuous event: one pulse where it is strongest.
        assertArrayEquals(new long[] {400, 30}, NearbyHapticPatterns.onOff("approach"));
        assertArrayEquals(new long[] {0, 15, 5, 30}, NearbyHapticPatterns.onOff("connect"));
    }
}
