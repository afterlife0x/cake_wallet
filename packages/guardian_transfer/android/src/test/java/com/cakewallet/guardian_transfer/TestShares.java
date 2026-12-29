package com.cakewallet.guardian_transfer;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Arrays;

/** Synthetic shares with the layout Transfer.setID checks. No real wallet data. */
final class TestShares {
    private TestShares() {}

    static final String ID = "0123456789abcdef0123456789abcdef";
    static final String IDENTITY = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90";

    static String metadata(String id) {
        return "[\"cake-ios-3\",\"monero\",\"" + id + "\",3141592,\"" + IDENTITY + "\"]";
    }

    /**
     * Format 1: [1, index, threshold, total, size] + metadata + 32 bytes + checksum without size.
     * Format 2: [2, index, threshold, total, 16 bytes, size] + metadata + 97 bytes + checksum.
     */
    static byte[] share(int format, int index, int threshold, int total, String metadata, SecureRandom random) {
        byte[] fields = metadata.getBytes(StandardCharsets.UTF_8);
        int size = fields.length;
        byte[] numbers = {(byte) format, (byte) index, (byte) threshold, (byte) total};
        byte[] backup = new byte[format == 1 ? 0 : 16];
        byte[] length = {(byte) (size >> 8), (byte) size};
        byte[] points = new byte[format == 1 ? 32 : 97];
        random.nextBytes(backup);
        random.nextBytes(points);
        byte[] checksum = Transfer.sha256(format == 1
                ? Hpke.concat(numbers, fields, points)
                : Hpke.concat(numbers, backup, length, fields, points));
        return Hpke.concat(numbers, backup, length, fields, points, checksum);
    }

    static byte[] share(int format, int index, SecureRandom random) {
        return share(format, index, 3, 5, metadata(ID), random);
    }

    static String label(byte[] share) {
        int start = share[0] == 1 ? 6 : 22;
        int end = share.length - (share[0] == 1 ? 64 : 129);
        return new String(Arrays.copyOfRange(share, start, end), StandardCharsets.UTF_8);
    }
}
