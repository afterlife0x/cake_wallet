package com.cakewallet.cake_nearby;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import io.flutter.plugin.common.MethodChannel;
import java.io.Closeable;
import java.io.FileDescriptor;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/** One lifetime per start. Only the main looper owns discovery and link state. */
final class LanSession implements Closeable {
    interface Events { void post(String name, int id, byte[] bytes); }

    private static final String TYPE = "_cake-link-v1._tcp";
    private static final ExecutorService IO = Executors.newCachedThreadPool();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final NsdManager nsd;
    private final Events events;
    private final Map<Integer, Socket> sockets = new HashMap<>();
    private final Map<Integer, FramedSocket> links = new HashMap<>();
    private final Map<String, NsdServiceInfo> peers = new LinkedHashMap<>();
    private final ArrayDeque<Integer> waiting = new ArrayDeque<>();
    private boolean closed, browsing, registered, resolving;
    private ServerSocket listener;

    LanSession(Context context, Events events) {
        this.events = events;
        nsd = context.getSystemService(NsdManager.class);
    }

    void start(boolean discover, boolean hub) {
        if (discover) {
            nsd.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, discovery);
            browsing = true;
            if (!hub) seek(0);
        } else {
            IO.execute(() -> {
                try {
                    ServerSocket server = new ServerSocket(0, 1);
                    main.post(() -> advertise(server));
                } catch (IOException | RuntimeException error) { main.post(this::fail); }
            });
        }
    }

    private void advertise(ServerSocket server) {
        if (closed) { dispose(server); return; }
        listener = server;
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceType(TYPE);
        info.setServiceName(UUID.randomUUID().toString());
        info.setPort(server.getLocalPort());
        try {
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, registration);
            registered = true;
        } catch (RuntimeException error) { fail(); return; }
        IO.execute(() -> {
            try {
                Socket socket = server.accept();
                main.post(() -> {
                    if (closed) { dispose(socket); return; }
                    unregister();
                    dispose(server);
                    sockets.put(0, socket);
                    IO.execute(() -> pump(0, socket, null));
                });
            } catch (IOException | RuntimeException error) { main.post(this::fail); }
        });
    }

    private final NsdManager.RegistrationListener registration = new NsdManager.RegistrationListener() {
        public void onServiceRegistered(NsdServiceInfo info) {}
        public void onRegistrationFailed(NsdServiceInfo info, int code) { main.post(LanSession.this::fail); }
        public void onServiceUnregistered(NsdServiceInfo info) {}
        public void onUnregistrationFailed(NsdServiceInfo info, int code) {}
    };

    private final NsdManager.DiscoveryListener discovery = new NsdManager.DiscoveryListener() {
        public void onDiscoveryStarted(String type) {}
        public void onDiscoveryStopped(String type) {}
        public void onStartDiscoveryFailed(String type, int code) { main.post(LanSession.this::fail); }
        public void onStopDiscoveryFailed(String type, int code) {}
        public void onServiceFound(NsdServiceInfo info) {
            main.post(() -> {
                if (closed || peers.size() >= 64) return;
                peers.putIfAbsent(info.getServiceName(), info);
                match();
            });
        }
        public void onServiceLost(NsdServiceInfo info) {
            main.post(() -> peers.remove(info.getServiceName()));
        }
    };

    void seek(int id) {
        if (closed || !browsing || waiting.contains(id) || sockets.containsKey(id)
                || waiting.size() + sockets.size() >= 15) throw new IllegalStateException();
        waiting.add(id);
        match();
    }

    // API 24 supports only one outstanding NSD resolution. Assign the oldest
    // still-open request only after resolution (a seek may have been cancelled).
    @SuppressWarnings("deprecation")
    private void match() {
        if (closed || resolving || waiting.isEmpty() || peers.isEmpty()) return;
        NsdServiceInfo info = peers.values().iterator().next();
        resolving = true;
        try {
            nsd.resolveService(info, new NsdManager.ResolveListener() {
                public void onResolveFailed(NsdServiceInfo service, int code) {
                    main.post(() -> {
                        resolving = false;
                        if (!closed && peers.remove(info.getServiceName(), info) && !waiting.isEmpty()) {
                            events.post("failed", waiting.remove(), null);
                        }
                        match();
                    });
                }
                public void onServiceResolved(NsdServiceInfo service) {
                    main.post(() -> {
                        resolving = false;
                        if (closed || waiting.isEmpty()) return;
                        if (peers.remove(info.getServiceName(), info)) {
                            int id = waiting.remove();
                            if (service.getHost() == null || service.getPort() < 1 || service.getPort() > 65535) {
                                events.post("failed", id, null);
                            } else {
                                Socket socket = new Socket();
                                sockets.put(id, socket);
                                InetSocketAddress target = new InetSocketAddress(service.getHost(), service.getPort());
                                IO.execute(() -> pump(id, socket, target));
                            }
                        }
                        match();
                    });
                }
            });
        } catch (RuntimeException error) { fail(); }
    }

    private void pump(int id, Socket socket, InetSocketAddress address) {
        try {
            if (address != null) socket.connect(address, 10000);
            liveness(socket);
            FramedSocket stream = new FramedSocket(socket);
            main.post(() -> {
                if (sockets.get(id) != socket) { stream.close(); return; }
                links.put(id, stream);
                events.post("connected", id, null);
            });
            while (!socket.isClosed()) {
                byte[] frame = stream.read();
                CountDownLatch delivered = new CountDownLatch(1);
                main.post(() -> {
                    if (links.get(id) == stream) events.post("message", id, frame);
                    delivered.countDown();
                });
                if (!delivered.await(10, TimeUnit.SECONDS)) break;
            }
        } catch (IOException | RuntimeException error) {
            // Unify connect, framing, EOF and local cancellation below.
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        } finally {
            main.post(() -> {
                if (sockets.get(id) != socket) return;
                closeLink(id);
                events.post("disconnected", id, null);
            });
        }
    }

    // Linux values; android.system.OsConstants does not expose them.
    private static final int TCP_KEEPIDLE = 4, TCP_KEEPINTVL = 5, TCP_KEEPCNT = 6;

    // A peer that leaves (out of range, Wi-Fi drop, power off) sends no FIN.
    // Without probes this side would wait for the session's two-minute
    // deadline; with them the read fails in about 11 seconds and the link
    // reports "disconnected". iOS (NearbyLan) sets the same values.
    private static void liveness(Socket socket) {
        try {
            socket.setKeepAlive(true);
            try (ParcelFileDescriptor copy = ParcelFileDescriptor.fromSocket(socket)) {
                FileDescriptor fd = copy.getFileDescriptor();
                Os.setsockoptInt(fd, OsConstants.IPPROTO_TCP, TCP_KEEPIDLE, 5);
                Os.setsockoptInt(fd, OsConstants.IPPROTO_TCP, TCP_KEEPINTVL, 2);
                Os.setsockoptInt(fd, OsConstants.IPPROTO_TCP, TCP_KEEPCNT, 3);
            }
        } catch (IOException | ErrnoException | RuntimeException ignored) {
            // Best effort: the session deadline still bounds the wait.
        }
    }

    void send(int id, byte[] data, MethodChannel.Result result) {
        FramedSocket stream = links.get(id);
        if (stream == null) throw new IllegalStateException();
        stream.send(data, ok -> main.post(() -> {
            if (ok) result.success(null);
            else result.error("send", "Send failed", null);
        }));
    }

    private void fail() {
        if (closed) return;
        close();
        events.post("failed", -1, null);
    }

    private void unregister() {
        if (!registered) return;
        registered = false;
        try { nsd.unregisterService(registration); } catch (RuntimeException ignored) {}
    }

    private static void dispose(Closeable object) {
        if (object != null) IO.execute(() -> {
            try { object.close(); } catch (IOException ignored) {}
        });
    }

    void closeLink(int id) {
        waiting.remove(id);
        Socket socket = sockets.remove(id);
        FramedSocket stream = links.remove(id);
        dispose(stream == null ? socket : stream);
    }

    @Override public void close() {
        if (closed) return;
        closed = true;
        unregister();
        if (browsing) {
            try { nsd.stopServiceDiscovery(discovery); } catch (RuntimeException ignored) {}
        }
        dispose(listener);
        waiting.clear();
        peers.clear();
        for (int id : sockets.keySet().toArray(new Integer[0])) closeLink(id);
    }
}
