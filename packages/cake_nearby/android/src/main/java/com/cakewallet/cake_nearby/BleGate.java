package com.cakewallet.cake_nearby;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;

/**
 * The peripheral's door. Connecting or subscribing reserves nothing: a central becomes the
 * peripheral's peer only with a complete, valid HELLO as its very first record. A central that
 * has not completed it within {@link #FIRST_RECORD_MS} of its first contact, or sends anything
 * else, is turned away and the peripheral stays available. Pure logic, keyed by any peer handle.
 */
final class BleGate<K> {
    static final long FIRST_RECORD_MS = 3000;
    /** Centrals in the doorway at once; more are turned away until one leaves. */
    static final int MAX_WAITING = 8;

    private static final class Entry {
        final BleFraming.Decoder decoder = new BleFraming.Decoder(1 << BleFraming.HELLO);
        final long deadline;
        Entry(long deadline) { this.deadline = deadline; }
    }

    private final Map<K, Entry> waiting = new HashMap<>();

    /** First contact (a connection or subscription the platform reports). False when the doorway is full. */
    boolean arrived(K peer, long now) {
        if (waiting.containsKey(peer)) return true;
        if (waiting.size() >= MAX_WAITING) return false;
        waiting.put(peer, new Entry(now + FIRST_RECORD_MS));
        return true;
    }

    /**
     * Feeds a chunk from a central that is not the peer. Returns its HELLO once complete, null
     * while it is still incomplete. Throws when the central must be turned away; it is then forgotten.
     */
    BleFraming.Hello offer(K peer, byte[] chunk, long now) throws BleFraming.ProtocolException {
        if (!arrived(peer, now)) throw new BleFraming.ProtocolException("doorway full", BleFraming.REJECT_BUSY);
        Entry entry = waiting.get(peer);
        try {
            if (now >= entry.deadline) throw new BleFraming.ProtocolException("too slow");
            List<BleFraming.Record> records = entry.decoder.feed(chunk);
            if (records.isEmpty()) return null;
            // HELLO is alone until WELCOME: nothing may follow it in the same chunk.
            if (records.size() != 1 || entry.decoder.midRecord()) throw new BleFraming.ProtocolException("after hello");
            waiting.remove(peer);
            return BleFraming.parseHello(records.get(0));
        } catch (BleFraming.ProtocolException error) {
            waiting.remove(peer);
            throw error;
        }
    }

    /** Centrals whose time ran out, forgotten here; the caller drops them. */
    List<K> expired(long now) {
        List<K> out = new ArrayList<>();
        for (Iterator<Map.Entry<K, Entry>> it = waiting.entrySet().iterator(); it.hasNext(); ) {
            Map.Entry<K, Entry> e = it.next();
            if (now >= e.getValue().deadline) {
                out.add(e.getKey());
                it.remove();
            }
        }
        return out;
    }

    void forget(K peer) { waiting.remove(peer); }

    boolean waiting(K peer) { return waiting.containsKey(peer); }

    int size() { return waiting.size(); }

    void clear() { waiting.clear(); }
}
