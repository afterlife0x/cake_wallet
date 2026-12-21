package com.cakewallet.guardian_transfer;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;

/** Synthetic CakeShare v1 values with the layout Transfer.setID checks. No real wallet data. */
final class TestShares {
    private TestShares() {}

    static final String ID = "0123456789abcdef0123456789abcdef";
    static final String IDENTITY = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90";

    static String metadata(String id) {
        return "[\"cake-ios-3\",\"monero\",\"" + id + "\",3141592,\"" + IDENTITY + "\"]";
    }

    /** [1, index, threshold, total, size] + metadata + 32 secret bytes + checksum. */
    static byte[] share(int index, int threshold, int total, String metadata, SecureRandom random) {
        byte[] fields = metadata.getBytes(StandardCharsets.UTF_8);
        int size = fields.length;
        byte[] share = new byte[size + 70];
        share[0] = 1;
        share[1] = (byte) index;
        share[2] = (byte) threshold;
        share[3] = (byte) total;
        share[4] = (byte) (size >> 8);
        share[5] = (byte) size;
        System.arraycopy(fields, 0, share, 6, size);
        byte[] secret = new byte[32];
        random.nextBytes(secret);
        System.arraycopy(secret, 0, share, 6 + size, 32);
        byte[] checked = new byte[4 + size + 32];
        System.arraycopy(share, 0, checked, 0, 4);
        System.arraycopy(share, 6, checked, 4, size + 32);
        System.arraycopy(Transfer.sha256(checked), 0, share, share.length - 32, 32);
        return share;
    }

    static byte[] share(int index, SecureRandom random) {
        return share(index, 3, 5, metadata(ID), random);
    }
}
