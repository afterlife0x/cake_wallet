package com.cakewallet.cake_nearby;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Decides which of a central's virtual links hold a Bluetooth connection. Pure logic: the
 * session reports what happened and runs the actions {@link #plan} returns.
 *
 * <p>While every link fits in the budget, each one keeps its connection (and gets it back after
 * an unplanned drop): there is no rotation. With more links than the budget, a link that needs
 * the radio (messages to deliver, a member due a visit, a new member to link) takes the slot of
 * one that is idle, or of one that has had the radio for a full slice. A member that waits for
 * its turn is never counted as unreachable; only time spent looking for it and failing is.
 */
final class BleRotation {
    /** Connections held at once. Android's stack has long allowed about 7 LE links in all; one stays free for the user's own accessories. */
    static final int BUDGET = 6;
    static final int MIN_BUDGET = 2;
    /** A connected link with nothing to do for this long may give its slot away: long enough to catch a reply computed at once. */
    static final long LINGER_MS = 800;
    /** A busy link gives its slot to a waiting one after this long, at a record boundary. */
    static final long SLICE_MS = 8000;
    /** Visits to an idle member: 2 s after a visit that carried data, doubling to 10 s while visits are empty. */
    static final long POLL_MIN_MS = 2000, POLL_MAX_MS = 10000;
    /** A member not visited for this long may take a busy link's slot. */
    static final long OVERDUE_MS = 20000;
    /** Time spent failing to reach a member before it is reported disconnected. */
    static final long UNREACHABLE_MS = 20000;
    /** One attempt: connection, discovery, subscription and handshake. */
    static final long CONNECT_TIMEOUT_MS = 8000;
    static final long RETRY_MS = 1000;
    /** A member's advertisement counts as current for this long. */
    static final long SEEN_MS = 3000;
    /** A closed link keeps trying to deliver its stored messages for this long. */
    static final long DRAIN_MS = 30000;
    /** Longest time step counted towards unreachability, so a suspended app does not age its links at once. */
    static final long MAX_STEP_MS = 1000;
    /**
     * How long a member waits for the hub to come back before it reports "disconnected". Above
     * the longest gap between visits the model gives under load (about 30 s, see BleRotationTest)
     * and above the hub's own 20 s of looking for it.
     */
    static final long MEMBER_WAIT_MS = 45000;

    enum State { SEEKING, AWAY, CONNECTING, CONNECTED, DISCONNECTING }

    static final class Action {
        enum Kind {
            /** Start an attempt: to a fresh candidate for a seeking link, to the member otherwise. */
            CONNECT,
            /** End the link's connection or attempt; the link stays. */
            DISCONNECT,
            /** The member is unreachable: report "disconnected" once and forget the link. */
            DEAD,
            /** A closed link gave up delivering: forget it without an event. */
            DROP
        }
        final Kind kind;
        final int id;
        Action(Kind kind, int id) {
            this.kind = kind;
            this.id = id;
        }
        @Override public String toString() { return kind + ":" + id; }
    }

    private static final class Slot {
        final int id;
        State state = State.SEEKING;
        boolean member, pinned, closing, pending, midRecord, visitData;
        long since, lastActivity, visitEnd, closedAt;
        long lastSeen = Long.MIN_VALUE / 2, lastFailure = Long.MIN_VALUE / 2;
        long pollDelay = POLL_MIN_MS, unreachable;
        int priority;
        Slot(int id) { this.id = id; }
    }

    private final Map<Integer, Slot> slots = new LinkedHashMap<>();
    private int budget = BUDGET;
    private long lastPlan = Long.MIN_VALUE;

    int budget() { return budget; }
    int size() { return slots.size(); }
    boolean rotating() { return slots.size() > budget; }
    boolean contains(int id) { return slots.containsKey(id); }
    State state(int id) { Slot s = slots.get(id); return s == null ? null : s.state; }
    long unreachableMs(int id) { Slot s = slots.get(id); return s == null ? 0 : s.unreachable; }

    /** A new link looks for a member it does not know yet. */
    void seek(int id, long now) {
        if (slots.containsKey(id)) throw new IllegalArgumentException("link");
        Slot s = new Slot(id);
        s.since = now;
        slots.put(id, s);
        for (Slot other : slots.values()) other.pinned = false;
    }

    /** The member's advertisement was seen. */
    void seen(int id, long now) {
        Slot s = slots.get(id);
        if (s != null) s.lastSeen = now;
    }

    /** The handshake completed. {@code first}: the member was just linked; it keeps its slot until the next seek. */
    void connected(int id, long now, boolean first) {
        Slot s = slots.get(id);
        if (s == null) return;
        s.state = State.CONNECTED;
        s.member = true;
        s.since = now;
        s.lastActivity = now;
        s.lastSeen = now;
        s.visitData = false;
        s.unreachable = 0;
        if (first) {
            for (Slot other : slots.values()) other.pinned = false;
            s.pinned = true;
        }
    }

    /** An attempt failed. {@code limit}: the radio refused another connection, so the budget shrinks to what it holds. */
    void failed(int id, long now, boolean limit) {
        Slot s = slots.get(id);
        if (s == null || s.state != State.CONNECTING) return;
        s.state = s.member ? State.AWAY : State.SEEKING;
        s.since = now;
        if (limit) {
            budget = Math.max(MIN_BUDGET, Math.min(budget, active()));
        } else {
            s.lastFailure = now;
        }
    }

    /** The connection ended, planned or not. */
    void lost(int id, long now) {
        Slot s = slots.get(id);
        if (s == null) return;
        if (s.state == State.CONNECTING) {
            failed(id, now, false);
            return;
        }
        if (s.state != State.CONNECTED && s.state != State.DISCONNECTING) return;
        s.state = State.AWAY;
        s.since = now;
        s.visitEnd = now;
        s.pollDelay = s.visitData ? POLL_MIN_MS : Math.min(POLL_MAX_MS, s.pollDelay * 2);
        s.midRecord = false;
    }

    /** Data or an acknowledgement crossed the link. */
    void activity(int id, long now) {
        Slot s = slots.get(id);
        if (s == null) return;
        s.lastActivity = now;
        s.visitData = true;
    }

    /** What the link layer holds: work to send (or acknowledgements awaited), and a record cut in half. */
    void status(int id, boolean pending, boolean midRecord) {
        Slot s = slots.get(id);
        if (s == null) return;
        s.pending = pending;
        s.midRecord = midRecord;
    }

    /** The app closed the link: it stays only while it has stored messages to deliver. */
    void close(int id, long now) {
        Slot s = slots.get(id);
        if (s == null || s.closing) return;
        s.closing = true;
        s.closedAt = now;
        s.pinned = false;
    }

    void remove(int id) { slots.remove(id); }

    private int active() {
        int n = 0;
        for (Slot s : slots.values()) {
            if (s.state == State.CONNECTING || s.state == State.CONNECTED || s.state == State.DISCONNECTING) n++;
        }
        return n;
    }

    /**
     * The actions due now. {@code freshCandidates}: unknown devices with the advertisement's shape,
     * seen recently and not being tried, which seeking links may take.
     */
    List<Action> plan(long now, int freshCandidates) {
        List<Action> out = new ArrayList<>();
        long step = lastPlan == Long.MIN_VALUE ? 0 : Math.max(0, Math.min(MAX_STEP_MS, now - lastPlan));
        lastPlan = now;
        boolean persistent = slots.size() <= budget;

        for (Iterator<Slot> it = slots.values().iterator(); it.hasNext(); ) {
            Slot s = it.next();
            if (s.state == State.CONNECTING && now - s.since >= CONNECT_TIMEOUT_MS) {
                out.add(new Action(Action.Kind.DISCONNECT, s.id));
                failed(s.id, now, false);
            }
            if (s.closing && now - s.closedAt >= DRAIN_MS) {
                if (s.state != State.AWAY && s.state != State.SEEKING) out.add(new Action(Action.Kind.DISCONNECT, s.id));
                out.add(new Action(Action.Kind.DROP, s.id));
                it.remove();
                continue;
            }
            if (!s.member) continue;
            boolean wants = s.state == State.AWAY && wants(s, now, persistent);
            boolean blocked = s.state == State.CONNECTING
                    || (wants && (now - s.lastSeen > SEEN_MS || now - s.lastFailure < RETRY_MS));
            if (blocked) s.unreachable += step;
            if (s.unreachable >= UNREACHABLE_MS) {
                if (s.state != State.AWAY) out.add(new Action(Action.Kind.DISCONNECT, s.id));
                out.add(new Action(s.closing ? Action.Kind.DROP : Action.Kind.DEAD, s.id));
                it.remove();
            }
        }

        List<Slot> wanting = new ArrayList<>();
        for (Slot s : slots.values()) {
            if (s.state == State.SEEKING) {
                if (!s.closing) {
                    s.priority = 1;
                    wanting.add(s);
                }
            } else if (s.state == State.AWAY && s.member && wants(s, now, persistent)
                    && now - s.lastSeen <= SEEN_MS && now - s.lastFailure >= RETRY_MS) {
                s.priority = priority(s, now);
                wanting.add(s);
            }
        }
        // Stable: equal priorities keep the oldest visit first.
        wanting.sort((a, b) -> a.priority != b.priority ? Integer.compare(a.priority, b.priority)
                : Long.compare(a.visitEnd, b.visitEnd));

        int active = active();
        int freeing = 0;
        for (Slot s : slots.values()) if (s.state == State.DISCONNECTING) freeing++;
        int seekers = 0;
        for (Slot s : wanting) {
            if (s.state == State.SEEKING && seekers >= freshCandidates) continue;
            if (active < budget) {
                out.add(new Action(Action.Kind.CONNECT, s.id));
                s.state = State.CONNECTING;
                s.since = now;
                active++;
                if (!s.member) seekers++;
                continue;
            }
            if (s.priority > 3) continue;
            if (freeing > 0) {
                freeing--;
                if (!s.member) seekers++;
                continue;
            }
            Slot victim = victim(now, s.priority <= 2);
            if (victim != null) {
                out.add(new Action(Action.Kind.DISCONNECT, victim.id));
                victim.state = State.DISCONNECTING;
                victim.since = now;
                if (!s.member) seekers++;
            }
        }
        return out;
    }

    private static boolean wants(Slot s, long now, boolean persistent) {
        if (s.closing) return s.pending;
        return persistent || s.pinned || s.pending || now - s.visitEnd >= s.pollDelay;
    }

    // 0 drain a closed link, 1 link a new member (or get the one being linked back),
    // 2 deliver or overdue visit, 3 visit, 4 keep connected while everything fits.
    private static int priority(Slot s, long now) {
        if (s.closing) return 0;
        if (s.pinned) return 1;
        if (s.pending || now - s.visitEnd >= OVERDUE_MS) return 2;
        if (now - s.visitEnd >= s.pollDelay) return 3;
        return 4;
    }

    private Slot victim(long now, boolean preempt) {
        Slot best = null;
        int bestRank = Integer.MAX_VALUE;
        long bestKey = Long.MAX_VALUE;
        for (Slot s : slots.values()) {
            if (s.state != State.CONNECTED || s.pinned || s.midRecord) continue;
            int rank;
            long key;
            if (!s.pending && now - s.lastActivity >= LINGER_MS) {
                rank = 0;
                key = s.lastActivity;
            } else if (preempt && now - s.since >= SLICE_MS) {
                rank = 1;
                key = s.since;
            } else {
                continue;
            }
            if (rank < bestRank || (rank == bestRank && key < bestKey)) {
                best = s;
                bestRank = rank;
                bestKey = key;
            }
        }
        return best;
    }
}
