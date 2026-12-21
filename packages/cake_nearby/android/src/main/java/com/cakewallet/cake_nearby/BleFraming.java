package com.cakewallet.cake_nearby;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.List;

/**
 * Byte stream of the Bluetooth LE transport. Pure logic: no Android types, so the JVM tests and
 * the Swift twin ({@code NearbyBleCore.swift}) check the same bytes.
 *
 * <p>The stream is a sequence of records. Each record has a four-byte big-endian header whose top
 * byte is the record type and whose low 24 bits are the body length, then the body. A data record's
 * body is a four-byte sequence number and the message (1 to 8192 bytes, the limit of every Nearby
 * transport). The stream is cut into chunks of at most ATT MTU − 3 bytes; a record may span chunks
 * and a chunk may end one record and start the next.
 */
final class BleFraming {
    private BleFraming() {}

    static final int LIMIT = 8192;
    static final int VERSION = 1;
    static final int TOKEN = 16;
    static final int HEADER = 4;
    /** ATT_MTU 23 minus the 3-byte ATT header: the smallest chunk any stack allows. */
    static final int MIN_CHUNK = 20;
    /** The largest attribute value ATT allows. */
    static final int MAX_CHUNK = 512;

    static final int DATA = 0, HELLO = 1, WELCOME = 2, ACK = 3, CLOSE = 4, REJECT = 5;
    static final int FLAG_RESUMABLE = 1;
    static final int REJECT_BUSY = 1, REJECT_VERSION = 2, REJECT_MALFORMED = 3;
    static final long MAX_SEQ = 0xFFFFFFFFL;

    static final String INBOX_LABEL = "nearby-link/1 inbox";
    static final String OUTBOX_LABEL = "nearby-link/1 outbox";

    /** A record that breaks the rules. The link that carried it ends. */
    static final class ProtocolException extends Exception {
        private static final long serialVersionUID = 1L;
        final int reason;
        ProtocolException(String message) { this(message, REJECT_MALFORMED); }
        ProtocolException(String message, int reason) {
            super(message);
            this.reason = reason;
        }
    }

    static final class Record {
        final int type;
        final byte[] body;
        Record(int type, byte[] body) {
            this.type = type;
            this.body = body;
        }
    }

    static final class Hello {
        final int flags;
        final byte[] token;
        final long next;
        Hello(int flags, byte[] token, long next) {
            this.flags = flags;
            this.token = token;
            this.next = next;
        }
        boolean resumable() { return (flags & FLAG_RESUMABLE) != 0; }
    }

    /** -1 for a data record, otherwise the only body length the type allows. */
    static int fixedLength(int type) {
        switch (type) {
            case DATA: return -1;
            case HELLO: return 2 + TOKEN + 4;
            case WELCOME: return 1 + 4;
            case ACK: return 4;
            case CLOSE: return 0;
            case REJECT: return 1;
            default: throw new IllegalArgumentException("type");
        }
    }

    static boolean validHeader(int type, int length) {
        if (type < DATA || type > REJECT) return false;
        int fixed = fixedLength(type);
        return fixed < 0 ? length >= 5 && length <= 4 + LIMIT : length == fixed;
    }

    static byte[] record(int type, byte[] body) {
        if (!validHeader(type, body.length)) throw new IllegalArgumentException("record");
        byte[] out = new byte[HEADER + body.length];
        int header = (type << 24) | body.length;
        putInt(out, 0, header);
        System.arraycopy(body, 0, out, HEADER, body.length);
        return out;
    }

    static byte[] data(long seq, byte[] payload) {
        if (payload == null || payload.length < 1 || payload.length > LIMIT) throw new IllegalArgumentException("payload");
        byte[] body = new byte[4 + payload.length];
        putUnsigned(body, 0, seq);
        System.arraycopy(payload, 0, body, 4, payload.length);
        return record(DATA, body);
    }

    static byte[] hello(int flags, byte[] token, long next) {
        if (token == null || token.length != TOKEN || (flags & ~FLAG_RESUMABLE) != 0) throw new IllegalArgumentException("hello");
        byte[] body = new byte[2 + TOKEN + 4];
        body[0] = (byte) VERSION;
        body[1] = (byte) flags;
        System.arraycopy(token, 0, body, 2, TOKEN);
        putUnsigned(body, 2 + TOKEN, next);
        return record(HELLO, body);
    }

    static byte[] welcome(long next) {
        byte[] body = new byte[5];
        body[0] = (byte) VERSION;
        putUnsigned(body, 1, next);
        return record(WELCOME, body);
    }

    static byte[] ack(long next) {
        byte[] body = new byte[4];
        putUnsigned(body, 0, next);
        return record(ACK, body);
    }

    static byte[] close() { return record(CLOSE, new byte[0]); }

    static byte[] reject(int reason) { return record(REJECT, new byte[]{(byte) reason}); }

    static Hello parseHello(Record record) throws ProtocolException {
        if (record.type != HELLO) throw new ProtocolException("expected hello");
        byte[] b = record.body;
        if ((b[0] & 0xFF) != VERSION || (b[1] & ~FLAG_RESUMABLE) != 0) {
            throw new ProtocolException("version", REJECT_VERSION);
        }
        byte[] token = new byte[TOKEN];
        System.arraycopy(b, 2, token, 0, TOKEN);
        return new Hello(b[1], token, getUnsigned(b, 2 + TOKEN));
    }

    /** The peer's next expected sequence number, from a WELCOME. */
    static long parseWelcome(Record record) throws ProtocolException {
        if (record.type != WELCOME) throw new ProtocolException("expected welcome");
        if ((record.body[0] & 0xFF) != VERSION) throw new ProtocolException("version", REJECT_VERSION);
        return getUnsigned(record.body, 1);
    }

    static long parseAck(Record record) { return getUnsigned(record.body, 0); }

    static long dataSeq(Record record) { return getUnsigned(record.body, 0); }

    static byte[] dataPayload(Record record) {
        byte[] out = new byte[record.body.length - 4];
        System.arraycopy(record.body, 4, out, 0, out.length);
        return out;
    }

    static int clampChunk(int max) { return Math.max(MIN_CHUNK, Math.min(MAX_CHUNK, max)); }

    /** Reassembles records from chunks cut anywhere. A bad header fails at once, before its body. */
    static final class Decoder {
        private final int allowed;
        private final byte[] header = new byte[HEADER];
        private int headerFill, type;
        private byte[] body;
        private int bodyFill;

        /** Accepts every type. */
        Decoder() { this(0x3F); }

        /** Accepts only the types whose bit is set in {@code allowedTypes}. */
        Decoder(int allowedTypes) { allowed = allowedTypes; }

        List<Record> feed(byte[] chunk) throws ProtocolException {
            List<Record> out = new ArrayList<>(1);
            int i = 0;
            while (i < chunk.length) {
                if (body == null) {
                    int n = Math.min(HEADER - headerFill, chunk.length - i);
                    System.arraycopy(chunk, i, header, headerFill, n);
                    headerFill += n;
                    i += n;
                    if (headerFill < HEADER) break;
                    int value = getInt(header, 0);
                    int t = value >>> 24, length = value & 0xFFFFFF;
                    if (t > REJECT || (allowed & (1 << t)) == 0 || !validHeader(t, length)) {
                        throw new ProtocolException("header");
                    }
                    type = t;
                    body = new byte[length];
                    bodyFill = 0;
                }
                int n = Math.min(body.length - bodyFill, chunk.length - i);
                System.arraycopy(chunk, i, body, bodyFill, n);
                bodyFill += n;
                i += n;
                if (bodyFill == body.length) {
                    out.add(new Record(type, body));
                    body = null;
                    headerFill = 0;
                }
            }
            return out;
        }

        boolean midRecord() { return headerFill > 0; }

        void reset() {
            headerFill = 0;
            body = null;
            bodyFill = 0;
        }
    }

    /** The first 16 bytes of SHA-256(label ‖ service UUID bytes): a characteristic of that service. */
    static byte[] characteristic(byte[] service, String label) {
        if (service.length != 16) throw new IllegalArgumentException("service");
        try {
            MessageDigest sha = MessageDigest.getInstance("SHA-256");
            sha.update(label.getBytes(StandardCharsets.UTF_8));
            sha.update(service);
            byte[] out = new byte[16];
            System.arraycopy(sha.digest(), 0, out, 0, 16);
            return out;
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    static boolean constantTimeEquals(byte[] a, byte[] b) {
        return a != null && b != null && MessageDigest.isEqual(a, b);
    }

    static void putInt(byte[] out, int at, int value) {
        out[at] = (byte) (value >>> 24);
        out[at + 1] = (byte) (value >>> 16);
        out[at + 2] = (byte) (value >>> 8);
        out[at + 3] = (byte) value;
    }

    static void putUnsigned(byte[] out, int at, long value) {
        if (value < 0 || value > MAX_SEQ) throw new IllegalArgumentException("u32");
        putInt(out, at, (int) value);
    }

    static int getInt(byte[] in, int at) {
        return ((in[at] & 0xFF) << 24) | ((in[at + 1] & 0xFF) << 16) | ((in[at + 2] & 0xFF) << 8) | (in[at + 3] & 0xFF);
    }

    static long getUnsigned(byte[] in, int at) { return getInt(in, at) & 0xFFFFFFFFL; }
}
