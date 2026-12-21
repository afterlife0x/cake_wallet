package com.cakewallet.guardian_transfer;

import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.AlgorithmParameters;
import java.security.GeneralSecurityException;
import java.security.InvalidKeyException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.SecureRandom;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * RFC 9180 HPKE, base mode, for the one ciphersuite the iOS code uses:
 * CryptoKit {@code HPKE.Ciphersuite.P256_SHA256_AES_GCM_256} (Transfer.swift), that is
 * DHKEM(P-256, HKDF-SHA256) 0x0010, HKDF-SHA256 0x0001 and AES-256-GCM 0x0002.
 *
 * <p>Pure Java with no Android imports, so it runs against the RFC test vectors on a plain JDK.
 * The recipient's Diffie-Hellman is behind {@link Recipient}: on Android it runs inside the
 * Keystore and the private key never reaches this class.
 *
 * <p>Secrets derived here (DH output, shared secret, PRKs, AEAD key and nonce) are zeroed after
 * use. Java cannot clear the copy that {@link SecretKeySpec} and the JCA providers keep.
 */
final class Hpke {
    private Hpke() {}

    static final int KEM_ID = 0x0010;
    static final int KDF_ID = 0x0001;
    static final int AEAD_ID = 0x0002;
    static final int N_SECRET = 32;
    static final int N_ENC = 65;
    static final int N_PK = 65;
    static final int N_SK = 32;
    static final int N_K = 32;
    static final int N_N = 12;
    static final int N_H = 32;
    static final int N_T = 16;
    static final int MODE_BASE = 0x00;

    private static final byte[] VERSION = ascii("HPKE-v1");
    private static final byte[] KEM_SUITE = concat(ascii("KEM"), i2osp(KEM_ID, 2));
    private static final byte[] HPKE_SUITE =
            concat(ascii("HPKE"), i2osp(KEM_ID, 2), i2osp(KDF_ID, 2), i2osp(AEAD_ID, 2));
    private static final byte[] EMPTY = new byte[0];

    // P-256 (SEC 2, FIPS 186-4): y^2 = x^3 - 3x + b over GF(p), prime order n, cofactor 1.
    static final BigInteger P =
            new BigInteger("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff", 16);
    static final BigInteger B =
            new BigInteger("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b", 16);
    static final BigInteger N =
            new BigInteger("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551", 16);
    // DER SubjectPublicKeyInfo header for an uncompressed prime256v1 point.
    private static final byte[] SPKI_PREFIX =
            hex("3059301306072a8648ce3d020106082a8648ce3d030107034200");

    /** A recipient key: its public half and its Diffie-Hellman with a peer key. */
    interface Recipient {
        /** X9.63 uncompressed public key (65 bytes), CryptoKit's {@code x963Representation}. */
        byte[] publicKey() throws GeneralSecurityException;

        /** The x-coordinate of skR * peer. */
        byte[] agree(ECPublicKey peer) throws GeneralSecurityException;
    }

    static final class Sealed {
        final byte[] enc;
        final byte[] ciphertext;

        Sealed(byte[] enc, byte[] ciphertext) {
            this.enc = enc;
            this.ciphertext = ciphertext;
        }
    }

    static final class Encapsulation {
        final byte[] sharedSecret;
        final byte[] enc;

        Encapsulation(byte[] sharedSecret, byte[] enc) {
            this.sharedSecret = sharedSecret;
            this.enc = enc;
        }
    }

    /**
     * {@code HPKE.Sender(recipientKey:ciphersuite:info:)} followed by one
     * {@code seal(_:authenticating:)}: a fresh ephemeral key, sequence number 0.
     */
    static Sealed seal(byte[] recipientPublicKey, byte[] info, byte[] aad, byte[] plaintext)
            throws GeneralSecurityException {
        return seal(recipientPublicKey, info, aad, plaintext, generateKeyPair());
    }

    /** As {@link #seal(byte[], byte[], byte[], byte[])} with a given ephemeral key (test vectors). */
    static Sealed seal(byte[] recipientPublicKey, byte[] info, byte[] aad, byte[] plaintext,
            KeyPair ephemeral) throws GeneralSecurityException {
        Encapsulation encapsulation = encap(recipientPublicKey, ephemeral);
        Context context = keySchedule(encapsulation.sharedSecret, info);
        try {
            return new Sealed(encapsulation.enc, context.seal(aad, plaintext));
        } finally {
            zero(encapsulation.sharedSecret);
            context.destroy();
        }
    }

    /**
     * {@code HPKE.Recipient(privateKey:ciphersuite:info:encapsulatedKey:)} followed by one
     * {@code open(_:authenticating:)} at sequence number 0.
     */
    static byte[] open(Recipient recipient, byte[] enc, byte[] info, byte[] aad, byte[] ciphertext)
            throws GeneralSecurityException {
        byte[] sharedSecret = decap(enc, recipient);
        Context context = keySchedule(sharedSecret, info);
        try {
            return context.open(aad, ciphertext);
        } finally {
            zero(sharedSecret);
            context.destroy();
        }
    }

    // DHKEM(P-256, HKDF-SHA256), RFC 9180 section 4.1 -------------------------------------

    static Encapsulation encap(byte[] recipientPublicKey, KeyPair ephemeral)
            throws GeneralSecurityException {
        ECPublicKey pkR = decodePublicKey(recipientPublicKey);
        byte[] enc = encodePublicKey((ECPublicKey) ephemeral.getPublic());
        byte[] dh = dh(ephemeral.getPrivate(), pkR);
        try {
            return new Encapsulation(extractAndExpand(dh, concat(enc, recipientPublicKey)), enc);
        } finally {
            zero(dh);
        }
    }

    static byte[] decap(byte[] enc, Recipient recipient) throws GeneralSecurityException {
        ECPublicKey pkE = decodePublicKey(enc);
        byte[] pkRm = recipient.publicKey();
        decodePublicKey(pkRm);
        byte[] dh = fixedSize(recipient.agree(pkE));
        try {
            return extractAndExpand(dh, concat(enc, pkRm));
        } finally {
            zero(dh);
        }
    }

    private static byte[] extractAndExpand(byte[] dh, byte[] kemContext)
            throws GeneralSecurityException {
        byte[] prk = labeledExtract(KEM_SUITE, EMPTY, "eae_prk", dh);
        try {
            return labeledExpand(KEM_SUITE, prk, "shared_secret", kemContext, N_SECRET);
        } finally {
            zero(prk);
        }
    }

    static KeyPair generateKeyPair() throws GeneralSecurityException {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec("secp256r1"), new SecureRandom());
        return generator.generateKeyPair();
    }

    /** DH(sk, pk) with a software private key: the x-coordinate, 32 bytes. */
    static byte[] dh(PrivateKey privateKey, ECPublicKey peer) throws GeneralSecurityException {
        KeyAgreement agreement = KeyAgreement.getInstance("ECDH");
        agreement.init(privateKey);
        agreement.doPhase(peer, true);
        return fixedSize(agreement.generateSecret());
    }

    /**
     * RFC 9180 section 7.1.3 DeriveKeyPair for P-256, private scalar only (bitmask 0xff).
     * Production keys never use it: it is here to check the KEM against the test vectors.
     */
    static BigInteger deriveScalar(byte[] ikm) throws GeneralSecurityException {
        byte[] prk = labeledExtract(KEM_SUITE, EMPTY, "dkp_prk", ikm);
        try {
            for (int counter = 0; counter <= 255; counter++) {
                byte[] bytes = labeledExpand(KEM_SUITE, prk, "candidate",
                        new byte[] {(byte) counter}, N_SK);
                BigInteger scalar = new BigInteger(1, bytes);
                zero(bytes);
                if (scalar.signum() != 0 && scalar.compareTo(N) < 0) return scalar;
            }
            throw new GeneralSecurityException("DeriveKeyPairError");
        } finally {
            zero(prk);
        }
    }

    // Key schedule, RFC 9180 section 5.1, base mode (psk and psk_id empty) ------------------

    static Context keySchedule(byte[] sharedSecret, byte[] info) throws GeneralSecurityException {
        byte[] pskIdHash = labeledExtract(HPKE_SUITE, EMPTY, "psk_id_hash", EMPTY);
        byte[] infoHash = labeledExtract(HPKE_SUITE, EMPTY, "info_hash", info);
        byte[] keyScheduleContext = concat(new byte[] {(byte) MODE_BASE}, pskIdHash, infoHash);
        byte[] secret = labeledExtract(HPKE_SUITE, sharedSecret, "secret", EMPTY);
        try {
            return new Context(
                    labeledExpand(HPKE_SUITE, secret, "key", keyScheduleContext, N_K),
                    labeledExpand(HPKE_SUITE, secret, "base_nonce", keyScheduleContext, N_N),
                    labeledExpand(HPKE_SUITE, secret, "exp", keyScheduleContext, N_H),
                    keyScheduleContext, secret.clone());
        } finally {
            zero(secret);
        }
    }

    /** An encryption context. Sequence numbers start at 0 and advance on each seal or open. */
    static final class Context {
        final byte[] key;
        final byte[] baseNonce;
        final byte[] exporterSecret;
        final byte[] keyScheduleContext;
        final byte[] secret;
        private long sequence;

        Context(byte[] key, byte[] baseNonce, byte[] exporterSecret, byte[] keyScheduleContext,
                byte[] secret) {
            this.key = key;
            this.baseNonce = baseNonce;
            this.exporterSecret = exporterSecret;
            this.keyScheduleContext = keyScheduleContext;
            this.secret = secret;
        }

        long sequence() {
            return sequence;
        }

        private byte[] nonce() throws GeneralSecurityException {
            if (sequence < 0 || sequence == Long.MAX_VALUE) {
                throw new GeneralSecurityException("MessageLimitReachedError");
            }
            byte[] nonce = baseNonce.clone();
            for (int i = 0; i < 8; i++) nonce[N_N - 1 - i] ^= (byte) (sequence >>> (8 * i));
            return nonce;
        }

        byte[] seal(byte[] aad, byte[] plaintext) throws GeneralSecurityException {
            byte[] result = aead(Cipher.ENCRYPT_MODE, aad, plaintext);
            sequence++;
            return result;
        }

        byte[] open(byte[] aad, byte[] ciphertext) throws GeneralSecurityException {
            if (ciphertext.length < N_T) throw new GeneralSecurityException("OpenError");
            byte[] result = aead(Cipher.DECRYPT_MODE, aad, ciphertext);
            sequence++;
            return result;
        }

        byte[] export(byte[] exporterContext, int length) throws GeneralSecurityException {
            return labeledExpand(HPKE_SUITE, exporterSecret, "sec", exporterContext, length);
        }

        private byte[] aead(int mode, byte[] aad, byte[] input) throws GeneralSecurityException {
            byte[] nonce = nonce();
            try {
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(mode, new SecretKeySpec(key, "AES"),
                        new GCMParameterSpec(N_T * 8, nonce));
                if (aad.length > 0) cipher.updateAAD(aad);
                return cipher.doFinal(input);
            } finally {
                zero(nonce);
            }
        }

        void destroy() {
            zero(key);
            zero(baseNonce);
            zero(exporterSecret);
            zero(secret);
        }
    }

    // Labeled HKDF, RFC 9180 section 4 ---------------------------------------------------

    static byte[] labeledExtract(byte[] suite, byte[] salt, String label, byte[] ikm)
            throws GeneralSecurityException {
        byte[] labeledIkm = concat(VERSION, suite, ascii(label), ikm);
        try {
            return hkdfExtract(salt, labeledIkm);
        } finally {
            zero(labeledIkm);
        }
    }

    static byte[] labeledExpand(byte[] suite, byte[] prk, String label, byte[] info, int length)
            throws GeneralSecurityException {
        if (length < 0 || length > 0xffff) throw new GeneralSecurityException("length");
        return hkdfExpand(prk, concat(i2osp(length, 2), VERSION, suite, ascii(label), info), length);
    }

    /** RFC 5869 HKDF-Extract with HMAC-SHA256. An empty salt is HashLen zero bytes. */
    static byte[] hkdfExtract(byte[] salt, byte[] ikm) throws GeneralSecurityException {
        byte[] key = salt.length == 0 ? new byte[N_H] : salt;
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key, "HmacSHA256"));
        return mac.doFinal(ikm);
    }

    /** RFC 5869 HKDF-Expand with HMAC-SHA256. */
    static byte[] hkdfExpand(byte[] prk, byte[] info, int length) throws GeneralSecurityException {
        if (length > 255 * N_H) throw new GeneralSecurityException("length");
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(prk, "HmacSHA256"));
        byte[] output = new byte[length];
        byte[] block = new byte[0];
        int offset = 0;
        for (int counter = 1; offset < length; counter++) {
            mac.update(block);
            mac.update(info);
            mac.update((byte) counter);
            byte[] next = mac.doFinal();
            zero(block);
            block = next;
            int count = Math.min(block.length, length - offset);
            System.arraycopy(block, 0, output, offset, count);
            offset += count;
        }
        zero(block);
        return output;
    }

    // P-256 encoding --------------------------------------------------------------------

    /**
     * Parses an X9.63 uncompressed point (0x04 || X || Y), checking that it lies on P-256.
     * CryptoKit's {@code PublicKey(x963Representation:)} rejects off-curve points as well.
     */
    static ECPublicKey decodePublicKey(byte[] x963) throws GeneralSecurityException {
        if (x963 == null || x963.length != N_PK || x963[0] != 0x04) {
            throw new InvalidKeyException("Not an uncompressed P-256 point");
        }
        BigInteger x = new BigInteger(1, Arrays.copyOfRange(x963, 1, 33));
        BigInteger y = new BigInteger(1, Arrays.copyOfRange(x963, 33, 65));
        if (!onCurve(x, y)) throw new InvalidKeyException("Point is not on P-256");
        KeyFactory factory = KeyFactory.getInstance("EC");
        return (ECPublicKey) factory.generatePublic(new X509EncodedKeySpec(concat(SPKI_PREFIX, x963)));
    }

    static byte[] encodePublicKey(ECPublicKey key) throws GeneralSecurityException {
        ECPoint point = key.getW();
        if (point == null || ECPoint.POINT_INFINITY.equals(point)) {
            throw new InvalidKeyException("Point at infinity");
        }
        BigInteger x = point.getAffineX();
        BigInteger y = point.getAffineY();
        if (!onCurve(x, y)) throw new InvalidKeyException("Point is not on P-256");
        return concat(new byte[] {0x04}, unsigned(x, 32), unsigned(y, 32));
    }

    static boolean onCurve(BigInteger x, BigInteger y) {
        if (x.signum() < 0 || y.signum() < 0 || x.compareTo(P) >= 0 || y.compareTo(P) >= 0) {
            return false;
        }
        BigInteger left = y.multiply(y).mod(P);
        BigInteger right = x.pow(3).subtract(x.multiply(BigInteger.valueOf(3))).add(B).mod(P);
        return left.equals(right);
    }

    static ECParameterSpec curve() throws GeneralSecurityException {
        AlgorithmParameters parameters = AlgorithmParameters.getInstance("EC");
        parameters.init(new ECGenParameterSpec("secp256r1"));
        return parameters.getParameterSpec(ECParameterSpec.class);
    }

    // Byte helpers ------------------------------------------------------------------------

    /** A DH output as exactly 32 bytes. Providers return it at field size; pad if shorter. */
    static byte[] fixedSize(byte[] secret) throws GeneralSecurityException {
        if (secret == null || secret.length > N_SECRET) {
            if (secret != null) zero(secret);
            throw new GeneralSecurityException("Unexpected ECDH output");
        }
        if (secret.length == N_SECRET) return secret;
        byte[] padded = new byte[N_SECRET];
        System.arraycopy(secret, 0, padded, N_SECRET - secret.length, secret.length);
        zero(secret);
        return padded;
    }

    static byte[] unsigned(BigInteger value, int length) throws GeneralSecurityException {
        byte[] raw = value.toByteArray();
        if (raw.length == length + 1 && raw[0] == 0) return Arrays.copyOfRange(raw, 1, raw.length);
        if (raw.length > length) throw new GeneralSecurityException("Integer too large");
        byte[] out = new byte[length];
        System.arraycopy(raw, 0, out, length - raw.length, raw.length);
        return out;
    }

    static byte[] i2osp(long value, int length) {
        byte[] out = new byte[length];
        // Java masks long shift distances to 6 bits: stop at 8 bytes.
        for (int i = 0; i < Math.min(length, 8); i++) out[length - 1 - i] = (byte) (value >>> (8 * i));
        return out;
    }

    static byte[] concat(byte[]... parts) {
        int size = 0;
        for (byte[] part : parts) size += part.length;
        byte[] out = new byte[size];
        int offset = 0;
        for (byte[] part : parts) {
            System.arraycopy(part, 0, out, offset, part.length);
            offset += part.length;
        }
        return out;
    }

    static byte[] ascii(String text) {
        return text.getBytes(StandardCharsets.US_ASCII);
    }

    static byte[] hex(String text) {
        if (text.length() % 2 != 0) throw new IllegalArgumentException("hex");
        byte[] out = new byte[text.length() / 2];
        for (int i = 0; i < out.length; i++) {
            int high = Character.digit(text.charAt(2 * i), 16);
            int low = Character.digit(text.charAt(2 * i + 1), 16);
            if (high < 0 || low < 0) throw new IllegalArgumentException("hex");
            out[i] = (byte) ((high << 4) | low);
        }
        return out;
    }

    static void zero(byte[] bytes) {
        if (bytes != null) Arrays.fill(bytes, (byte) 0);
    }
}
