package com.cakewallet.guardian_transfer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.security.GeneralSecurityException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.junit.Test;

/**
 * RFC 9180 test vectors for the suite Transfer.swift uses (CryptoKit
 * HPKE.Ciphersuite.P256_SHA256_AES_GCM_256): mode_base, kem_id 0x0010, kdf_id 0x0001,
 * aead_id 0x0002.
 *
 * <p>Resource {@code rfc9180-p256-sha256-aes256gcm-base.json} is that one vector object, copied
 * unchanged from https://raw.githubusercontent.com/cfrg/draft-irtf-cfrg-hpke/master/test-vectors.json
 * (downloaded 20 Dec 2026, SHA-256 61fc662f01996cd06d713dacf5e133167bd309a1f329442d53f1e21a47b3ede6).
 * Set the system property {@code hpke.vectors} to that full file to run against it instead.
 */
public class HpkeVectorsTest {
    private static List<Map<?, ?>> vectors() throws Exception {
        String path = System.getProperty("hpke.vectors");
        byte[] bytes;
        if (path != null) {
            bytes = Files.readAllBytes(Paths.get(path));
        } else {
            try (InputStream in = HpkeVectorsTest.class.getClassLoader()
                    .getResourceAsStream("rfc9180-p256-sha256-aes256gcm-base.json")) {
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
                bytes = out.toByteArray();
            }
        }
        List<Map<?, ?>> selected = new ArrayList<>();
        for (Object item : (List<?>) Json.parse(bytes)) {
            Map<?, ?> vector = (Map<?, ?>) item;
            if (number(vector, "mode") == Hpke.MODE_BASE && number(vector, "kem_id") == Hpke.KEM_ID
                    && number(vector, "kdf_id") == Hpke.KDF_ID
                    && number(vector, "aead_id") == Hpke.AEAD_ID) {
                selected.add(vector);
            }
        }
        if (selected.isEmpty()) fail("No vector for the suite");
        return selected;
    }

    private static int number(Map<?, ?> map, String key) {
        return ((BigDecimal) map.get(key)).intValueExact();
    }

    private static byte[] bytes(Map<?, ?> map, String key) {
        return Hpke.hex((String) map.get(key));
    }

    @Test
    public void baseModeVectors() throws Exception {
        int encryptions = 0, exports = 0;
        for (Map<?, ?> v : vectors()) {
            // DeriveKeyPair and the public keys, checked with our own point arithmetic.
            BigInteger skE = Hpke.deriveScalar(bytes(v, "ikmE"));
            BigInteger skR = Hpke.deriveScalar(bytes(v, "ikmR"));
            assertArrayEquals(bytes(v, "skEm"), Hpke.unsigned(skE, 32));
            assertArrayEquals(bytes(v, "skRm"), Hpke.unsigned(skR, 32));
            assertArrayEquals(bytes(v, "pkEm"), SoftwareKey.publicKeyOf(skE));
            assertArrayEquals(bytes(v, "pkRm"), SoftwareKey.publicKeyOf(skR));

            SoftwareKey ephemeral = SoftwareKey.fromScalar(skE);
            SoftwareKey recipient = SoftwareKey.fromScalar(skR);
            byte[] pkRm = bytes(v, "pkRm");
            byte[] info = bytes(v, "info");

            Hpke.Encapsulation encapsulation = Hpke.encap(pkRm, ephemeral.keyPair());
            assertArrayEquals(bytes(v, "enc"), encapsulation.enc);
            assertArrayEquals(bytes(v, "shared_secret"), encapsulation.sharedSecret);
            assertArrayEquals(bytes(v, "shared_secret"), Hpke.decap(bytes(v, "enc"), recipient));

            Hpke.Context sender = Hpke.keySchedule(encapsulation.sharedSecret, info);
            Hpke.Context receiver = Hpke.keySchedule(Hpke.decap(encapsulation.enc, recipient), info);
            assertArrayEquals(bytes(v, "key_schedule_context"), sender.keyScheduleContext);
            assertArrayEquals(bytes(v, "secret"), sender.secret);
            assertArrayEquals(bytes(v, "key"), sender.key);
            assertArrayEquals(bytes(v, "base_nonce"), sender.baseNonce);
            assertArrayEquals(bytes(v, "exporter_secret"), sender.exporterSecret);

            // The vectors list the encryptions in sequence order 0, 1, 2, ...
            for (Object item : (List<?>) v.get("encryptions")) {
                Map<?, ?> e = (Map<?, ?>) item;
                byte[] nonce = Hpke.hex((String) e.get("nonce"));
                byte[] expectedNonce = sender.baseNonce.clone();
                byte[] seq = Hpke.i2osp(sender.sequence(), Hpke.N_N);
                for (int i = 0; i < Hpke.N_N; i++) expectedNonce[i] ^= seq[i];
                assertArrayEquals(nonce, expectedNonce);
                assertArrayEquals(bytes(e, "ct"), sender.seal(bytes(e, "aad"), bytes(e, "pt")));
                assertArrayEquals(bytes(e, "pt"), receiver.open(bytes(e, "aad"), bytes(e, "ct")));
                encryptions++;
            }
            for (Object item : (List<?>) v.get("exports")) {
                Map<?, ?> e = (Map<?, ?>) item;
                assertArrayEquals(bytes(e, "exported_value"),
                        sender.export(bytes(e, "exporter_context"), number(e, "L")));
                exports++;
            }

            // The single-shot path Transfer.java uses: sequence 0, same ephemeral key.
            Map<?, ?> first = (Map<?, ?>) ((List<?>) v.get("encryptions")).get(0);
            Hpke.Sealed sealed = Hpke.seal(pkRm, info, bytes(first, "aad"), bytes(first, "pt"),
                    ephemeral.keyPair());
            assertArrayEquals(bytes(v, "enc"), sealed.enc);
            assertArrayEquals(bytes(first, "ct"), sealed.ciphertext);
            assertArrayEquals(bytes(first, "pt"),
                    Hpke.open(recipient, sealed.enc, info, bytes(first, "aad"), sealed.ciphertext));

            // Tampering with any input must fail.
            byte[] ct = bytes(first, "ct");
            ct[ct.length - 1] ^= 1;
            mustFail(() -> Hpke.open(recipient, bytes(v, "enc"), info, bytes(first, "aad"), ct));
            byte[] otherInfo = info.clone();
            otherInfo[0] ^= 1;
            mustFail(() -> Hpke.open(recipient, bytes(v, "enc"), otherInfo, bytes(first, "aad"),
                    bytes(first, "ct")));
            mustFail(() -> Hpke.open(recipient, bytes(v, "enc"), info, new byte[] {1},
                    bytes(first, "ct")));
            byte[] badEnc = bytes(v, "enc");
            badEnc[64] ^= 1;
            mustFail(() -> Hpke.open(recipient, badEnc, info, bytes(first, "aad"), bytes(first, "ct")));
        }
        assertEquals(257, encryptions);
        assertEquals(3, exports);
        System.out.println("RFC 9180 base mode P-256/HKDF-SHA256/AES-256-GCM: "
                + encryptions + " encryptions and " + exports + " exports match");
    }

    @Test
    public void rejectsInvalidPoints() throws Exception {
        byte[] valid = SoftwareKey.generate().publicKey;
        byte[] offCurve = valid.clone();
        offCurve[64] ^= 1;
        byte[] compressed = new byte[33];
        compressed[0] = 2;
        byte[] badPrefix = valid.clone();
        badPrefix[0] = 6;
        byte[] tooLarge = valid.clone();
        for (int i = 1; i < 33; i++) tooLarge[i] = (byte) 0xff;
        for (byte[] key : new byte[][] {offCurve, compressed, badPrefix, tooLarge, new byte[65]}) {
            mustFail(() -> Hpke.decodePublicKey(key));
            mustFail(() -> Hpke.seal(key, new byte[0], new byte[0], new byte[] {1}));
        }
        Hpke.decodePublicKey(valid);
    }

    interface Failing {
        void run() throws Exception;
    }

    static void mustFail(Failing action) {
        try {
            action.run();
        } catch (GeneralSecurityException expected) {
            return;
        } catch (Exception other) {
            fail("Unexpected " + other);
        }
        fail("Accepted invalid input");
    }

    @Test
    public void roundTripWithFreshKeys() throws Exception {
        for (int i = 0; i < 16; i++) {
            SoftwareKey recipient = SoftwareKey.generate();
            byte[] info = ("info-" + i).getBytes();
            byte[] message = new byte[i * 37];
            Hpke.Sealed sealed = Hpke.seal(recipient.publicKey, info, new byte[0], message);
            assertEquals(Hpke.N_ENC, sealed.enc.length);
            assertEquals(message.length + Hpke.N_T, sealed.ciphertext.length);
            assertTrue(sealed.enc[0] == 4);
            assertArrayEquals(message, Hpke.open(recipient, sealed.enc, info, new byte[0], sealed.ciphertext));
        }
    }
}
