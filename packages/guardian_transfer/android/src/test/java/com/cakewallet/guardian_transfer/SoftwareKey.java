package com.cakewallet.guardian_transfer;

import java.math.BigInteger;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.PrivateKey;
import java.security.interfaces.ECPrivateKey;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECPrivateKeySpec;

/**
 * Test-only P-256 recipient with a software private key (the Keystore stands in on Android),
 * and an independent affine double-and-add to check public keys against the RFC vectors.
 */
final class SoftwareKey implements Hpke.Recipient {
    static final BigInteger GX =
            new BigInteger("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296", 16);
    static final BigInteger GY =
            new BigInteger("4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5", 16);

    final PrivateKey privateKey;
    final byte[] publicKey;

    SoftwareKey(PrivateKey privateKey, byte[] publicKey) {
        this.privateKey = privateKey;
        this.publicKey = publicKey;
    }

    static SoftwareKey generate() throws GeneralSecurityException {
        KeyPair pair = Hpke.generateKeyPair();
        return new SoftwareKey(pair.getPrivate(), Hpke.encodePublicKey((ECPublicKey) pair.getPublic()));
    }

    static SoftwareKey fromScalar(BigInteger scalar) throws GeneralSecurityException {
        PrivateKey key = KeyFactory.getInstance("EC")
                .generatePrivate(new ECPrivateKeySpec(scalar, Hpke.curve()));
        return new SoftwareKey(key, publicKeyOf(scalar));
    }

    static SoftwareKey fromHex(String scalarHex) throws GeneralSecurityException {
        return fromScalar(new BigInteger(scalarHex, 16));
    }

    String scalarHex() throws GeneralSecurityException {
        return Transfer.hex(Hpke.unsigned(((ECPrivateKey) privateKey).getS(), 32));
    }

    KeyPair keyPair() throws GeneralSecurityException {
        return new KeyPair(Hpke.decodePublicKey(publicKey), privateKey);
    }

    @Override public byte[] publicKey() {
        return publicKey.clone();
    }

    @Override public byte[] agree(ECPublicKey peer) throws GeneralSecurityException {
        return Hpke.dh(privateKey, peer);
    }

    /** scalar * G, X9.63 uncompressed, computed without the JCA. */
    static byte[] publicKeyOf(BigInteger scalar) throws GeneralSecurityException {
        BigInteger[] result = null;
        BigInteger[] addend = {GX, GY};
        for (int i = 0; i < scalar.bitLength(); i++) {
            if (scalar.testBit(i)) result = add(result, addend);
            addend = add(addend, addend);
        }
        if (result == null) throw new GeneralSecurityException("infinity");
        return Hpke.concat(new byte[] {4}, Hpke.unsigned(result[0], 32), Hpke.unsigned(result[1], 32));
    }

    private static BigInteger[] add(BigInteger[] a, BigInteger[] b) {
        BigInteger p = Hpke.P;
        if (a == null) return b;
        if (b == null) return a;
        BigInteger lambda;
        if (a[0].equals(b[0])) {
            if (a[1].add(b[1]).mod(p).signum() == 0) return null;
            BigInteger three = BigInteger.valueOf(3);
            lambda = a[0].pow(2).multiply(three).subtract(three)
                    .multiply(a[1].shiftLeft(1).modInverse(p)).mod(p);
        } else {
            lambda = b[1].subtract(a[1]).multiply(b[0].subtract(a[0]).modInverse(p)).mod(p);
        }
        BigInteger x = lambda.pow(2).subtract(a[0]).subtract(b[0]).mod(p);
        BigInteger y = lambda.multiply(a[0].subtract(x)).subtract(a[1]).mod(p);
        return new BigInteger[] {x, y};
    }
}
