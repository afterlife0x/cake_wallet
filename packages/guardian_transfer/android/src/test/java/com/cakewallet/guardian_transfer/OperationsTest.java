package com.cakewallet.guardian_transfer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.Parameterized;
import org.junit.runners.Parameterized.Parameter;
import org.junit.runners.Parameterized.Parameters;

/**
 * The plugin methods end to end (Operations) with software stand-ins for the Keystore, the
 * encrypted file and the device authentication. Owner = Cake Wallet, custodian = Cupcake.
 */
@RunWith(Parameterized.class)
public class OperationsTest {
    @Parameters(name = "format {0}")
    public static Object[] formats() {
        return new Object[] {1, 2};
    }

    /** The format of the shares. Cupcake keeps both. */
    @Parameter
    public int format;

    private final SecureRandom random = new SecureRandom();

    static final class FakeKeys implements Operations.Keys {
        final Map<String, SoftwareKey> keys = new LinkedHashMap<>();
        int created;

        @Override public String create() throws GeneralSecurityException {
            String alias = "guardian_transfer.agree.v1.test" + (created++);
            keys.put(alias, SoftwareKey.generate());
            return alias;
        }

        @Override public byte[] publicKey(String alias) throws GeneralSecurityException {
            SoftwareKey key = keys.get(alias);
            if (key == null) throw new GeneralSecurityException("missing key");
            return key.publicKey();
        }

        @Override public Hpke.Recipient recipient(String alias) throws GeneralSecurityException {
            SoftwareKey key = keys.get(alias);
            if (key == null) throw new GeneralSecurityException("missing key");
            return key;
        }

        @Override public void delete(String alias) { keys.remove(alias); }

        @Override public void retainOnly(Set<String> keep) { keys.keySet().retainAll(keep); }
    }

    static final class FakeStore implements Operations.Store {
        byte[] saved;
        boolean failNext;

        @Override public VaultModel load() throws Exception {
            return saved == null ? new VaultModel() : VaultModel.decode(saved);
        }

        @Override public void save(VaultModel vault) throws Exception {
            if (failNext) {
                failNext = false;
                throw new java.io.IOException("disk full");
            }
            saved = vault.encode();
        }
    }

    static final class FakeAuth implements Operations.Authentication {
        int prompts;
        boolean deny;

        @Override public <T> T run(String reason, Operations.Action<T> action) throws Exception {
            prompts++;
            if (deny) throw new IllegalStateException("authentication");
            return action.run();
        }
    }

    static final class Phone {
        final FakeKeys keys = new FakeKeys();
        final FakeStore store = new FakeStore();
        final FakeAuth auth = new FakeAuth();
        long now = System.currentTimeMillis();
        final Operations ops;

        Phone(SecureRandom random) {
            ops = new Operations(keys, store, auth, () -> now, random);
        }

        Object call(String method, Object... pairs) throws Exception {
            Map<String, Object> args = new HashMap<>();
            for (int i = 0; i < pairs.length; i += 2) args.put((String) pairs[i], pairs[i + 1]);
            return ops.run(method, args);
        }
    }

    static String code(TransferTest.Failing action) {
        try {
            action.run();
        } catch (Transfer.Failure failure) {
            return failure.code + (failure.detail == null ? "" : ":" + failure.detail);
        } catch (Exception other) {
            return other.getClass().getSimpleName();
        }
        fail("Expected a failure");
        return null;
    }

    @Test
    public void depositReturnAndForget() throws Exception {
        Phone cake = new Phone(random);
        Phone cupcake = new Phone(random);
        byte[] share = TestShares.share(format, 1, random);

        String offer = (String) cake.call("offer", "text", "");
        assertEquals(offer, cake.call("offer", "text", offer));
        assertEquals(Collections.singletonMap("kind", "offer"), cupcake.call("inspectImport", "text", offer));
        String reply = (String) cupcake.call("answerOffer", "text", offer);
        assertEquals(1, cupcake.keys.keys.size());
        // Answering the same offer again returns the recorded reply and creates no key.
        assertEquals(reply, cupcake.call("answerOffer", "text", offer));
        assertEquals(1, cupcake.keys.keys.size());
        @SuppressWarnings("unchecked")
        Map<String, Object> active = (Map<String, Object>) cupcake.call("activeSetup");
        assertEquals(reply, active.get("reply"));
        assertEquals(false, active.get("waiting"));
        cupcake.call("setupProgress", "text", reply, "waiting", true);
        @SuppressWarnings("unchecked")
        Map<String, Object> waiting = (Map<String, Object>) cupcake.call("activeSetup");
        assertEquals(true, waiting.get("waiting"));

        @SuppressWarnings("unchecked")
        Map<String, Object> sent = (Map<String, Object>) cake.call("send", "text", reply, "offer", offer, "share", share.clone());
        String envelope = (String) sent.get("text");
        assertEquals(envelope, cake.call("outgoing", "text", offer, "proof", sent.get("proof")));
        assertNull(cake.call("outgoing", "text", offer, "proof", "nope"));

        @SuppressWarnings("unchecked")
        Map<String, Object> inspected = (Map<String, Object>) cupcake.call("inspectImport", "text", envelope, "expectedReply", reply);
        assertEquals("deposit", inspected.get("kind"));
        assertEquals("wrongInvitation", code(() -> cupcake.call("inspectImport", "text", envelope, "expectedReply", offer)));
        assertEquals("invalid", code(() -> cupcake.call("accept", "text", envelope, "name", " \n ")));
        String receipt = (String) cupcake.call("accept", "text", envelope, "name", "  Synthetic ");
        assertEquals(sent.get("proof"), cake.call("fingerprint", "text", receipt));
        // The rejected name came after the envelope was opened, as in Swift: two prompts.
        assertEquals(2, cupcake.auth.prompts);
        assertNull(cupcake.call("activeSetup"));
        @SuppressWarnings("unchecked")
        Map<String, Object> list = (Map<String, Object>) cupcake.call("list");
        assertEquals(Collections.singletonMap(TestShares.ID, "Synthetic"), list);
        @SuppressWarnings("unchecked")
        Map<String, Object> dates = (Map<String, Object>) cupcake.call("importDates");
        assertEquals(cupcake.now, dates.get(TestShares.ID));
        assertEquals("alreadyImported", code(() -> cupcake.call("accept", "text", envelope, "name", "Again")));
        @SuppressWarnings("unchecked")
        Map<String, Object> used = (Map<String, Object>) cupcake.call("inspectImport", "text", envelope);
        assertEquals("used", used.get("kind"));
        @SuppressWarnings("unchecked")
        Map<String, Object> usedOffer = (Map<String, Object>) cupcake.call("inspectImport", "text", offer);
        assertEquals(TestShares.ID, usedOffer.get("id"));
        assertEquals(receipt, cupcake.call("receipt", "id", TestShares.ID));

        // A second invitation for the same set on the same Cupcake: sameBackup with the ID.
        String offer2 = (String) cake.call("offer", "text", "");
        String reply2 = (String) cupcake.call("answerOffer", "text", offer2);
        @SuppressWarnings("unchecked")
        Map<String, Object> sent2 = (Map<String, Object>) cake.call("send", "text", reply2, "offer", offer2, "share", TestShares.share(format, 2, random));
        assertEquals("sameBackup:" + TestShares.ID, code(() -> cupcake.call("accept", "text", sent2.get("text"), "name", "Two")));
        // Another phone cannot accept it.
        Phone stranger = new Phone(random);
        assertEquals("wrongDevice", code(() -> stranger.call("accept", "text", sent2.get("text"), "name", "X")));

        // Recovery: the owner's new phone asks, the custodian returns, the owner accepts.
        String request = (String) cake.call("request", "purpose", "recovery");
        assertEquals("invalid", code(() -> cake.call("request")));
        @SuppressWarnings("unchecked")
        List<Map<String, Object>> pendingRecovery = (List<Map<String, Object>>) cake.call("pending", "purpose", "recovery");
        assertEquals(request, pendingRecovery.get(0).get("text"));
        String returned = (String) cupcake.call("return", "id", TestShares.ID, "text", request);
        int keysBefore = cake.keys.keys.size();
        Map<String, Object> existing = new HashMap<>();
        byte[] other = TestShares.share(format, 3, random);
        existing.put("label", TestShares.label(other));
        existing.put("threshold", 3);
        existing.put("total", 5);
        existing.put("indexes", Arrays.asList(1));
        assertEquals("invalid", code(() -> cake.call("accept", "purpose", "recovery", "text", returned, "existing", existing)));
        existing.put("indexes", Arrays.asList(3));
        byte[] recovered = (byte[]) cake.call("accept", "purpose", "recovery", "text", returned, "existing", existing);
        assertArrayEquals(share, recovered);
        assertEquals(keysBefore - 1, cake.keys.keys.size());
        assertEquals("wrongDevice", code(() -> cake.call("accept", "purpose", "recovery", "text", returned)));

        // Denied authentication changes nothing; forget then drops the record and its key.
        cupcake.auth.deny = true;
        assertEquals("IllegalStateException", code(() -> cupcake.call("forget", "id", TestShares.ID)));
        cupcake.auth.deny = false;
        int custodyKeys = cupcake.keys.keys.size();
        assertNull(cupcake.call("forget", "id", TestShares.ID));
        assertEquals(custodyKeys - 1, cupcake.keys.keys.size());
        assertTrue(((Map<?, ?>) cupcake.call("list")).isEmpty());
        assertEquals("invalid", code(() -> cupcake.call("receipt", "id", TestShares.ID)));
    }

    @Test
    public void expiryAndRollback() throws Exception {
        Phone cake = new Phone(random);
        Phone cupcake = new Phone(random);
        String offer = (String) cake.call("offer", "text", "");
        String reply = (String) cupcake.call("answerOffer", "text", offer);
        @SuppressWarnings("unchecked")
        Map<String, Object> sent = (Map<String, Object>) cake.call("send", "text", reply, "offer", offer, "share", TestShares.share(format, 1, random));
        cupcake.now += VaultModel.LIFETIME + 1;
        assertEquals("expired", code(() -> cupcake.call("inspectImport", "text", sent.get("text"))));
        assertEquals("expired", code(() -> cupcake.call("accept", "text", sent.get("text"), "name", "Late")));
        @SuppressWarnings("unchecked")
        List<Map<String, Object>> pending = (List<Map<String, Object>>) cupcake.call("pending");
        assertEquals(true, pending.get(0).get("expired"));
        // A new request drops the expired record and, after the save, its key.
        cupcake.call("request", "purpose", "recovery");
        assertEquals(1, cupcake.keys.keys.size());
        assertFalse(cupcake.keys.keys.containsKey("guardian_transfer.agree.v1.test0"));

        // A failed save must not leave an unreachable key behind.
        cupcake.store.failNext = true;
        int before = cupcake.keys.keys.size();
        assertEquals("IOException", code(() -> cupcake.call("request", "purpose", "recovery")));
        assertEquals(before, cupcake.keys.keys.size());
        assertEquals("invalid", code(() -> cupcake.call("accept", "purpose", "nonsense", "text", "x")));
        assertEquals("invalid", code(() -> cupcake.call("fingerprint", "text", new String(new char[2201]).replace('\0', 'a'))));
    }
}
