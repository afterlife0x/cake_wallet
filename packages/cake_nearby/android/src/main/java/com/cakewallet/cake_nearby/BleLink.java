package com.cakewallet.cake_nearby;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

/**
 * One virtual link: the ordered, reliable message stream between two devices, which outlives
 * the Bluetooth connections that carry it. Pure logic, driven by {@link BleSession} on one thread.
 *
 * <p>Every message gets a sequence number and stays stored until the other side acknowledges it.
 * When a connection starts, the central says HELLO (its token and the next number it expects),
 * the peripheral answers WELCOME (the next number it expects), and each side resends, byte for
 * byte, every stored message from that number on. Above this layer nothing is sealed again.
 *
 * <p>One chunk is outstanding at a time: {@link #nextChunk} hands one out, {@link #chunkSent}
 * (the write response, or the indication accepted) allows the next.
 */
final class BleLink {
    /** Stored messages per direction: a message the other side has not acknowledged yet stays here. */
    static final int MAX_FRAMES = 128;
    static final int MAX_BYTES = 512 * 1024;

    static final int OK = 0;

    final boolean central;
    private byte[] token;
    private boolean resumable;

    private final List<byte[]> frames = new ArrayList<>();
    private int bytes;
    /** Every message below ackedNext was acknowledged; nextSeq is the next number to give out. */
    private long ackedNext, nextSeq;
    /** The next message to transmit on this connection, and the end of what was ever transmitted. */
    private long cursor, sentNext;

    private long rxNext;
    private boolean ackDue;

    private boolean connected, ready, everReady, closeWanted, closeProduced, peerClosed;
    private final ArrayDeque<byte[]> control = new ArrayDeque<>();
    private byte[] current;
    private int currentType, offset;
    private long currentSeq;
    private boolean inFlight;
    private final BleFraming.Decoder decoder = new BleFraming.Decoder();

    /** What one chunk brought. */
    static final class Incoming {
        final List<byte[]> frames = new ArrayList<>();
        /** The handshake of this connection completed with this chunk. */
        boolean ready;
        boolean closed;
        int rejected;
        /** Data, or an acknowledgement: the link was used. */
        boolean activity;
    }

    /** A central's link. {@code token} names the link to the peripheral on every reconnection. */
    static BleLink central(byte[] token, boolean resumable) {
        if (token == null || token.length != BleFraming.TOKEN) throw new IllegalArgumentException("token");
        BleLink link = new BleLink(true);
        link.token = token.clone();
        link.resumable = resumable;
        return link;
    }

    /** A peripheral's link: unbound until it admits a first HELLO. */
    static BleLink peripheral() { return new BleLink(false); }

    private BleLink(boolean central) { this.central = central; }

    boolean resumable() { return resumable; }
    boolean bound() { return token != null; }
    boolean connected() { return connected; }
    boolean ready() { return ready; }
    boolean everReady() { return everReady; }
    boolean peerClosed() { return peerClosed; }
    long rxNext() { return rxNext; }
    int storedFrames() { return frames.size(); }

    /** Stores a message for sending. False when the store is full or the link is closing. */
    boolean enqueue(byte[] payload) {
        if (payload == null || payload.length < 1 || payload.length > BleFraming.LIMIT) return false;
        if (closeWanted || peerClosed || nextSeq >= BleFraming.MAX_SEQ) return false;
        if (frames.size() >= MAX_FRAMES || bytes + payload.length > MAX_BYTES) return false;
        frames.add(payload.clone());
        bytes += payload.length;
        nextSeq++;
        return true;
    }

    /** Sends CLOSE after every stored message was transmitted. */
    void queueClose() { closeWanted = true; }

    /** The CLOSE record has been handed to the radio. */
    boolean closeProduced() { return closeProduced; }

    /** A Bluetooth connection is ready to carry chunks. A central speaks first. */
    void connectionStarted() {
        reset();
        connected = true;
        if (central) control.add(BleFraming.hello(resumable ? BleFraming.FLAG_RESUMABLE : 0, token, rxNext));
    }

    /** The connection ended. Stored messages stay for the next one. */
    void connectionLost() {
        reset();
        connected = false;
        cursor = ackedNext;
    }

    private void reset() {
        ready = false;
        decoder.reset();
        control.clear();
        current = null;
        offset = 0;
        inFlight = false;
        ackDue = false;
        closeProduced = false;
    }

    /** Whether a peripheral would admit this HELLO, without changing anything. */
    int check(BleFraming.Hello hello) {
        if (central) return BleFraming.REJECT_MALFORMED;
        if (token == null) return hello.next == 0 ? OK : BleFraming.REJECT_MALFORMED;
        if (!BleFraming.constantTimeEquals(token, hello.token) || !resumable || !hello.resumable()) {
            return BleFraming.REJECT_BUSY;
        }
        if (closeWanted || peerClosed) return BleFraming.REJECT_BUSY;
        return hello.next >= ackedNext && hello.next <= sentNext ? OK : BleFraming.REJECT_MALFORMED;
    }

    /** Admits a HELLO on the current connection (after {@link #connectionStarted}) and answers WELCOME. */
    int admit(BleFraming.Hello hello) throws BleFraming.ProtocolException {
        int verdict = check(hello);
        if (verdict != OK) return verdict;
        if (!connected) throw new IllegalStateException("not connected");
        if (token == null) {
            token = hello.token.clone();
            resumable = hello.resumable();
        }
        acknowledge(hello.next);
        cursor = hello.next;
        ready = true;
        everReady = true;
        control.add(BleFraming.welcome(rxNext));
        return OK;
    }

    /** The next chunk to send, at most {@code max} bytes; null while one is outstanding or nothing is due. */
    byte[] nextChunk(int max) {
        if (!connected || inFlight) return null;
        int limit = BleFraming.clampChunk(max);
        byte[] buffer = new byte[limit];
        int fill = 0;
        while (fill < limit) {
            if (current == null && !pick()) break;
            int n = Math.min(limit - fill, current.length - offset);
            System.arraycopy(current, offset, buffer, fill, n);
            offset += n;
            fill += n;
            if (offset == current.length) {
                if (currentType == BleFraming.DATA) sentNext = Math.max(sentNext, currentSeq + 1);
                if (currentType == BleFraming.CLOSE) closeProduced = true;
                current = null;
                offset = 0;
            }
        }
        if (fill == 0) return null;
        inFlight = true;
        if (fill == limit) return buffer;
        byte[] out = new byte[fill];
        System.arraycopy(buffer, 0, out, 0, fill);
        return out;
    }

    // Control records first, then the acknowledgement, then stored messages, then CLOSE.
    private boolean pick() {
        byte[] next = control.poll();
        if (next != null) {
            current = next;
            currentType = (next[0] & 0xFF);
            return true;
        }
        if (!ready || closeProduced) return false;
        if (ackDue) {
            ackDue = false;
            current = BleFraming.ack(rxNext);
            currentType = BleFraming.ACK;
            return true;
        }
        if (cursor < nextSeq) {
            currentSeq = cursor++;
            current = BleFraming.data(currentSeq, frames.get((int) (currentSeq - ackedNext)));
            currentType = BleFraming.DATA;
            return true;
        }
        if (closeWanted) {
            current = BleFraming.close();
            currentType = BleFraming.CLOSE;
            return true;
        }
        return false;
    }

    /** The outstanding chunk was delivered to the other side's stack. */
    void chunkSent() { inFlight = false; }

    boolean inFlight() { return inFlight; }

    /** Feeds one received chunk. A protocol error ends the link. */
    Incoming receive(byte[] chunk) throws BleFraming.ProtocolException {
        if (!connected) throw new BleFraming.ProtocolException("not connected");
        Incoming in = new Incoming();
        for (BleFraming.Record record : decoder.feed(chunk)) {
            if (peerClosed) throw new BleFraming.ProtocolException("after close");
            switch (record.type) {
                case BleFraming.WELCOME: {
                    if (!central || ready) throw new BleFraming.ProtocolException("welcome");
                    long next = BleFraming.parseWelcome(record);
                    acknowledge(next);
                    cursor = next;
                    ready = true;
                    everReady = true;
                    in.ready = true;
                    break;
                }
                case BleFraming.REJECT:
                    if (!central || ready) throw new BleFraming.ProtocolException("reject");
                    in.rejected = record.body[0] & 0xFF;
                    if (in.rejected == 0) in.rejected = BleFraming.REJECT_MALFORMED;
                    return in;
                case BleFraming.DATA: {
                    if (!ready) throw new BleFraming.ProtocolException("data before handshake");
                    if (BleFraming.dataSeq(record) != rxNext) throw new BleFraming.ProtocolException("sequence");
                    in.frames.add(BleFraming.dataPayload(record));
                    rxNext++;
                    ackDue = true;
                    in.activity = true;
                    break;
                }
                case BleFraming.ACK:
                    if (!ready) throw new BleFraming.ProtocolException("ack before handshake");
                    acknowledge(BleFraming.parseAck(record));
                    in.activity = true;
                    break;
                case BleFraming.CLOSE:
                    if (!ready) throw new BleFraming.ProtocolException("close before handshake");
                    peerClosed = true;
                    in.closed = true;
                    break;
                default:
                    throw new BleFraming.ProtocolException("unexpected record");
            }
        }
        return in;
    }

    private void acknowledge(long next) throws BleFraming.ProtocolException {
        if (next < ackedNext || next > sentNext) throw new BleFraming.ProtocolException("acknowledgement");
        int count = (int) (next - ackedNext);
        for (int i = 0; i < count; i++) bytes -= frames.get(i).length;
        frames.subList(0, count).clear();
        ackedNext = next;
        if (cursor < ackedNext) cursor = ackedNext;
    }

    /** Something is stored, queued or partly sent: this side still has work on the link. */
    boolean pendingOut() {
        return ackedNext < nextSeq || !control.isEmpty() || ackDue || current != null || inFlight
                || (closeWanted && !closeProduced);
    }

    /** A record is partly sent or partly received. */
    boolean midRecord() { return current != null || decoder.midRecord(); }

    /** Every stored message was acknowledged. */
    boolean drained() { return ackedNext == nextSeq; }
}
