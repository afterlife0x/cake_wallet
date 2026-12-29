package com.cakewallet.guardian_transfer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.Parameterized;
import org.junit.runners.Parameterized.Parameter;
import org.junit.runners.Parameterized.Parameters;

/** The checks of test/TransferCheck.swift, on the Java port. */
@RunWith(Parameterized.class)
public class TransferTest {
    @Parameters(name = "format {0}")
    public static Object[] formats() {
        return new Object[] {1, 2};
    }

    /** The format of the shares. Cupcake keeps both. */
    @Parameter
    public int format;

    private final SecureRandom random = new SecureRandom();
    private final long now = System.currentTimeMillis();

    interface Failing {
        void run() throws Exception;
    }

    static void mustReject(Failing action) {
        try {
            action.run();
        } catch (Exception expected) {
            return;
        }
        fail("Accepted invalid transfer");
    }

    static String code(Failing action) {
        try {
            action.run();
        } catch (Transfer.Failure failure) {
            return failure.code;
        } catch (Exception other) {
            return other.getClass().getSimpleName();
        }
        fail("Accepted invalid transfer");
        return null;
    }

    private static Map<String, Object> expected(byte[] other) {
        Map<String, Object> map = new HashMap<>();
        map.put("label", TestShares.label(other));
        map.put("threshold", other[2] & 0xff);
        map.put("total", other[3] & 0xff);
        map.put("indexes", Collections.singletonList(other[1] & 0xff));
        return map;
    }

    @Test
    public void roundTripLikeTransferCheck() throws Exception {
        byte[] share = TestShares.share(format, 1, random);
        byte[] other = TestShares.share(format, 2, random);
        String id = Transfer.setID(share);
        assertEquals(TestShares.ID, id);
        Transfer.validateRecovery(share, expected(other));
        mustReject(() -> Transfer.validateRecovery(other, expected(other)));
        Map<String, Object> wrongSet = expected(other);
        wrongSet.put("label", "another set");
        mustReject(() -> Transfer.validateRecovery(share, wrongSet));

        SoftwareKey guardian = SoftwareKey.generate();
        SoftwareKey replacementPhone = SoftwareKey.generate();
        String offer = Transfer.newOffer(now, random);
        String invitation = Transfer.response(offer, guardian.publicKey);
        String request = Transfer.request(replacementPhone.publicKey, Transfer.Purpose.RECOVERY);

        VaultModel sender = VaultModel.decode("{\"format\":1,\"pending\":{},\"held\":{},\"activeReplyID\":null,\"waitingForDelivery\":null}".getBytes(StandardCharsets.UTF_8));
        mustReject(() -> sender.send(share, invitation, Transfer.newOffer(now, random), now, random));
        mustReject(() -> sender.send(share, invitation, offer, now + VaultModel.LIFETIME, random));
        mustReject(() -> sender.send(share, request, offer, now, random));
        VaultModel.Outgoing sent = sender.send(share, invitation, offer, now, random);
        VaultModel reloadedSender = VaultModel.decode(sender.encode());
        assertEquals(sent.envelope, reloadedSender.envelope(offer, sent.proof, now));
        assertNull(reloadedSender.envelope(offer, "wrong", now));
        assertNull(reloadedSender.envelope(Transfer.newOffer(now, random), sent.proof, now));
        assertNull(reloadedSender.envelope(offer, sent.proof, now + VaultModel.LIFETIME + 1));
        VaultModel.Outgoing retry = reloadedSender.send(share, invitation, offer, now, random);
        assertEquals(sent.envelope, retry.envelope);
        assertEquals(sent.proof, retry.proof);
        assertEquals("duplicate", code(() -> reloadedSender.send(other, invitation, offer, now, random)));
        String otherResponse = Transfer.response(offer, replacementPhone.publicKey);
        assertEquals("duplicate", code(() -> reloadedSender.send(share, otherResponse, offer, now, random)));

        String deposit = sent.envelope;
        byte[] opened = Transfer.open(deposit, guardian, Transfer.Purpose.DEPOSIT, invitation);
        String unrelated = Transfer.response(Transfer.newOffer(now, random), guardian.publicKey);
        mustReject(() -> Transfer.open(deposit, guardian, Transfer.Purpose.DEPOSIT, unrelated));
        String legacy = Transfer.request(guardian.publicKey, Transfer.Purpose.DEPOSIT);
        String oldEnvelope = Transfer.seal(share, legacy, Transfer.Purpose.DEPOSIT);
        assertArrayEquals(share, Transfer.open(oldEnvelope, guardian, Transfer.Purpose.DEPOSIT, null));
        String receipt = Transfer.packet("receipt", Arrays.copyOfRange(opened, 0, 32));
        assertEquals(sent.proof, Transfer.digest(receipt.getBytes(StandardCharsets.UTF_8)));
        assertArrayEquals(share, Arrays.copyOfRange(opened, 32, opened.length));

        String requestID = Transfer.digest(invitation.getBytes(StandardCharsets.UTF_8));
        VaultModel vault = new VaultModel();
        vault.pending.put(requestID, new VaultModel.Pending("a1", now, invitation));
        assertEquals(invitation, vault.activeSetup(now).get("reply"));
        String secondReply = Transfer.response(Transfer.newOffer(now, random), guardian.publicKey);
        String secondID = Transfer.digest(secondReply.getBytes(StandardCharsets.UTF_8));
        vault.pending.put(secondID, new VaultModel.Pending("a2", now, secondReply));
        assertEquals(true, vault.activeSetup(now).get("choose"));
        vault.pending.remove(secondID);
        vault.activeReplyID = requestID;
        vault.waitingForDelivery = false;
        VaultModel resumed = VaultModel.decode(vault.encode());
        assertEquals(false, resumed.activeSetup(now).get("waiting"));
        assertNull(resumed.activeSetup(now + VaultModel.LIFETIME + 1));
        vault.activeReplyID = "";
        assertNull(vault.activeSetup(now));
        vault.accept(id, requestID, "Synthetic", deposit, now);
        assertNotNull(vault.held.get(id).importedAt);
        assertNull(vault.activeSetup(now));
        VaultModel reloaded = VaultModel.decode(vault.encode());
        assertEquals(deposit, reloaded.held.get(id).envelope);
        assertTrue(reloaded.pending.isEmpty());
        VaultModel.Held held = reloaded.held.get(id);
        assertArrayEquals(opened, Transfer.open(held.envelope, guardian, Transfer.Purpose.DEPOSIT, held.request));
        mustReject(() -> reloaded.accept(id, requestID, "Replay", deposit, now));
        reloaded.pending.put("other", new VaultModel.Pending("a3", now, null));
        mustReject(() -> reloaded.accept(id, "other", "Duplicate set", deposit, now));
        assertNotNull(reloaded.pending.get("other"));
        assertEquals("Synthetic", reloaded.held.get(id).name);

        String reply = Transfer.seal(Arrays.copyOfRange(opened, 32, opened.length), request, Transfer.Purpose.RECOVERY);
        mustReject(() -> Transfer.open(reply, guardian, Transfer.Purpose.RECOVERY, null));
        mustReject(() -> Transfer.open(reply, replacementPhone, Transfer.Purpose.DEPOSIT, null));
        byte[] altered = Transfer.parse(reply, "recovery-reply");
        altered[altered.length - 1] ^= 1;
        mustReject(() -> Transfer.open(Transfer.packet("recovery-reply", altered),
                replacementPhone, Transfer.Purpose.RECOVERY, null));
        byte[] badShare = share.clone();
        badShare[badShare.length - 1] ^= 1;
        mustReject(() -> Transfer.setID(badShare));
        assertArrayEquals(share, Transfer.open(reply, replacementPhone, Transfer.Purpose.RECOVERY, null));
    }

    @Test
    public void packetsAreCanonical() throws Exception {
        byte[] data = {1, 2, 3, 4};
        String packet = Transfer.packet("offer", data);
        assertEquals("cake-guardian.1.offer.AQIDBA==", packet);
        assertArrayEquals(data, Transfer.parse(packet, "offer"));
        for (String bad : new String[] {
                "cake-guardian.1.offer.AQIDBA", "cake-guardian.1.offer.AQIDBA= =",
                "cake-guardian.1.offer.AQIDBA==\n", "cake-guardian.1.offer.AQ-DBA==",
                "cake-guardian.1.offer.AQ_DBA==", "Cake-guardian.1.offer.AQIDBA==",
                "cake-guardian.1.offers.AQIDBA==", "cake-guardian.1.offer.AQIDBB==",
        }) {
            assertEquals(bad, "invalid", code(() -> Transfer.parse(bad, "offer")));
        }
        byte[] large = new byte[1640];
        String longest = Transfer.packet("offer", large);
        assertTrue(Transfer.utf8Length(longest) > Transfer.MAX_TEXT);
        assertEquals("invalid", code(() -> Transfer.parse(longest, "offer")));
        assertEquals(Transfer.hex(Transfer.sha256(new byte[0])), Transfer.digest(new byte[0]));
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", Transfer.digest(new byte[0]));
    }

    @Test
    public void offersExpireAfterThirtyDays() throws Exception {
        long day = 86_400_000L;
        String offer = Transfer.newOffer(now, random);
        Transfer.validateOffer(offer, now);
        Transfer.validateOffer(offer, now + 29 * day);
        assertEquals("expired", code(() -> Transfer.validateOffer(offer, now + 30 * day + day)));
        assertEquals("invalid", code(() -> Transfer.validateOffer(offer, now - 2 * day)));
        byte[] bytes = Base64.getDecoder().decode(offer.substring("cake-guardian.1.offer.".length()));
        long issued = ((bytes[0] & 0xffL) << 24) | ((bytes[1] & 0xffL) << 16) | ((bytes[2] & 0xffL) << 8) | (bytes[3] & 0xffL);
        assertEquals(now / day, issued);
        assertEquals("invalid", code(() -> Transfer.validateOffer(Transfer.packet("offer", new byte[35]), now)));
    }

    @Test
    public void responsesCarryAValidKey() throws Exception {
        SoftwareKey key = SoftwareKey.generate();
        String offer = Transfer.newOffer(now, random);
        String reply = Transfer.response(offer, key.publicKey);
        Transfer.Response parsed = Transfer.readResponse(reply);
        assertEquals(offer, parsed.offer);
        assertArrayEquals(key.publicKey, parsed.key);
        byte[] raw = Transfer.parse(reply, "custody-key");
        raw[100] ^= 1;
        String offCurve = Transfer.packet("custody-key", raw);
        assertFalse(Transfer.isResponse(offCurve));
        assertEquals("InvalidKeyException", code(() -> Transfer.readResponse(offCurve)));
        assertArrayEquals(key.publicKey, Transfer.recipient(reply, Transfer.Purpose.DEPOSIT));
        mustReject(() -> Transfer.recipient(reply, Transfer.Purpose.RECOVERY));
    }

    @Test
    public void shareChecks() throws Exception {
        byte[] share = TestShares.share(format, 2, random);
        assertEquals(TestShares.ID, Transfer.setID(share));
        String[] invalid = {
                "[\"cake-ios-3\",\"monero\",\"0123456789ABCDEF0123456789abcdef\",1,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",true,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",-1,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",1.5,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",4294967296,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",\"1\",\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-2\",\"monero\",\"" + TestShares.ID + "\",1,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-1\",\"monero\",\"" + TestShares.ID + "\",1,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",1]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",1,\"" + TestShares.IDENTITY + "\",]",
                "['cake-ios-3','monero','" + TestShares.ID + "',1,'" + TestShares.IDENTITY + "']",
                "{\"a\":1}",
        };
        for (String metadata : invalid) {
            byte[] bad = TestShares.share(format, 1, 3, 5, metadata, random);
            assertEquals(metadata, "invalid", code(() -> Transfer.setID(bad)));
        }
        String[] valid = {
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",4294967295,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",1e3,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-3\",\"monero\",\"" + TestShares.ID + "\",0,\"" + TestShares.IDENTITY + "\"] ",
                "[\"cake-ios-2\",\"zcash-16\",\"" + TestShares.ID + "\",1,\"" + TestShares.IDENTITY + "\"]",
                "[\"cake-ios-1\",\"monero\",\"" + TestShares.ID + "\",1,\"" + new String(new char[95]).replace('\0', '4') + "\"]",
        };
        for (String metadata : valid) {
            assertEquals(metadata, TestShares.ID, Transfer.setID(TestShares.share(format, 1, 3, 5, metadata, random)));
        }
        assertEquals("invalid", code(() -> Transfer.setID(TestShares.share(format, 0, 3, 5, TestShares.metadata(TestShares.ID), random))));
        assertEquals("invalid", code(() -> Transfer.setID(TestShares.share(format, 6, 3, 5, TestShares.metadata(TestShares.ID), random))));
        assertEquals("invalid", code(() -> Transfer.setID(TestShares.share(format, 1, 2, 5, TestShares.metadata(TestShares.ID), random))));
        byte[] truncated = Arrays.copyOf(share, share.length - 1);
        assertEquals("invalid", code(() -> Transfer.setID(truncated)));
        for (int i = 0; i < share.length; i++) {
            byte[] changed = share.clone();
            changed[i] ^= 1;
            assertEquals("byte " + i, "invalid", code(() -> Transfer.setID(changed)));
        }
        byte[] longer = Hpke.concat(Arrays.copyOf(share, share.length - 32), new byte[1],
                Arrays.copyOfRange(share, share.length - 32, share.length));
        assertEquals("invalid", code(() -> Transfer.setID(longer)));
        for (int unknown : new int[] {0, 3, 255}) {
            byte[] other = TestShares.share(unknown, 2, random);
            assertEquals("format " + unknown, "invalid", code(() -> Transfer.setID(other)));
        }
        for (int length = 0; length < share.length; length++) {
            byte[] start = Arrays.copyOf(share, length);
            assertEquals("length " + length, "invalid", code(() -> Transfer.setID(start)));
        }
    }

    @Test
    public void namesTrimLikeFoundation() {
        assertEquals("Ana", Transfer.trimWhitespaceAndNewlines(" \t Ana 　\n\u0085"));
        assertEquals("A b", Transfer.trimWhitespaceAndNewlines(" A b "));
        assertEquals("", Transfer.trimWhitespaceAndNewlines(" \r\n"));
        assertEquals(3, Transfer.characterCount("éab"));
        assertEquals(64, Transfer.characterCount(new String(new char[64]).replace('\0', 'x')));
    }
}
