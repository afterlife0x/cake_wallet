package com.cakewallet.cake_nearby;

import java.io.Closeable;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.Socket;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/** TCP stream of non-empty records, each with a four-byte network-order size. */
final class FramedSocket implements Closeable {
    static final int LIMIT = 8192;
    private final Socket socket;
    private final DataInputStream input;
    private final DataOutputStream output;
    private final ThreadPoolExecutor writes = new ThreadPoolExecutor(
            1, 1, 0, TimeUnit.SECONDS, new ArrayBlockingQueue<>(16));

    FramedSocket(Socket socket) throws IOException {
        this.socket = socket;
        socket.setTcpNoDelay(true);
        input = new DataInputStream(socket.getInputStream());
        output = new DataOutputStream(socket.getOutputStream());
    }

    byte[] read() throws IOException {
        int size = input.readInt();
        if (size < 1 || size > LIMIT) throw new IOException("Invalid frame size");
        byte[] frame = new byte[size];
        input.readFully(frame);
        return frame;
    }

    void send(byte[] frame, Consumer<Boolean> complete) {
        if (frame == null || frame.length == 0 || frame.length > LIMIT) {
            complete.accept(false);
            return;
        }
        try {
            writes.execute(() -> {
                try {
                    output.writeInt(frame.length);
                    output.write(frame);
                    output.flush();
                } catch (IOException error) {
                    close();
                    complete.accept(false);
                    return;
                }
                complete.accept(true);
            });
        } catch (RejectedExecutionException error) {
            complete.accept(false);
        }
    }

    @Override public void close() {
        // Closing the socket unblocks I/O. Drain queued callbacks even on cancellation.
        writes.shutdown();
        try { socket.close(); } catch (IOException ignored) {}
    }
}
