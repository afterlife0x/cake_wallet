package com.cakewallet.cake_nearby;

import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import static org.junit.Assert.*;

public class FramedSocketTest {
    private Socket remote;
    private FramedSocket local;

    @Before public void connect() throws Exception {
        try (ServerSocket listener = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
            remote = new Socket(listener.getInetAddress(), listener.getLocalPort());
            remote.setSoTimeout(3000);
            local = new FramedSocket(listener.accept());
        }
    }

    @After public void close() throws Exception {
        local.close();
        remote.close();
    }

    @Test(timeout = 5000) public void fragmentedHeaderAndCoalescedFrames() throws Exception {
        DataOutputStream out = new DataOutputStream(remote.getOutputStream());
        out.writeByte(0);
        out.write(new byte[]{0, 0, 2, 1, 2, 0, 0, 0, 1, 3});
        out.writeInt(8192);
        out.write(new byte[8192]);
        assertArrayEquals(new byte[]{1, 2}, local.read());
        assertArrayEquals(new byte[]{3}, local.read());
        assertEquals(8192, local.read().length);
    }

    @Test(timeout = 5000) public void invalidLengthsAndPartialEof() throws Exception {
        DataOutputStream out = new DataOutputStream(remote.getOutputStream());
        for (int size : new int[]{0, -1, 8193, Integer.MAX_VALUE}) {
            out.writeInt(size);
            assertThrows(IOException.class, local::read);
        }
        out.writeInt(4);
        out.writeByte(0);
        remote.shutdownOutput();
        assertThrows(IOException.class, local::read);
    }

    @Test(timeout = 5000) public void overlappingWritesStayOrdered() throws Exception {
        try (FramedSocket peer = new FramedSocket(remote)) {
            for (int round = 0; round < 40; round++) {
                CompletableFuture<Boolean> one = new CompletableFuture<>(), two = new CompletableFuture<>();
                local.send(new byte[]{1}, one::complete);
                local.send(new byte[]{2}, two::complete);
                assertTrue(one.get());
                assertTrue(two.get());
                assertArrayEquals(new byte[]{1}, peer.read());
                assertArrayEquals(new byte[]{2}, peer.read());
            }
        }
    }

    @Test(timeout = 5000) public void closeUnblocksReadAndCompletesQueuedSends() throws Exception {
        CompletableFuture<Boolean> stopped = CompletableFuture.supplyAsync(() -> {
            try { local.read(); return false; }
            catch (IOException expected) { return true; }
        });
        java.util.List<CompletableFuture<Boolean>> writes = new java.util.ArrayList<>();
        for (int i = 0; i < 128; i++) {
            CompletableFuture<Boolean> sent = new CompletableFuture<>();
            writes.add(sent);
            local.send(new byte[8192], sent::complete);
        }
        local.close();
        assertTrue(stopped.get(2, TimeUnit.SECONDS));
        for (CompletableFuture<Boolean> sent : writes) assertNotNull(sent.get());
        CompletableFuture<Boolean> late = new CompletableFuture<>();
        local.send(new byte[]{1}, late::complete);
        assertFalse(late.get());
    }
}
