package com.cakewallet.cake_nearby;

import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import org.junit.Test;
import static org.junit.Assert.*;

/** Framing, virtual links and the peripheral's door. Golden vectors are shared with the Swift test. */
public class BleFramingTest {
    static final byte[] SERVICE = hex("0f1e2d3c4b5a69788796a5b4c3d2e1f0");
    static final byte[] TOKEN = hex("000102030405060708090a0b0c0d0e0f");

    // ---- golden vectors: the Swift test (scratchpad ble/swift) checks the same hex strings ----

    @Test public void goldenCharacteristics() {
        assertEquals("7939891bff56f16febb55f378b491101", toHex(BleFraming.characteristic(SERVICE, BleFraming.INBOX_LABEL)));
        assertEquals("6d12b5b3c4bd71fbd968e9c695f7bb2b", toHex(BleFraming.characteristic(SERVICE, BleFraming.OUTBOX_LABEL)));
    }

    @Test public void goldenRecords() {
        assertEquals("01000016" + "0101" + toHex(TOKEN) + "00000007", toHex(BleFraming.hello(1, TOKEN, 7)));
        assertEquals("02000005" + "01" + "00000003", toHex(BleFraming.welcome(3)));
        assertEquals("03000004" + "0000002a", toHex(BleFraming.ack(42)));
        assertEquals("04000000", toHex(BleFraming.close()));
        assertEquals("0500000101", toHex(BleFraming.reject(1)));
        assertEquals("00000007" + "00000009" + "616263", toHex(BleFraming.data(9, "abc".getBytes())));
    }

    /** A central's first connection: HELLO, then three messages, cut for a 23-byte ATT MTU. */
    @Test public void goldenChunks() throws Exception {
        assertEquals(GOLDEN_CHUNKS_MTU23, String.join(",", centralChunks(20)));
        assertEquals(GOLDEN_CHUNKS_MTU185, String.join(",", centralChunks(182)));
    }

    static final String GOLDEN_CHUNKS_MTU23 =
            "010000160101000102030405060708090a0b0c0d,"
            + "0e0f00000000,"
            + "0000000500000000610000000600000001626300,"
            + "00006800000002000102030405060708090a0b0c,"
            + "0d0e0f101112131415161718191a1b1c1d1e1f20,"
            + "2122232425262728292a2b2c2d2e2f3031323334,"
            + "35363738393a3b3c3d3e3f404142434445464748,"
            + "494a4b4c4d4e4f505152535455565758595a5b5c,"
            + "5d5e5f60616263";
    static final String GOLDEN_CHUNKS_MTU185 =
            "010000160101000102030405060708090a0b0c0d0e0f00000000,"
            + "00000005000000006100000006000000016263000000680000000200"
            + "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
            + "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f"
            + "404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f"
            + "60616263";

    /** HELLO alone (nothing may follow it before WELCOME), then the messages packed in chunks of {@code max}. */
    static List<String> centralChunks(int max) throws Exception {
        BleLink c = BleLink.central(TOKEN, true);
        c.enqueue("a".getBytes());
        c.enqueue("bc".getBytes());
        c.enqueue(counting(100));
        c.connectionStarted();
        List<String> out = new ArrayList<>();
        byte[] chunk;
        while ((chunk = c.nextChunk(max)) != null) {
            out.add(toHex(chunk));
            c.chunkSent();
        }
        c.receive(BleFraming.welcome(0));
        while ((chunk = c.nextChunk(max)) != null) {
            out.add(toHex(chunk));
            c.chunkSent();
        }
        return out;
    }

    // ---- decoder ----

    @Test public void fragmentedAndCoalescedChunks() throws Exception {
        ByteArrayOutputStream stream = new ByteArrayOutputStream();
        stream.write(BleFraming.data(0, new byte[]{1, 2}));
        stream.write(BleFraming.ack(5));
        stream.write(BleFraming.data(1, new byte[BleFraming.LIMIT]));
        stream.write(BleFraming.close());
        byte[] all = stream.toByteArray();
        // One byte at a time, everything at once, and random cuts give the same records.
        for (int mode = 0; mode < 3; mode++) {
            Random random = new Random(mode);
            BleFraming.Decoder decoder = new BleFraming.Decoder();
            List<BleFraming.Record> records = new ArrayList<>();
            int i = 0;
            while (i < all.length) {
                int n = mode == 0 ? 1 : mode == 1 ? all.length : 1 + random.nextInt(600);
                n = Math.min(n, all.length - i);
                records.addAll(decoder.feed(Arrays.copyOfRange(all, i, i + n)));
                i += n;
            }
            assertFalse(decoder.midRecord());
            assertEquals(4, records.size());
            assertArrayEquals(new byte[]{1, 2}, BleFraming.dataPayload(records.get(0)));
            assertEquals(5, BleFraming.parseAck(records.get(1)));
            assertEquals(BleFraming.LIMIT, BleFraming.dataPayload(records.get(2)).length);
            assertEquals(1, BleFraming.dataSeq(records.get(2)));
            assertEquals(BleFraming.CLOSE, records.get(3).type);
        }
    }

    @Test public void invalidHeadersFailBeforeTheirBody() {
        int[][] bad = {
                {BleFraming.DATA, 4}, // no message
                {BleFraming.DATA, 4 + BleFraming.LIMIT + 1},
                {BleFraming.DATA, 0},
                {BleFraming.HELLO, 21}, {BleFraming.WELCOME, 4}, {BleFraming.ACK, 5},
                {BleFraming.CLOSE, 1}, {BleFraming.REJECT, 0},
                {6, 0}, {0x80, 4}, {0xFF, 0xFFFFFF},
        };
        for (int[] header : bad) {
            byte[] bytes = new byte[4];
            BleFraming.putInt(bytes, 0, (header[0] << 24) | header[1]);
            BleFraming.Decoder decoder = new BleFraming.Decoder();
            assertThrows(Arrays.toString(header), BleFraming.ProtocolException.class, () -> decoder.feed(bytes));
        }
        assertThrows(IllegalArgumentException.class, () -> BleFraming.data(0, new byte[0]));
        assertThrows(IllegalArgumentException.class, () -> BleFraming.data(0, new byte[BleFraming.LIMIT + 1]));
    }

    @Test public void maxSizeFrameAtEveryMtu() throws Exception {
        byte[] big = new byte[BleFraming.LIMIT];
        new Random(1).nextBytes(big);
        for (int mtu : new int[]{23, 24, 185, 247, 515, 517, 1000}) {
            Pair pair = new Pair(mtu);
            pair.connect();
            pair.c.enqueue(big);
            pair.run();
            assertEquals(1, pair.pGot.size());
            assertArrayEquals(big, pair.pGot.get(0));
            assertTrue(pair.c.drained());
            assertTrue("chunk bound " + mtu, pair.largestChunk <= Math.min(512, mtu - 3));
        }
    }

    @Test public void mtuChangesMidFrame() throws Exception {
        Pair pair = new Pair(23);
        pair.connect();
        byte[] a = new byte[3000], b = new byte[5000];
        new Random(2).nextBytes(a);
        new Random(3).nextBytes(b);
        pair.c.enqueue(a);
        pair.p.enqueue(b);
        int[] mtus = {23, 517, 100, 185, 23, 247};
        for (int i = 0; pair.step(); i++) pair.mtu = mtus[i % mtus.length];
        assertArrayEquals(a, pair.pGot.get(0));
        assertArrayEquals(b, pair.cGot.get(0));
    }

    // ---- ordering ----

    @Test public void orderingUnderConcurrentSends() throws Exception {
        // Senders on several threads post to one owner thread, as the plugin posts to the main looper.
        BleLink c = BleLink.central(TOKEN, true);
        ExecutorService owner = Executors.newSingleThreadExecutor();
        List<Integer> order = new ArrayList<>();
        ExecutorService senders = Executors.newFixedThreadPool(4);
        for (int t = 0; t < 4; t++) {
            final int thread = t;
            senders.execute(() -> {
                for (int i = 0; i < 25; i++) {
                    final int value = thread * 1000 + i;
                    owner.execute(() -> {
                        assertTrue(c.enqueue(new byte[]{(byte) (value >> 8), (byte) value}));
                        order.add(value);
                    });
                }
            });
        }
        senders.shutdown();
        assertTrue(senders.awaitTermination(5, TimeUnit.SECONDS));
        owner.shutdown();
        assertTrue(owner.awaitTermination(5, TimeUnit.SECONDS));
        Pair pair = new Pair(185, c, BleLink.peripheral());
        pair.connect();
        pair.run();
        assertEquals(100, pair.pGot.size());
        for (int i = 0; i < 100; i++) {
            byte[] got = pair.pGot.get(i);
            assertEquals((int) order.get(i), ((got[0] & 0xFF) << 8) | (got[1] & 0xFF));
        }
        // Each sender's own messages are in its own order too.
        for (int t = 0; t < 4; t++) {
            int last = -1;
            for (int v : order) if (v / 1000 == t) { assertTrue(v > last); last = v; }
        }
    }

    // ---- resumption ----

    @Test public void disconnectMidFrameResendsTheSameBytes() throws Exception {
        Pair pair = new Pair(23);
        pair.connect();
        byte[] first = new byte[200], second = new byte[50];
        new Random(4).nextBytes(first);
        new Random(5).nextBytes(second);
        pair.c.enqueue(first);
        pair.c.enqueue(second);
        // Handshake plus a few chunks of the first message, then the radio drops.
        for (int i = 0; i < 6; i++) pair.step();
        assertTrue(pair.p.midRecord());
        assertTrue(pair.pGot.isEmpty());
        List<String> before = new ArrayList<>(pair.cSent);
        pair.drop();
        assertFalse(pair.p.midRecord());
        pair.connect();
        pair.run();
        assertEquals(2, pair.pGot.size());
        assertArrayEquals(first, pair.pGot.get(0));
        assertArrayEquals(second, pair.pGot.get(1));
        // The resent record is the same bytes as the interrupted one: same sequence, same payload.
        String resent = String.join("", pair.cSent.subList(before.size(), pair.cSent.size()));
        assertTrue(resent.contains(toHex(BleFraming.data(0, first))));
    }

    @Test public void lostAcknowledgementIsNotADuplicate() throws Exception {
        Pair pair = new Pair(185);
        pair.connect();
        pair.run();
        pair.c.enqueue("one".getBytes());
        // The peripheral gets the whole message but the radio drops before its ACK returns.
        byte[] chunk = pair.c.nextChunk(182);
        pair.toPeripheral(chunk);
        pair.drop();
        assertEquals(1, pair.pGot.size());
        assertFalse(pair.c.drained());
        pair.connect();
        pair.run();
        assertEquals(1, pair.pGot.size());
        assertTrue(pair.c.drained());
    }

    @Test public void randomDropsDeliverEverythingOnceInOrder() throws Exception {
        int drops = 0, midRecordDrops = 0;
        for (int seed = 0; seed < 40; seed++) {
            Random random = new Random(seed);
            Pair pair = new Pair(23 + random.nextInt(500));
            List<byte[]> toP = new ArrayList<>(), toC = new ArrayList<>();
            for (int i = 0; i < 30; i++) {
                byte[] a = new byte[1 + random.nextInt(i % 7 == 0 ? BleFraming.LIMIT : 300)];
                random.nextBytes(a);
                toP.add(a);
                byte[] b = new byte[1 + random.nextInt(400)];
                random.nextBytes(b);
                toC.add(b);
            }
            int queuedP = 0, queuedC = 0, rounds = 0;
            while (pair.pGot.size() < toP.size() || pair.cGot.size() < toC.size()) {
                assertTrue("stuck at seed " + seed, ++rounds < 200_000);
                if (!pair.up) pair.connect();
                if (queuedP < toP.size() && random.nextInt(3) == 0) assertTrue(pair.c.enqueue(toP.get(queuedP++)));
                if (queuedC < toC.size() && random.nextInt(3) == 0 && pair.p.everReady()) assertTrue(pair.p.enqueue(toC.get(queuedC++)));
                pair.mtu = random.nextInt(10) == 0 ? 23 + random.nextInt(500) : pair.mtu;
                int roll = random.nextInt(60);
                if (roll <= 1 && pair.up) {
                    drops++;
                    if (pair.c.midRecord() || pair.p.midRecord()) midRecordDrops++;
                }
                if (roll == 0) pair.drop();
                else if (roll == 1) pair.dropAfterDelivery();
                else if (!pair.step() && queuedP == toP.size() && queuedC == toC.size() && pair.up && pair.c.drained() && pair.p.drained()) break;
            }
            assertEquals("seed " + seed, toP.size(), pair.pGot.size());
            assertEquals("seed " + seed, toC.size(), pair.cGot.size());
            for (int i = 0; i < toP.size(); i++) assertArrayEquals(toP.get(i), pair.pGot.get(i));
            for (int i = 0; i < toC.size(); i++) assertArrayEquals(toC.get(i), pair.cGot.get(i));
        }
        System.out.printf("random drops: %d, of which mid-record: %d%n", drops, midRecordDrops);
        assertTrue("drops " + drops, drops > 100);
        assertTrue("mid-record drops " + midRecordDrops, midRecordDrops > 20);
    }

    @Test public void closeAfterStoredMessages() throws Exception {
        Pair pair = new Pair(185);
        pair.connect();
        pair.run();
        pair.c.enqueue("last".getBytes());
        pair.c.queueClose();
        assertFalse(pair.c.enqueue("late".getBytes()));
        pair.run();
        assertEquals("last", new String(pair.pGot.get(0)));
        assertTrue(pair.p.peerClosed());
        assertTrue(pair.c.closeProduced());
        // Anything after CLOSE is a protocol error.
        assertThrows(BleFraming.ProtocolException.class, () -> pair.p.receive(BleFraming.data(1, new byte[]{1})));
    }

    @Test public void protocolViolations() throws Exception {
        Pair pair = new Pair(185);
        pair.connect();
        pair.run();
        // A sequence gap, an ACK for something never sent, and handshake records after the handshake.
        assertThrows(BleFraming.ProtocolException.class, () -> pair.p.receive(BleFraming.data(5, new byte[]{1})));
        Pair second = new Pair(185);
        second.connect();
        second.run();
        assertThrows(BleFraming.ProtocolException.class, () -> second.c.receive(BleFraming.ack(1)));
        Pair third = new Pair(185);
        third.connect();
        third.run();
        assertThrows(BleFraming.ProtocolException.class, () -> third.c.receive(BleFraming.welcome(0)));
        // Data before the handshake.
        BleLink c = BleLink.central(TOKEN, false);
        c.connectionStarted();
        assertThrows(BleFraming.ProtocolException.class, () -> c.receive(BleFraming.data(0, new byte[]{1})));
    }

    @Test public void storeIsBounded() {
        BleLink c = BleLink.central(TOKEN, true);
        for (int i = 0; i < BleLink.MAX_FRAMES; i++) assertTrue(c.enqueue(new byte[1]));
        assertFalse(c.enqueue(new byte[1]));
        BleLink d = BleLink.central(TOKEN, true);
        int stored = 0;
        while (d.enqueue(new byte[BleFraming.LIMIT])) stored++;
        assertEquals(BleLink.MAX_BYTES / BleFraming.LIMIT, stored);
        assertFalse(d.enqueue(new byte[0]));
    }

    @Test public void peripheralAdmission() throws Exception {
        BleLink p = BleLink.peripheral();
        byte[] other = TOKEN.clone();
        other[0] ^= 1;
        // Unbound: only a first HELLO (next 0) binds.
        assertEquals(BleFraming.REJECT_MALFORMED, p.check(new BleFraming.Hello(1, TOKEN, 3)));
        p.connectionStarted();
        assertEquals(BleLink.OK, p.admit(new BleFraming.Hello(1, TOKEN, 0)));
        assertTrue(p.ready());
        p.connectionLost();
        // Bound: the same token comes back; another is turned away.
        assertEquals(BleFraming.REJECT_BUSY, p.check(new BleFraming.Hello(1, other, 0)));
        assertEquals(BleLink.OK, p.check(new BleFraming.Hello(1, TOKEN, 0)));
        assertEquals(BleFraming.REJECT_MALFORMED, p.check(new BleFraming.Hello(1, TOKEN, 1)));
        // A link that is not resumable cannot be entered again.
        BleLink q = BleLink.peripheral();
        q.connectionStarted();
        assertEquals(BleLink.OK, q.admit(new BleFraming.Hello(0, TOKEN, 0)));
        q.connectionLost();
        assertEquals(BleFraming.REJECT_BUSY, q.check(new BleFraming.Hello(0, TOKEN, 0)));
    }

    // ---- the door ----

    @Test public void gateGivesTheSlotToTheFirstValidHello() throws Exception {
        BleGate<String> gate = new BleGate<>();
        byte[] hello = BleFraming.hello(1, TOKEN, 0);
        assertTrue(gate.arrived("idle", 0));
        assertNull(gate.offer("slow", Arrays.copyOf(hello, 10), 0));
        assertNotNull(gate.offer("fast", hello, 100));
        // The slow one finishes after the slot was decided: the door still parses it (the caller rejects it).
        assertNotNull(gate.offer("slow", Arrays.copyOfRange(hello, 10, hello.length), 200));
        // A central that only connected is dropped after 3 s; garbage at once.
        assertEquals(List.of("idle"), gate.expired(BleGate.FIRST_RECORD_MS));
        assertThrows(BleFraming.ProtocolException.class, () -> gate.offer("noise", new byte[]{0, 0, 0, 5}, 0));
        assertFalse(gate.waiting("noise"));
        // Too slow to complete.
        assertNull(gate.offer("late", Arrays.copyOf(hello, 4), 0));
        assertThrows(BleFraming.ProtocolException.class, () -> gate.offer("late", Arrays.copyOfRange(hello, 4, hello.length), 3000));
        // Nothing may follow HELLO in the same chunk.
        byte[] extra = Arrays.copyOf(hello, hello.length + 1);
        assertThrows(BleFraming.ProtocolException.class, () -> gate.offer("eager", extra, 0));
        // Another version is told so.
        byte[] v2 = hello.clone();
        v2[4] = 2;
        BleFraming.ProtocolException version = assertThrows(BleFraming.ProtocolException.class, () -> gate.offer("new", v2, 0));
        assertEquals(BleFraming.REJECT_VERSION, version.reason);
        // The doorway is bounded.
        for (int i = 0; i < BleGate.MAX_WAITING; i++) assertTrue(gate.arrived("c" + i, 0));
        assertFalse(gate.arrived("one more", 0));
    }

    // ---- harness: two links joined by a radio that can drop at any point ----

    static final class Pair {
        final BleLink c, p;
        final BleGate<String> gate = new BleGate<>();
        final List<byte[]> pGot = new ArrayList<>(), cGot = new ArrayList<>();
        final List<String> cSent = new ArrayList<>();
        int mtu, largestChunk;
        boolean up, admitted;
        long now;

        Pair(int mtu) { this(mtu, BleLink.central(TOKEN, true), BleLink.peripheral()); }

        Pair(int mtu, BleLink c, BleLink p) {
            this.mtu = mtu;
            this.c = c;
            this.p = p;
        }

        void connect() {
            c.connectionStarted();
            up = true;
            admitted = false;
            gate.arrived("c", now);
        }

        void drop() {
            c.connectionLost();
            if (admitted) p.connectionLost();
            gate.forget("c");
            up = false;
        }

        /** The next central chunk reaches the peripheral, but the connection drops before the write response. */
        void dropAfterDelivery() throws Exception {
            if (!up) return;
            byte[] chunk = c.nextChunk(mtu - 3);
            if (chunk != null) toPeripheral(chunk);
            drop();
        }

        void toPeripheral(byte[] chunk) throws Exception {
            largestChunk = Math.max(largestChunk, chunk.length);
            cSent.add(toHex(chunk));
            if (!admitted) {
                BleFraming.Hello hello = gate.offer("c", chunk, now);
                if (hello == null) return;
                p.connectionStarted();
                assertEquals(BleLink.OK, p.admit(hello));
                admitted = true;
                return;
            }
            pGot.addAll(p.receive(chunk).frames);
        }

        boolean step() throws Exception {
            if (!up) return false;
            now += 10;
            boolean moved = false;
            byte[] x = c.nextChunk(mtu - 3);
            if (x != null) {
                toPeripheral(x);
                c.chunkSent();
                moved = true;
            }
            byte[] y = admitted ? p.nextChunk(mtu - 3) : null;
            if (y != null) {
                largestChunk = Math.max(largestChunk, y.length);
                BleLink.Incoming in = c.receive(y);
                cGot.addAll(in.frames);
                p.chunkSent();
                moved = true;
            }
            return moved;
        }

        void run() throws Exception {
            for (int i = 0; i < 100_000 && step(); i++) {}
        }
    }

    static byte[] counting(int n) {
        byte[] out = new byte[n];
        for (int i = 0; i < n; i++) out[i] = (byte) i;
        return out;
    }

    static byte[] hex(String s) {
        byte[] out = new byte[s.length() / 2];
        for (int i = 0; i < out.length; i++) out[i] = (byte) Integer.parseInt(s.substring(2 * i, 2 * i + 2), 16);
        return out;
    }

    static String toHex(byte[] b) {
        StringBuilder sb = new StringBuilder();
        for (byte x : b) sb.append(String.format("%02x", x));
        return sb.toString();
    }
}
