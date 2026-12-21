package com.cakewallet.cake_nearby;

import android.annotation.SuppressLint;
import android.annotation.TargetApi;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.BluetoothStatusCodes;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanRecord;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.Context;
import android.os.Build;
import android.os.ParcelUuid;
import android.util.SparseArray;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/**
 * The side that finds: the initiator of a two-device session, or the hub. It only scans and
 * connects; it never advertises. Each Dart link is a {@link BleLink}; {@link BleRotation} decides
 * which links hold a connection. The waiting side is found by the shape of its advertisement
 * (one 128-bit service, connectable, no manufacturer or service data) and confirmed by the
 * characteristics derived from that service; anything else is left at once.
 */
@TargetApi(31)
@SuppressLint("MissingPermission") // BleDriver holds the runtime permissions before a session starts.
final class BleCentral extends BleSession {
    static final int MAX_LINKS = 15;
    private static final int MTU = 517;
    private static final long CANDIDATE_BACKOFF_MS = 3000;
    private static final int CANDIDATE_TRIES = 3;
    private static final int MAX_CANDIDATES = 64;
    private static final long FORGET_CANDIDATE_MS = 10000;
    private static final long LINK_RSSI_MS = 1000, AD_RSSI_MS = 250;

    private final boolean hub;
    private final BleRotation rotation = new BleRotation();
    private final Map<Integer, Peer> links = new LinkedHashMap<>();
    private final Map<UUID, Candidate> candidates = new LinkedHashMap<>();
    private final Map<UUID, Integer> members = new HashMap<>();
    private final Set<UUID> rejected = new HashSet<>();
    private BluetoothLeScanner scanner;
    private boolean scanning, stopping;
    private int nextPeerIndex;

    private static final class Candidate {
        final UUID service;
        final int index;
        BluetoothDevice device;
        long lastSeen, lastFailure = Long.MIN_VALUE / 2, lastRssi = Long.MIN_VALUE / 2;
        int failures;
        boolean attempting;
        Candidate(UUID service, int index) {
            this.service = service;
            this.index = index;
        }
    }

    private static final class Peer {
        final int id;
        BleLink link;
        UUID service, inboxUuid, outboxUuid;
        BluetoothDevice device;
        Candidate candidate;
        BluetoothGatt gatt;
        BluetoothGattCharacteristic inbox;
        int mtu = 23, attempt;
        long attemptAt, lastRssi, lastAdRssi = Long.MIN_VALUE / 2;
        boolean physical, writing, rssiPending, closing, announced;
        Peer(int id, BleLink link) {
            this.id = id;
            this.link = link;
        }
    }

    BleCentral(Context context, Events events, boolean hub) {
        super(context, events);
        this.hub = hub;
    }

    /** Starts scanning; the two-device initiator seeks its one link at once. */
    void start() {
        scanner = adapter == null ? null : adapter.getBluetoothLeScanner();
        if (scanner == null) throw new IllegalStateException("bluetooth-off");
        startCommon();
        startScan();
        if (!hub) seek(0);
    }

    void seek(int id) {
        int open = 0;
        for (Peer p : links.values()) if (!p.closing) open++;
        if (closed || stopping || id < 0 || links.containsKey(id) || open >= MAX_LINKS) throw new IllegalStateException();
        links.put(id, new Peer(id, BleLink.central(freshToken(), hub)));
        rotation.seek(id, now());
        plan();
    }

    @Override boolean send(int id, byte[] data) {
        Peer p = links.get(id);
        if (closed || stopping || p == null || p.closing || !p.announced || !p.link.enqueue(data)) return false;
        pump(p);
        plan();
        return true;
    }

    /** Dart closed one link: stored messages are still delivered (bounded by BleRotation.DRAIN_MS), then CLOSE. */
    void closeLink(int id) {
        Peer p = links.get(id);
        if (p == null || p.closing) return;
        p.closing = true;
        if (!p.announced) {
            drop(p);
            return;
        }
        rotation.close(id, now());
        finishIfDone(p);
        plan();
    }

    @Override void stop() {
        if (closed || stopping) return;
        stopping = true;
        for (Peer p : new ArrayList<>(links.values())) {
            if (!p.announced) {
                drop(p);
                continue;
            }
            if (!p.closing) {
                p.closing = true;
                rotation.close(p.id, now());
            }
            finishIfDone(p);
        }
        if (links.isEmpty()) close();
    }

    @Override void close() {
        if (closed) return;
        closed = true;
        stopScan();
        for (Peer p : links.values()) teardownGatt(p);
        links.clear();
        candidates.clear();
        stopCommon();
    }

    @Override void tick() {
        long now = now();
        for (Peer p : links.values()) {
            if (p.physical && !p.writing && !p.rssiPending && now - p.lastRssi >= LINK_RSSI_MS && p.gatt != null) {
                p.lastRssi = now;
                p.rssiPending = p.gatt.readRemoteRssi();
            }
        }
        candidates.values().removeIf(c -> !c.attempting && now - c.lastSeen > FORGET_CANDIDATE_MS);
        plan();
    }

    @Override void onForegroundChanged(boolean foreground) {
        // Unfiltered scanning only while the Nearby screen is in front.
        if (foreground) startScan();
        else stopScan();
    }

    // ---- scheduling ----

    private void plan() {
        if (closed) return;
        long now = now();
        for (Peer p : links.values()) rotation.status(p.id, p.link.pendingOut(), p.link.midRecord());
        for (BleRotation.Action a : rotation.plan(now, freshCandidates(now))) {
            Peer p = links.get(a.id);
            if (p == null) continue;
            switch (a.kind) {
                case CONNECT: attempt(p, now); break;
                case DISCONNECT: endConnection(p, now); break;
                case DEAD: dead(p); break;
                case DROP: drop(p); break;
            }
        }
        if (stopping && links.isEmpty()) close();
    }

    private int freshCandidates(long now) {
        int n = 0;
        for (Candidate c : candidates.values()) if (fresh(c, now)) n++;
        return n;
    }

    private static boolean fresh(Candidate c, long now) {
        return !c.attempting && now - c.lastSeen <= BleRotation.SEEN_MS && now - c.lastFailure >= CANDIDATE_BACKOFF_MS;
    }

    private void attempt(Peer p, long now) {
        if (!p.announced) {
            Candidate c = null;
            for (Candidate x : candidates.values()) if (fresh(x, now)) { c = x; break; }
            if (c == null) {
                rotation.failed(p.id, now, false);
                return;
            }
            c.attempting = true;
            p.candidate = c;
            p.service = c.service;
            p.device = c.device;
            p.inboxUuid = characteristic(c.service, BleFraming.INBOX_LABEL);
            p.outboxUuid = characteristic(c.service, BleFraming.OUTBOX_LABEL);
        }
        if (p.device == null) {
            rotation.failed(p.id, now, false);
            return;
        }
        p.attempt++;
        p.attemptAt = now;
        p.mtu = 23;
        p.physical = p.writing = p.rssiPending = false;
        try {
            p.gatt = p.device.connectGatt(context, false, new Callback(p, p.attempt), BluetoothDevice.TRANSPORT_LE);
        } catch (SecurityException denied) {
            fail("bluetooth-permission");
            return;
        }
        if (p.gatt == null) connectionEnded(p, -1);
    }

    /** A planned end: an evicted link, or an attempt that took too long. */
    private void endConnection(Peer p, long now) {
        boolean attempting = rotation.state(p.id) == BleRotation.State.SEEKING && p.candidate != null;
        teardownGatt(p);
        if (p.link.connected()) p.link.connectionLost();
        if (attempting) candidateFailed(p, now, false);
        rotation.lost(p.id, now);
        if (p.closing && p.link.drained()) drop(p);
    }

    // ---- GATT ----

    private final class Callback extends BluetoothGattCallback {
        final Peer p;
        final int generation;

        Callback(Peer p, int generation) {
            this.p = p;
            this.generation = generation;
        }

        private void on(Runnable action) {
            post(() -> {
                if (p.attempt == generation && links.get(p.id) == p) action.run();
            });
        }

        @Override public void onConnectionStateChange(BluetoothGatt gatt, int status, int state) {
            on(() -> {
                if (state == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    if (!gatt.requestMtu(MTU)) discover(p);
                } else {
                    connectionEnded(p, status);
                }
            });
        }

        @Override public void onMtuChanged(BluetoothGatt gatt, int mtu, int status) {
            on(() -> {
                if (status == BluetoothGatt.GATT_SUCCESS) p.mtu = mtu;
                discover(p);
            });
        }

        @Override public void onServicesDiscovered(BluetoothGatt gatt, int status) {
            on(() -> {
                if (status == BluetoothGatt.GATT_SUCCESS) subscribe(p);
                else connectionEnded(p, status);
            });
        }

        @Override public void onDescriptorWrite(BluetoothGatt gatt, BluetoothGattDescriptor descriptor, int status) {
            on(() -> {
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    connectionEnded(p, status);
                    return;
                }
                p.physical = true;
                p.link.connectionStarted();
                pump(p);
            });
        }

        @Override public void onCharacteristicWrite(BluetoothGatt gatt, BluetoothGattCharacteristic c, int status) {
            on(() -> {
                p.writing = false;
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    connectionEnded(p, status);
                    return;
                }
                p.link.chunkSent();
                rotation.activity(p.id, now());
                if (p.closing && p.link.closeProduced() && !p.link.inFlight()) {
                    drop(p);
                    return;
                }
                finishIfDone(p);
                pump(p);
            });
        }

        // API 33+ passes the value; earlier releases put it in the characteristic, read here on the
        // binder thread before the next indication can replace it. Only one of the two runs.
        @Override public void onCharacteristicChanged(BluetoothGatt gatt, BluetoothGattCharacteristic c, byte[] value) {
            if (Build.VERSION.SDK_INT >= 33 && c.getUuid().equals(p.outboxUuid)) {
                byte[] copy = value.clone();
                on(() -> incoming(p, copy));
            }
        }

        @SuppressWarnings("deprecation")
        @Override public void onCharacteristicChanged(BluetoothGatt gatt, BluetoothGattCharacteristic c) {
            if (Build.VERSION.SDK_INT < 33 && c.getUuid().equals(p.outboxUuid)) {
                byte[] value = c.getValue();
                if (value == null) return;
                byte[] copy = value.clone();
                on(() -> incoming(p, copy));
            }
        }

        @Override public void onReadRemoteRssi(BluetoothGatt gatt, int rssi, int status) {
            on(() -> {
                p.rssiPending = false;
                if (status == BluetoothGatt.GATT_SUCCESS && p.announced) rssi("link", p.id, -1, rssi);
                pump(p);
            });
        }

        // The other phone's services changed (its app stopped, for example): this connection is stale.
        @Override public void onServiceChanged(BluetoothGatt gatt) {
            on(() -> connectionEnded(p, -1));
        }
    }

    private void discover(Peer p) {
        if (p.gatt == null) return;
        p.gatt.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH);
        if (!p.gatt.discoverServices()) connectionEnded(p, -1);
    }

    @SuppressWarnings("deprecation")
    private void subscribe(Peer p) {
        BluetoothGattService s = p.gatt == null ? null : p.gatt.getService(p.service);
        BluetoothGattCharacteristic in = s == null ? null : s.getCharacteristic(p.inboxUuid);
        BluetoothGattCharacteristic out = s == null ? null : s.getCharacteristic(p.outboxUuid);
        BluetoothGattDescriptor cccd = out == null ? null : out.getDescriptor(CCCD);
        if (in == null || cccd == null
                || (in.getProperties() & BluetoothGattCharacteristic.PROPERTY_WRITE) == 0
                || (out.getProperties() & BluetoothGattCharacteristic.PROPERTY_INDICATE) == 0) {
            notOurs(p);
            return;
        }
        p.inbox = in;
        boolean ok = p.gatt.setCharacteristicNotification(out, true);
        if (ok) {
            if (Build.VERSION.SDK_INT >= 33) {
                ok = p.gatt.writeDescriptor(cccd, BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) == BluetoothStatusCodes.SUCCESS;
            } else {
                cccd.setValue(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE);
                ok = p.gatt.writeDescriptor(cccd);
            }
        }
        if (!ok) connectionEnded(p, -1);
    }

    /** One write with response at a time; the next waits for onCharacteristicWrite. */
    @SuppressWarnings("deprecation")
    private void pump(Peer p) {
        if (!p.physical || p.writing || p.rssiPending || p.gatt == null || p.inbox == null) return;
        byte[] chunk = p.link.nextChunk(p.mtu - 3);
        if (chunk == null) return;
        boolean ok;
        if (Build.VERSION.SDK_INT >= 33) {
            ok = p.gatt.writeCharacteristic(p.inbox, chunk, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothStatusCodes.SUCCESS;
        } else {
            p.inbox.setWriteType(BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT);
            p.inbox.setValue(chunk);
            ok = p.gatt.writeCharacteristic(p.inbox);
        }
        if (!ok) {
            connectionEnded(p, -1);
            return;
        }
        p.writing = true;
    }

    private void incoming(Peer p, byte[] chunk) {
        BleLink.Incoming in;
        try {
            in = p.link.receive(chunk);
        } catch (BleFraming.ProtocolException broken) {
            if (p.announced) dead(p);
            else notOurs(p);
            return;
        }
        if (in.rejected != 0) {
            if (p.announced) dead(p);
            else notOurs(p);
            return;
        }
        long now = now();
        if (in.ready) {
            if (!p.announced) {
                p.announced = true;
                candidates.remove(p.service);
                p.candidate = null;
                members.put(p.service, p.id);
                rotation.connected(p.id, now, true);
                events.post("connected", p.id, null);
            } else {
                rotation.connected(p.id, now, false);
            }
        }
        for (byte[] frame : in.frames) {
            if (!p.closing && !stopping) events.post("message", p.id, frame);
        }
        if (in.activity) rotation.activity(p.id, now);
        if (in.closed) {
            // The other side ended the link.
            dead(p);
            return;
        }
        finishIfDone(p);
        pump(p);
    }

    /** A physical connection ended without our asking: an attempt failed or a link dropped. */
    private void connectionEnded(Peer p, int status) {
        long now = now();
        boolean attempting = rotation.state(p.id) == BleRotation.State.CONNECTING;
        boolean quick = now - p.attemptAt < 1000;
        teardownGatt(p);
        if (p.link.connected()) p.link.connectionLost();
        if (attempting) {
            // A refusal at once while several links are up is the radio's connection limit.
            boolean limit = (status == 133 || status == 257) && quick && activeCount() >= 3;
            if (!p.announced) candidateFailed(p, now, false);
            rotation.failed(p.id, now, limit);
            return;
        }
        if (!p.link.resumable()) {
            dead(p);
            return;
        }
        rotation.lost(p.id, now);
        if (p.closing && p.link.drained()) drop(p);
    }

    /** The candidate is not a Nearby peripheral, or turned us away: never tried again this session. */
    private void notOurs(Peer p) {
        if (p.announced) {
            connectionEnded(p, -1);
            return;
        }
        long now = now();
        teardownGatt(p);
        if (p.link.connected()) p.link.connectionLost();
        candidateFailed(p, now, true);
        rotation.failed(p.id, now, false);
    }

    private void candidateFailed(Peer p, long now, boolean never) {
        Candidate c = p.candidate;
        p.candidate = null;
        p.service = null;
        p.device = null;
        // A candidate that got our HELLO may have bound to its token: the next one gets a new token.
        p.link = BleLink.central(freshToken(), hub);
        if (c == null) return;
        c.attempting = false;
        c.failures++;
        c.lastFailure = now;
        if (never || c.failures >= CANDIDATE_TRIES) {
            rejected.add(c.service);
            candidates.remove(c.service);
        }
    }

    /** Dart closed the link: CLOSE goes out once every stored message is acknowledged. */
    private void finishIfDone(Peer p) {
        if (!p.closing || links.get(p.id) != p || !p.link.drained()) return;
        if (p.physical && p.link.ready()) {
            if (!p.link.closeProduced()) {
                p.link.queueClose();
                pump(p);
            }
        } else if (rotation.state(p.id) != BleRotation.State.CONNECTING) {
            drop(p);
        }
    }

    private void dead(Peer p) {
        boolean report = p.announced && !p.closing && !stopping;
        drop(p);
        if (report) events.post("disconnected", p.id, null);
        // The initiator's one link is over: nothing more to scan for.
        if (!hub && links.isEmpty()) close();
    }

    private void drop(Peer p) {
        teardownGatt(p);
        if (p.service != null && p.announced) rejected.add(p.service);
        if (p.candidate != null) p.candidate.attempting = false;
        links.remove(p.id);
        rotation.remove(p.id);
        if (stopping && links.isEmpty()) close();
    }

    private void teardownGatt(Peer p) {
        p.attempt++;
        BluetoothGatt g = p.gatt;
        p.gatt = null;
        p.inbox = null;
        p.physical = p.writing = p.rssiPending = false;
        if (g == null) return;
        try { g.disconnect(); } catch (RuntimeException ignored) {}
        try { g.close(); } catch (RuntimeException ignored) {}
    }

    private int activeCount() {
        int n = 0;
        for (Peer p : links.values()) if (p.gatt != null) n++;
        return n;
    }

    // ---- scanning ----

    private final ScanCallback scanCallback = new ScanCallback() {
        @Override public void onScanResult(int type, ScanResult result) { post(() -> sighting(result)); }

        @Override public void onBatchScanResults(List<ScanResult> results) {
            for (ScanResult r : results) post(() -> sighting(r));
        }

        @Override public void onScanFailed(int code) {
            post(() -> {
                if (code != SCAN_FAILED_ALREADY_STARTED) fail("bluetooth-unavailable");
            });
        }
    };

    private void startScan() {
        if (scanning || closed || !foreground || scanner == null) return;
        ScanSettings settings = new ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
                .setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES)
                .setMatchMode(ScanSettings.MATCH_MODE_AGGRESSIVE)
                .setNumOfMatches(ScanSettings.MATCH_NUM_MAX_ADVERTISEMENT)
                .setReportDelay(0)
                .build();
        try {
            // No filter: the service is new each session, so there is nothing fixed to filter on.
            scanner.startScan(null, settings, scanCallback);
            scanning = true;
        } catch (SecurityException denied) {
            fail("bluetooth-permission");
        } catch (RuntimeException error) {
            fail("bluetooth-unavailable");
        }
    }

    private void stopScan() {
        if (!scanning) return;
        scanning = false;
        try { scanner.stopScan(scanCallback); } catch (RuntimeException ignored) {}
    }

    /** A 16- or 32-bit UUID expanded on the Bluetooth base UUID. */
    static boolean isBase(UUID u) {
        return u.getLeastSignificantBits() == 0x800000805F9B34FBL && (u.getMostSignificantBits() & 0xFFFFFFFFL) == 0x1000L;
    }

    /** One 128-bit service, connectable, no manufacturer or service data: the shape of a Nearby advertisement. */
    static UUID shape(ScanResult r) {
        ScanRecord record = r.getScanRecord();
        if (record == null || !r.isConnectable()) return null;
        List<ParcelUuid> uuids = record.getServiceUuids();
        if (uuids == null || uuids.size() != 1) return null;
        UUID u = uuids.get(0).getUuid();
        if (isBase(u)) return null;
        SparseArray<byte[]> maker = record.getManufacturerSpecificData();
        if (maker != null && maker.size() > 0) return null;
        Map<ParcelUuid, byte[]> data = record.getServiceData();
        if (data != null && !data.isEmpty()) return null;
        return u;
    }

    private void sighting(ScanResult r) {
        UUID u = shape(r);
        if (u == null) return;
        long now = now();
        Integer member = members.get(u);
        if (member != null) {
            Peer p = links.get(member);
            if (p == null) return;
            p.device = r.getDevice();
            rotation.seen(p.id, now);
            if (now - p.lastAdRssi >= AD_RSSI_MS) {
                p.lastAdRssi = now;
                rssi("advertisement", p.id, -1, r.getRssi());
            }
            return;
        }
        if (rejected.contains(u)) return;
        Candidate c = candidates.get(u);
        if (c == null) {
            if (candidates.size() >= MAX_CANDIDATES) return;
            c = new Candidate(u, nextPeerIndex++);
            candidates.put(u, c);
        }
        if (!c.attempting) c.device = r.getDevice();
        c.lastSeen = now;
        if (now - c.lastRssi >= AD_RSSI_MS) {
            c.lastRssi = now;
            rssi("advertisement", -1, c.index, r.getRssi());
        }
        for (Peer p : links.values()) {
            if (!p.announced && !p.closing) {
                plan();
                break;
            }
        }
    }

    /** Telemetry only: advertisement and connection readings are different scales and stay apart. */
    private void rssi(String source, int link, int peer, int value) {
        Map<String, Object> data = new HashMap<>();
        data.put("source", source);
        data.put("rssi", value);
        if (peer >= 0) data.put("peer", peer);
        events.post("rssi", link, data);
    }
}
