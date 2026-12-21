package com.cakewallet.cake_nearby;

import android.annotation.SuppressLint;
import android.annotation.TargetApi;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattServer;
import android.bluetooth.BluetoothGattServerCallback;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.BluetoothStatusCodes;
import android.bluetooth.le.AdvertiseCallback;
import android.bluetooth.le.AdvertiseData;
import android.bluetooth.le.AdvertiseSettings;
import android.bluetooth.le.BluetoothLeAdvertiser;
import android.content.Context;
import android.os.Build;
import android.os.ParcelUuid;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Consumer;

/**
 * The side that waits: the responder of a two-device session, or a member a hub links to. It
 * advertises one fresh 128-bit service and nothing else, and only while it waits. Connecting or
 * subscribing reserves nothing ({@link BleGate}); the first central with a valid HELLO becomes
 * the peer and advertising stops. A hub's link may come back after a planned disconnect: the
 * peripheral then advertises the same service again and admits only that hub's token.
 */
@TargetApi(31)
@SuppressLint("MissingPermission") // BleDriver holds the runtime permissions before a session starts.
final class BlePeripheral extends BleSession {
    /** After Dart stops, stored messages and CLOSE may still go out to a connected peer for this long. */
    private static final long LINGER_MS = 3000;
    private static final long TURN_AWAY_GRACE_MS = 200;
    private static final long READVERTISE_MS = 300;
    /** A refused indication is tried again this often, this many times, before the link counts as lost. */
    private static final long INDICATE_RETRY_MS = 50;
    private static final int INDICATE_TRIES = 20;

    private final UUID service = freshService();
    private final UUID inboxUuid = characteristic(service, BleFraming.INBOX_LABEL);
    private final UUID outboxUuid = characteristic(service, BleFraming.OUTBOX_LABEL);
    private final BleLink link = BleLink.peripheral();
    private final BleGate<String> gate = new BleGate<>();
    private final Map<String, Integer> mtus = new HashMap<>();
    private final Set<String> subscribed = new HashSet<>();
    private BluetoothGattServer server;
    private BluetoothLeAdvertiser advertiser;
    private BluetoothGattCharacteristic outbox;
    private BluetoothDevice bound;
    private byte[] pendingChunk;
    private int indicateFailures;
    private boolean sending, advertising, announced, stopping;
    private long awaySince = -1, stopAt;
    private Consumer<String> started;
    private final Runnable readvertise = () -> {
        if (closed || !wantsAdvertising()) return;
        stopAdvertising();
        startAdvertising();
    };
    private final Runnable retryPump = this::pump;

    BlePeripheral(Context context, Events events) { super(context, events); }

    /** Opens the GATT service and starts advertising; {@code done} gets null, or an error code. */
    void start(Consumer<String> done) {
        started = done;
        BluetoothManager manager = context.getSystemService(BluetoothManager.class);
        advertiser = adapter == null ? null : adapter.getBluetoothLeAdvertiser();
        if (manager == null || advertiser == null) {
            finishStart(adapter != null && adapter.isEnabled() ? "bluetooth-unsupported" : "bluetooth-off");
            return;
        }
        server = manager.openGattServer(context, callback);
        if (server == null) {
            finishStart("bluetooth-unavailable");
            return;
        }
        BluetoothGattService gattService = new BluetoothGattService(service, BluetoothGattService.SERVICE_TYPE_PRIMARY);
        // No encryption or authentication on either characteristic: no pairing prompt. The
        // Nearby pairing above gives the end-to-end encryption and the code comparison.
        BluetoothGattCharacteristic inbox = new BluetoothGattCharacteristic(inboxUuid,
                BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE);
        outbox = new BluetoothGattCharacteristic(outboxUuid,
                BluetoothGattCharacteristic.PROPERTY_INDICATE, BluetoothGattCharacteristic.PERMISSION_READ);
        outbox.addDescriptor(new BluetoothGattDescriptor(CCCD,
                BluetoothGattDescriptor.PERMISSION_READ | BluetoothGattDescriptor.PERMISSION_WRITE));
        gattService.addCharacteristic(inbox);
        gattService.addCharacteristic(outbox);
        startCommon();
        if (!server.addService(gattService)) finishStart("bluetooth-unavailable");
    }

    private void finishStart(String error) {
        Consumer<String> done = started;
        started = null;
        if (error != null) close();
        if (done != null) done.accept(error);
    }

    @Override boolean send(int id, byte[] data) {
        if (closed || stopping || !announced || !link.enqueue(data)) return false;
        pump();
        return true;
    }

    @Override void stop() {
        if (closed || stopping) return;
        stopping = true;
        stopAdvertising();
        if (bound != null && link.ready()) {
            stopAt = now() + LINGER_MS;
            finishIfDone();
        } else {
            close();
        }
    }

    @Override void close() {
        if (closed) return;
        closed = true;
        main.removeCallbacks(readvertise);
        main.removeCallbacks(retryPump);
        stopAdvertising();
        if (server != null) {
            if (bound != null) {
                try { server.cancelConnection(bound); } catch (RuntimeException ignored) {}
            }
            try { server.clearServices(); } catch (RuntimeException ignored) {}
            try { server.close(); } catch (RuntimeException ignored) {}
            server = null;
        }
        bound = null;
        gate.clear();
        stopCommon();
        if (started != null) {
            Consumer<String> done = started;
            started = null;
            done.accept("cancelled");
        }
    }

    @Override void tick() {
        long now = now();
        for (String address : gate.expired(now)) turnAway(address, BleFraming.REJECT_MALFORMED);
        if (awaySince >= 0 && now - awaySince >= BleRotation.MEMBER_WAIT_MS) dead();
        else if (stopping && now >= stopAt) close();
    }

    private boolean wantsAdvertising() { return !stopping && bound == null && (!announced || link.resumable()); }

    private boolean isBound(BluetoothDevice device) {
        return bound != null && bound.getAddress().equals(device.getAddress());
    }

    // ---- advertising: the service UUID and nothing else ----

    private final AdvertiseCallback advertiseCallback = new AdvertiseCallback() {
        @Override public void onStartSuccess(AdvertiseSettings settings) {
            post(() -> {
                if (started != null) finishStart(null);
            });
        }

        @Override public void onStartFailure(int code) {
            post(() -> {
                if (code == ADVERTISE_FAILED_ALREADY_STARTED) return;
                advertising = false;
                String error = code == ADVERTISE_FAILED_FEATURE_UNSUPPORTED ? "bluetooth-unsupported" : "bluetooth-unavailable";
                if (started != null) finishStart(error);
                else fail(error);
            });
        }
    };

    private void startAdvertising() {
        if (advertising || closed || advertiser == null || !wantsAdvertising()) return;
        AdvertiseSettings settings = new AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                .setConnectable(true)
                .setTimeout(0)
                .build();
        AdvertiseData data = new AdvertiseData.Builder()
                .addServiceUuid(new ParcelUuid(service))
                .setIncludeDeviceName(false)
                .setIncludeTxPowerLevel(false)
                .build();
        advertising = true;
        try {
            advertiser.startAdvertising(settings, data, advertiseCallback);
        } catch (SecurityException denied) {
            advertising = false;
            fail("bluetooth-permission");
        } catch (RuntimeException error) {
            advertising = false;
            fail("bluetooth-unavailable");
        }
    }

    private void stopAdvertising() {
        if (!advertising) return;
        advertising = false;
        try { advertiser.stopAdvertising(advertiseCallback); } catch (RuntimeException ignored) {}
    }

    // ---- GATT server ----

    private final BluetoothGattServerCallback callback = new BluetoothGattServerCallback() {
        @Override public void onServiceAdded(int status, BluetoothGattService added) {
            post(() -> {
                if (status != BluetoothGatt.GATT_SUCCESS) finishStart("bluetooth-unavailable");
                else startAdvertising();
            });
        }

        @Override public void onConnectionStateChange(BluetoothDevice device, int status, int state) {
            post(() -> {
                String address = device.getAddress();
                if (state == BluetoothProfile.STATE_DISCONNECTED) {
                    gate.forget(address);
                    subscribed.remove(address);
                    mtus.remove(address);
                    if (isBound(device)) boundLost();
                }
                // Legacy connectable advertising may end when any central connects; Android may or
                // may not start it again. While this side waits, start it again explicitly.
                if (wantsAdvertising()) {
                    main.removeCallbacks(readvertise);
                    main.postDelayed(readvertise, READVERTISE_MS);
                }
            });
        }

        @Override public void onMtuChanged(BluetoothDevice device, int mtu) {
            post(() -> mtus.put(device.getAddress(), mtu));
        }

        @Override public void onDescriptorWriteRequest(BluetoothDevice device, int requestId, BluetoothGattDescriptor descriptor,
                boolean prepared, boolean responseNeeded, int offset, byte[] value) {
            byte[] copy = value == null ? null : value.clone();
            post(() -> subscription(device, requestId, descriptor, prepared, responseNeeded, offset, copy));
        }

        @Override public void onDescriptorReadRequest(BluetoothDevice device, int requestId, int offset, BluetoothGattDescriptor descriptor) {
            post(() -> {
                boolean ours = CCCD.equals(descriptor.getUuid()) && offset == 0;
                byte[] value = subscribed.contains(device.getAddress())
                        ? BluetoothGattDescriptor.ENABLE_INDICATION_VALUE : BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE;
                respond(device, requestId, true, ours ? BluetoothGatt.GATT_SUCCESS : BluetoothGatt.GATT_READ_NOT_PERMITTED, ours ? value : null);
            });
        }

        @Override public void onCharacteristicReadRequest(BluetoothDevice device, int requestId, int offset, BluetoothGattCharacteristic c) {
            post(() -> respond(device, requestId, true, BluetoothGatt.GATT_READ_NOT_PERMITTED, null));
        }

        @Override public void onCharacteristicWriteRequest(BluetoothDevice device, int requestId, BluetoothGattCharacteristic c,
                boolean prepared, boolean responseNeeded, int offset, byte[] value) {
            byte[] copy = value == null ? null : value.clone();
            UUID target = c.getUuid();
            post(() -> write(device, requestId, target, prepared, responseNeeded, offset, copy));
        }

        @Override public void onExecuteWrite(BluetoothDevice device, int requestId, boolean execute) {
            // Long writes are not part of the protocol: every chunk fits one ATT write.
            post(() -> respond(device, requestId, true, BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, null));
        }

        @Override public void onNotificationSent(BluetoothDevice device, int status) {
            post(() -> sent(device, status));
        }
    };

    private void respond(BluetoothDevice device, int requestId, boolean needed, int status, byte[] value) {
        if (!needed || server == null) return;
        try { server.sendResponse(device, requestId, status, 0, value); } catch (RuntimeException ignored) {}
    }

    private void subscription(BluetoothDevice device, int requestId, BluetoothGattDescriptor descriptor,
            boolean prepared, boolean responseNeeded, int offset, byte[] value) {
        String address = device.getAddress();
        boolean ours = CCCD.equals(descriptor.getUuid()) && descriptor.getCharacteristic() != null
                && outboxUuid.equals(descriptor.getCharacteristic().getUuid()) && !prepared && offset == 0;
        if (ours && Arrays.equals(value, BluetoothGattDescriptor.ENABLE_INDICATION_VALUE)) {
            if (!isBound(device) && !gate.arrived(address, now())) {
                respond(device, requestId, responseNeeded, BluetoothGatt.GATT_FAILURE, null);
                return;
            }
            subscribed.add(address);
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_SUCCESS, null);
        } else if (ours && Arrays.equals(value, BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE)) {
            subscribed.remove(address);
            gate.forget(address);
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_SUCCESS, null);
            if (isBound(device)) boundLost();
        } else {
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, null);
        }
    }

    private void write(BluetoothDevice device, int requestId, UUID target, boolean prepared, boolean responseNeeded,
            int offset, byte[] value) {
        String address = device.getAddress();
        if (!inboxUuid.equals(target) || prepared || offset != 0 || value == null || value.length == 0) {
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, null);
            if (!isBound(device)) turnAway(address, BleFraming.REJECT_MALFORMED);
            return;
        }
        if (isBound(device) && link.connected()) {
            BleLink.Incoming in;
            try {
                in = link.receive(value);
            } catch (BleFraming.ProtocolException broken) {
                respond(device, requestId, responseNeeded, BluetoothGatt.GATT_FAILURE, null);
                dead();
                return;
            }
            // The write response says the chunk was taken in: the central sends the next one.
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_SUCCESS, null);
            if (!stopping) for (byte[] frame : in.frames) events.post("message", 0, frame);
            if (in.closed) {
                dead();
                return;
            }
            finishIfDone();
            pump();
            return;
        }
        // Not the peer: its first record must be a complete, valid HELLO, and it must listen first.
        if (!subscribed.contains(address)) {
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, null);
            turnAway(address, BleFraming.REJECT_MALFORMED);
            return;
        }
        BleFraming.Hello hello;
        try {
            hello = gate.offer(address, value, now());
        } catch (BleFraming.ProtocolException refused) {
            respond(device, requestId, responseNeeded, BluetoothGatt.GATT_SUCCESS, null);
            turnAway(address, refused.reason);
            return;
        }
        respond(device, requestId, responseNeeded, BluetoothGatt.GATT_SUCCESS, null);
        if (hello != null) admit(device, hello);
    }

    private void admit(BluetoothDevice device, BleFraming.Hello hello) {
        int verdict = stopping ? BleFraming.REJECT_BUSY : link.check(hello);
        if (verdict != BleLink.OK) {
            turnAway(device.getAddress(), verdict);
            return;
        }
        if (bound != null) {
            // The hub came back on a new connection before the old one timed out. The same
            // address means the same connection: cancelling it would end the new one.
            BluetoothDevice old = bound;
            bound = null;
            if (link.connected()) link.connectionLost();
            if (!old.getAddress().equals(device.getAddress())) {
                try { server.cancelConnection(old); } catch (RuntimeException ignored) {}
            }
        }
        bound = device;
        resetSending();
        link.connectionStarted();
        try {
            link.admit(hello);
        } catch (BleFraming.ProtocolException impossible) {
            dead();
            return;
        }
        awaySince = -1;
        main.removeCallbacks(readvertise);
        // Linked: a third phone can no longer find this one.
        stopAdvertising();
        if (!announced) {
            announced = true;
            events.post("connected", 0, null);
        }
        pump();
    }

    private void resetSending() {
        sending = false;
        pendingChunk = null;
        indicateFailures = 0;
        main.removeCallbacks(retryPump);
    }

    /** One indication at a time; the next waits for onNotificationSent. */
    @SuppressWarnings("deprecation")
    private boolean indicate(BluetoothDevice device, byte[] value) {
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                return server.notifyCharacteristicChanged(device, outbox, true, value) == BluetoothStatusCodes.SUCCESS;
            }
            outbox.setValue(value);
            return server.notifyCharacteristicChanged(device, outbox, true);
        } catch (RuntimeException error) {
            return false;
        }
    }

    private void pump() {
        if (closed || bound == null || sending || server == null || !link.connected() || !subscribed.contains(bound.getAddress())) return;
        if (pendingChunk == null) {
            Integer mtu = mtus.get(bound.getAddress());
            pendingChunk = link.nextChunk((mtu == null ? 23 : mtu) - 3);
            if (pendingChunk == null) return;
        }
        main.removeCallbacks(retryPump);
        if (!indicate(bound, pendingChunk)) {
            // The stack may still be busy (with a REJECT to a stranger, for example): the same
            // chunk goes again shortly. Only a refusal that lasts means the connection is gone.
            if (++indicateFailures < INDICATE_TRIES) {
                main.postDelayed(retryPump, INDICATE_RETRY_MS);
                return;
            }
            BluetoothDevice old = bound;
            boundLost();
            try { if (server != null) server.cancelConnection(old); } catch (RuntimeException ignored) {}
            return;
        }
        pendingChunk = null;
        indicateFailures = 0;
        sending = true;
    }

    private void sent(BluetoothDevice device, int status) {
        if (bound == null || !isBound(device) || !sending) return;
        sending = false;
        if (status != BluetoothGatt.GATT_SUCCESS) {
            BluetoothDevice old = bound;
            boundLost();
            try { if (server != null) server.cancelConnection(old); } catch (RuntimeException ignored) {}
            return;
        }
        link.chunkSent();
        if (stopping && link.closeProduced() && !link.inFlight()) {
            close();
            return;
        }
        finishIfDone();
        pump();
    }

    private void finishIfDone() {
        if (stopping && link.ready() && link.drained() && !link.closeProduced()) {
            link.queueClose();
            pump();
        }
    }

    /** The connection to the peer ended. A hub's link waits for the hub to come back. */
    private void boundLost() {
        bound = null;
        resetSending();
        if (link.connected()) link.connectionLost();
        if (stopping) {
            close();
            return;
        }
        if (!link.resumable()) {
            dead();
            return;
        }
        awaySince = now();
        startAdvertising();
    }

    private void dead() {
        boolean report = announced && !stopping;
        close();
        if (report) events.post("disconnected", 0, null);
    }

    /** Tells a central it is not the peer (when it listens) and lets it go shortly after. */
    private void turnAway(String address, int reason) {
        gate.forget(address);
        if (server == null || adapter == null) return;
        BluetoothDevice device = adapter.getRemoteDevice(address);
        // Best effort, and never while the peer's indication is waiting for its confirmation.
        if (subscribed.contains(address) && !sending) {
            indicate(device, BleFraming.reject(reason == 0 ? BleFraming.REJECT_BUSY : reason));
        }
        main.postDelayed(() -> {
            if (closed || server == null || isBound(device)) return;
            subscribed.remove(address);
            try { server.cancelConnection(device); } catch (RuntimeException ignored) {}
        }, TURN_AWAY_GRACE_MS);
    }
}
