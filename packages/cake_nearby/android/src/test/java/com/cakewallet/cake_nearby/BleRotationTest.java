package com.cakewallet.cake_nearby;

import java.util.ArrayList;
import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

/**
 * The hub's rotation, as pure logic against a modelled radio. The timings in {@link Sim} are
 * assumptions (connection set-up and throughput were not measured on phones): the cycle figures
 * these tests print are estimates.
 */
public class BleRotationTest {

    /** A hub and its members over a modelled radio, stepped every 50 ms. */
    static final class Sim {
        final BleRotation r = new BleRotation();
        final int n;
        final long setupMs;
        final double bytesPerMs;
        final long computeMs;
        long now;
        final long[] down, up, upAt, connectAt, visits, lastVisit, awaySince;
        long longestGap;
        final boolean[] advertising, received, linked;
        final List<BleRotation.Action> actions = new ArrayList<>();
        int disconnects;

        Sim(int n, long setupMs, double bytesPerSecond, long computeMs) {
            this.n = n;
            this.setupMs = setupMs;
            this.bytesPerMs = bytesPerSecond / 1000.0;
            this.computeMs = computeMs;
            down = new long[n];
            up = new long[n];
            upAt = new long[n];
            connectAt = new long[n];
            visits = new long[n];
            lastVisit = new long[n];
            awaySince = new long[n];
            advertising = new boolean[n];
            received = new boolean[n];
            linked = new boolean[n];
            java.util.Arrays.fill(advertising, true);
        }

        /** Links every member the way the Dart hub does: one seek at a time. */
        void linkAll() {
            for (int i = 0; i < n; i++) {
                r.seek(i, now);
                int fresh = 1;
                while (r.state(i) != BleRotation.State.CONNECTED) step(fresh);
                // The pairing of this member takes a while; the others rotate meanwhile.
                long until = now + 3000;
                while (now < until) step(0);
            }
        }

        void step(int fresh) {
            now += 50;
            for (int i = 0; i < n; i++) {
                if (!r.contains(i)) continue;
                BleRotation.State s = r.state(i);
                if (s == BleRotation.State.CONNECTING && now - connectAt[i] >= setupMs) {
                    if (advertising[i]) {
                        r.connected(i, now, !linked[i]);
                        linked[i] = true;
                        visits[i]++;
                        lastVisit[i] = now;
                    } else {
                        r.failed(i, now, false);
                    }
                }
                if (r.state(i) == BleRotation.State.CONNECTED) {
                    if (awaySince[i] > 0) longestGap = Math.max(longestGap, now - awaySince[i]);
                    awaySince[i] = 0;
                } else if (linked[i] && awaySince[i] == 0) {
                    awaySince[i] = now;
                }
                if (r.state(i) == BleRotation.State.CONNECTED) {
                    boolean moved = false;
                    double budget = bytesPerMs * 50;
                    if (down[i] > 0) {
                        down[i] = Math.max(0, down[i] - (long) budget);
                        moved = true;
                        if (down[i] == 0) received[i] = true;
                    }
                    if (up[i] > 0 && now >= upAt[i]) {
                        up[i] = Math.max(0, up[i] - (long) budget);
                        moved = true;
                    }
                    if (moved) r.activity(i, now);
                }
                r.status(i, down[i] > 0, false);
                if (advertising[i] && r.state(i) != BleRotation.State.CONNECTED) r.seen(i, now);
            }
            for (BleRotation.Action a : r.plan(now, fresh)) {
                actions.add(a);
                switch (a.kind) {
                    case CONNECT: connectAt[a.id] = now; break;
                    case DISCONNECT: disconnects++; r.lost(a.id, now); break;
                    default: break;
                }
            }
        }

        boolean dead(int id) {
            for (BleRotation.Action a : actions) if (a.id == id && a.kind == BleRotation.Action.Kind.DEAD) return true;
            return false;
        }

        int count(BleRotation.Action.Kind kind) {
            int c = 0;
            for (BleRotation.Action a : actions) if (a.kind == kind) c++;
            return c;
        }

        /** Time until every member received {@code downBytes} and the hub received {@code upBytes} from each, sent {@code computeMs} after. */
        long round(long downBytes, long upBytes) {
            long start = now;
            java.util.Arrays.fill(received, false);
            for (int i = 0; i < n; i++) down[i] = downBytes;
            while (true) {
                for (int i = 0; i < n; i++) {
                    if (received[i] && upAt[i] < start) {
                        up[i] = upBytes;
                        upAt[i] = now + computeMs;
                    }
                }
                step(0);
                boolean done = true;
                for (int i = 0; i < n; i++) if (!received[i] || up[i] > 0 || upAt[i] < start) done = false;
                if (done) return now - start;
                if (now - start > 600_000) throw new AssertionError("round did not finish");
            }
        }

        /** Time until every member was connected at some point (a member already connected counts). */
        long cycle() {
            long start = now;
            boolean[] seen = new boolean[n];
            while (true) {
                step(0);
                boolean all = true;
                for (int i = 0; i < n; i++) {
                    if (r.state(i) == BleRotation.State.CONNECTED) seen[i] = true;
                    if (!seen[i]) all = false;
                }
                if (all) return now - start;
                if (now - start > 600_000) throw new AssertionError("cycle did not finish");
            }
        }
    }

    @Test public void groupsWithinTheBudgetKeepTheirConnections() {
        for (int n = 1; n <= BleRotation.BUDGET; n++) {
            Sim sim = new Sim(n, 1500, 3000, 300);
            sim.linkAll();
            sim.round(20_000, 20_000);
            for (int i = 0; i < 400; i++) sim.step(0);
            assertEquals("n=" + n, 0, sim.disconnects);
            assertFalse(sim.r.rotating());
        }
    }

    @Test public void largeGroupRotatesAndEveryoneIsServed() {
        Sim sim = new Sim(15, 1500, 3000, 300);
        sim.linkAll();
        assertTrue(sim.r.rotating());
        long idle = sim.cycle();
        long round = sim.round(30_000, 30_000);
        long finish = sim.round(300, 0);
        System.out.printf(java.util.Locale.ROOT, "15 members, 1.5 s set-up, 3 KB/s: idle cycle %.1f s, 30 KB each way %.1f s, finish %.1f s%n",
                idle / 1000.0, round / 1000.0, finish / 1000.0);
        assertTrue("idle cycle " + idle, idle < 20_000);
        assertTrue("finish " + finish, finish < 20_000);
        assertEquals(0, sim.count(BleRotation.Action.Kind.DEAD));
    }

    /** Printed estimates for the documentation, at the pessimistic and optimistic ends. */
    @Test public void estimates() {
        long[][] cases = {{1500, 3000}, {2500, 1500}, {1000, 8500}};
        for (long[] c : cases) {
            Sim sim = new Sim(15, c[0], c[1], 500);
            sim.linkAll();
            long idle = sim.cycle();
            long setup = sim.round(40_000, 300);
            long round = sim.round(30_000, 30_000);
            long finish = sim.round(300, 0);
            // Whole milliseconds, so the Swift run of the same model can be compared exactly.
            System.out.printf("estimate set-up %d ms, %d B/s: idle cycle %d ms, roster %d ms, round %d ms, finish %d ms, dead %d%n",
                    c[0], c[1], idle, setup, round, finish, sim.count(BleRotation.Action.Kind.DEAD));
            assertEquals(0, sim.count(BleRotation.Action.Kind.DEAD));
        }
    }

    @Test public void aMemberWaitingForItsTurnIsNotUnreachable() {
        // Every member has a lot to receive, so slots stay busy for minutes.
        Sim sim = new Sim(15, 2500, 1500, 500);
        sim.linkAll();
        sim.longestGap = 0;
        sim.round(100_000, 100_000);
        assertEquals(0, sim.count(BleRotation.Action.Kind.DEAD));
        // A waiting member is visited again well before it gives up on the hub.
        System.out.printf("longest gap between visits under load: %d ms%n", sim.longestGap);
        assertTrue("gap " + sim.longestGap, sim.longestGap < BleRotation.MEMBER_WAIT_MS - 10_000);
    }

    @Test public void aMemberThatLeavesIsReportedOnceAfterTheTimeout() {
        Sim sim = new Sim(10, 1500, 3000, 300);
        sim.linkAll();
        long gone = sim.now;
        sim.advertising[3] = false;
        long reported = -1;
        for (int i = 0; i < 2000 && reported < 0; i++) {
            sim.step(0);
            if (sim.dead(3)) reported = sim.now;
        }
        assertTrue("never reported", reported > 0);
        long after = reported - gone;
        // The member is looked for at its next poll (at most 10 s away) and then for 20 s.
        assertTrue("reported after " + after, after >= BleRotation.UNREACHABLE_MS && after <= BleRotation.UNREACHABLE_MS + BleRotation.POLL_MAX_MS + BleRotation.CONNECT_TIMEOUT_MS + 2000);
        for (int i = 0; i < 1000; i++) sim.step(0);
        assertEquals(1, sim.count(BleRotation.Action.Kind.DEAD));
        assertFalse(sim.r.contains(3));
    }

    @Test public void persistentLinkThatDropsGetsTwentySecondsToComeBack() {
        Sim sim = new Sim(3, 1500, 3000, 300);
        sim.linkAll();
        sim.advertising[1] = false;
        sim.r.lost(1, sim.now);
        long dropped = sim.now;
        while (!sim.dead(1)) sim.step(0);
        long after = sim.now - dropped;
        assertTrue("dead after " + after, after >= BleRotation.UNREACHABLE_MS && after <= BleRotation.UNREACHABLE_MS + 1000);
        // It comes back in time: no report.
        Sim back = new Sim(3, 1500, 3000, 300);
        back.linkAll();
        back.advertising[1] = false;
        back.r.lost(1, back.now);
        for (int i = 0; i < 200; i++) back.step(0);
        back.advertising[1] = true;
        for (int i = 0; i < 400; i++) back.step(0);
        assertFalse(back.dead(1));
        assertEquals(BleRotation.State.CONNECTED, back.r.state(1));
    }

    @Test public void radioLimitShrinksTheBudget() {
        BleRotation r = new BleRotation();
        long now = 0;
        for (int i = 0; i < 8; i++) {
            r.seek(i, now);
            List<BleRotation.Action> a = r.plan(now, 1);
            if (i < 4) {
                assertEquals("CONNECT:" + i, a.get(0).toString());
                r.connected(i, now, true);
            } else if (i == 4) {
                assertEquals("CONNECT:4", a.get(0).toString());
                r.failed(4, now, true);
                assertEquals(4, r.budget());
            }
            now += 100;
        }
        assertTrue(r.rotating());
    }

    @Test public void pinnedLinkIsNeverEvicted() {
        Sim sim = new Sim(12, 1500, 3000, 300);
        sim.linkAll();
        // The last linked member is pinned until the next seek.
        int last = 11;
        long before = sim.disconnects;
        for (int i = 0; i < 2000; i++) sim.step(0);
        assertTrue(sim.disconnects > before);
        for (BleRotation.Action a : sim.actions) {
            if (a.kind == BleRotation.Action.Kind.DISCONNECT && a.id == last) {
                // Allowed only before it was linked (while it was another link's turn).
                fail("pinned link evicted");
            }
        }
    }

    @Test public void closedLinkDrainsThenGivesUp() {
        BleRotation r = new BleRotation();
        r.seek(0, 0);
        r.plan(0, 1);
        r.connected(0, 10, true);
        r.status(0, true, false);
        r.lost(0, 20);
        r.close(0, 20);
        r.seen(0, 30);
        List<BleRotation.Action> a = r.plan(30, 0);
        assertEquals("[CONNECT:0]", a.toString());
        // Never comes back: dropped silently (no DEAD) when the drain time is up.
        r.failed(0, 8030, false);
        List<BleRotation.Action> late = new ArrayList<>();
        for (long t = 8030; t <= 20 + BleRotation.DRAIN_MS; t += 250) late.addAll(r.plan(t, 0));
        assertTrue(late.toString(), late.toString().contains("DROP:0"));
        assertFalse(late.toString().contains("DEAD"));
    }

    @Test public void stalledAttemptTimesOut() {
        BleRotation r = new BleRotation();
        r.seek(0, 0);
        assertEquals("[CONNECT:0]", r.plan(0, 1).toString());
        assertEquals("[]", r.plan(BleRotation.CONNECT_TIMEOUT_MS - 1, 1).toString());
        List<BleRotation.Action> a = r.plan(BleRotation.CONNECT_TIMEOUT_MS, 1);
        assertEquals("[DISCONNECT:0, CONNECT:0]", a.toString());
    }
}
