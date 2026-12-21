package com.cakewallet.guardian_transfer;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * Port of Vault.swift. On iOS each record holds the Secure Enclave key's encrypted
 * {@code dataRepresentation}; here it holds the alias of the Keystore key instead, and the
 * whole vault is encrypted at rest by {@code VaultStore}. Times are milliseconds since 1970.
 * Pure Java (no Android imports).
 */
final class VaultModel {
    static final long LIFETIME = 30L * 86_400_000L;
    static final int FORMAT = 1;

    static final class Corrupt extends Exception {
        Corrupt() { super("storage"); }
    }

    static final class Pending {
        final String alias;
        final long created;
        final String request;

        Pending(String alias, long created, String request) {
            this.alias = alias;
            this.created = created;
            this.request = request;
        }
    }

    static final class Held {
        final String name;
        final String alias;
        final String envelope;
        final String request;
        final Long importedAt;

        Held(String name, String alias, String envelope, String request, Long importedAt) {
            this.name = name;
            this.alias = alias;
            this.envelope = envelope;
            this.request = request;
            this.importedAt = importedAt;
        }
    }

    static final class Outgoing {
        final long created;
        final String shareDigest;
        final String envelope;
        final String proof;
        final String recipientID;

        Outgoing(long created, String shareDigest, String envelope, String proof, String recipientID) {
            this.created = created;
            this.shareDigest = shareDigest;
            this.envelope = envelope;
            this.proof = proof;
            this.recipientID = recipientID;
        }
    }

    final Map<String, Pending> pending = new LinkedHashMap<>();
    final Map<String, Held> held = new LinkedHashMap<>();
    // Null until the first send, as in Swift.
    Map<String, Outgoing> outgoing;
    // Null denotes no recorded setup. An empty ID is an explicit pause.
    String activeReplyID;
    Boolean waitingForDelivery;

    Map<String, Object> activeSetup(long now) {
        Pending entry;
        if (activeReplyID != null) {
            entry = pending.get(activeReplyID);
        } else {
            List<Pending> candidates = new ArrayList<>();
            for (Pending candidate : pending.values()) {
                if (now - candidate.created <= LIFETIME && candidate.request != null
                        && candidate.request.startsWith(Transfer.PREFIX + "custody-key.")) {
                    candidates.add(candidate);
                }
            }
            if (candidates.size() > 1) {
                Map<String, Object> choose = new HashMap<>();
                choose.put("choose", true);
                return choose;
            }
            entry = candidates.isEmpty() ? null : candidates.get(0);
        }
        if (entry == null || now - entry.created > LIFETIME || entry.request == null
                || !Transfer.isResponse(entry.request)) {
            return null;
        }
        Map<String, Object> result = new HashMap<>();
        result.put("reply", entry.request);
        result.put("waiting", waitingForDelivery == null ? Boolean.TRUE : waitingForDelivery);
        return result;
    }

    Outgoing send(byte[] share, String invitation, String expectedOffer, long now,
            SecureRandom random) throws Transfer.Failure, GeneralSecurityException {
        Transfer.setID(share);
        Transfer.validateOffer(expectedOffer, now);
        if (!Transfer.readResponse(invitation).offer.equals(expectedOffer)) {
            throw Transfer.Failure.invalid();
        }
        String id = Transfer.digest(expectedOffer.getBytes(StandardCharsets.UTF_8));
        String recipientID = Transfer.digest(invitation.getBytes(StandardCharsets.UTF_8));
        String shareDigest = Transfer.digest(share);
        Map<String, Outgoing> records = new LinkedHashMap<>();
        if (outgoing != null) {
            for (Map.Entry<String, Outgoing> entry : outgoing.entrySet()) {
                if (now - entry.getValue().created <= LIFETIME) records.put(entry.getKey(), entry.getValue());
            }
        }
        Outgoing previous = records.get(id);
        if (previous != null) {
            if (!previous.shareDigest.equals(shareDigest)
                    || !Objects.equals(previous.recipientID, recipientID)) {
                throw Transfer.Failure.duplicate();
            }
            return previous;
        }
        if (records.size() >= 2048) throw Transfer.Failure.unavailable();
        byte[] receipt = new byte[32];
        random.nextBytes(receipt);
        byte[] payload = Hpke.concat(receipt, share);
        try {
            String envelope = Transfer.seal(payload, invitation, Transfer.Purpose.DEPOSIT);
            Outgoing record = new Outgoing(now, shareDigest, envelope,
                    Transfer.digest(Transfer.packet("receipt", receipt).getBytes(StandardCharsets.UTF_8)),
                    recipientID);
            records.put(id, record);
            outgoing = records;
            return record;
        } finally {
            Hpke.zero(receipt);
            Hpke.zero(payload);
        }
    }

    String envelope(String offer, String proof, long now) {
        if (outgoing == null) return null;
        Outgoing record = outgoing.get(Transfer.digest(offer.getBytes(StandardCharsets.UTF_8)));
        if (record == null || !record.proof.equals(proof) || now - record.created > LIFETIME) {
            return null;
        }
        return record.envelope;
    }

    void accept(String id, String requestID, String name, String envelope, long now)
            throws Transfer.Failure {
        Pending invitation = pending.get(requestID);
        if (invitation == null) throw Transfer.Failure.invalid();
        if (held.containsKey(id)) throw Transfer.Failure.duplicate();
        held.put(id, new Held(name, invitation.alias, envelope, invitation.request, now));
        pending.remove(requestID);
        if (requestID.equals(activeReplyID)) {
            activeReplyID = "";
            waitingForDelivery = null;
        }
    }

    /** Every Keystore alias the vault refers to. */
    Set<String> aliases() {
        Set<String> aliases = new LinkedHashSet<>();
        for (Pending entry : pending.values()) aliases.add(entry.alias);
        for (Held entry : held.values()) aliases.add(entry.alias);
        return aliases;
    }

    // Serialization ----------------------------------------------------------------------

    byte[] encode() {
        Map<String, Object> root = new LinkedHashMap<>();
        root.put("format", (long) FORMAT);
        Map<String, Object> pendingJson = new LinkedHashMap<>();
        for (Map.Entry<String, Pending> entry : pending.entrySet()) {
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("alias", entry.getValue().alias);
            item.put("created", entry.getValue().created);
            item.put("request", entry.getValue().request);
            pendingJson.put(entry.getKey(), item);
        }
        root.put("pending", pendingJson);
        Map<String, Object> heldJson = new LinkedHashMap<>();
        for (Map.Entry<String, Held> entry : held.entrySet()) {
            Held value = entry.getValue();
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("name", value.name);
            item.put("alias", value.alias);
            item.put("envelope", value.envelope);
            item.put("request", value.request);
            item.put("importedAt", value.importedAt);
            heldJson.put(entry.getKey(), item);
        }
        root.put("held", heldJson);
        if (outgoing != null) {
            Map<String, Object> outgoingJson = new LinkedHashMap<>();
            for (Map.Entry<String, Outgoing> entry : outgoing.entrySet()) {
                Outgoing value = entry.getValue();
                Map<String, Object> item = new LinkedHashMap<>();
                item.put("created", value.created);
                item.put("shareDigest", value.shareDigest);
                item.put("envelope", value.envelope);
                item.put("proof", value.proof);
                item.put("recipientID", value.recipientID);
                outgoingJson.put(entry.getKey(), item);
            }
            root.put("outgoing", outgoingJson);
        }
        root.put("activeReplyID", activeReplyID);
        root.put("waitingForDelivery", waitingForDelivery);
        return Json.encode(root);
    }

    static VaultModel decode(byte[] utf8) throws Corrupt {
        try {
            Map<?, ?> root = map(Json.parse(utf8));
            if (number(root.get("format")) != FORMAT) throw new Corrupt();
            VaultModel vault = new VaultModel();
            for (Map.Entry<?, ?> entry : map(root.get("pending")).entrySet()) {
                Map<?, ?> item = map(entry.getValue());
                vault.pending.put((String) entry.getKey(), new Pending(
                        text(item.get("alias")), number(item.get("created")),
                        optionalText(item.get("request"))));
            }
            for (Map.Entry<?, ?> entry : map(root.get("held")).entrySet()) {
                Map<?, ?> item = map(entry.getValue());
                Object imported = item.get("importedAt");
                vault.held.put((String) entry.getKey(), new Held(
                        text(item.get("name")), text(item.get("alias")), text(item.get("envelope")),
                        optionalText(item.get("request")),
                        imported == Json.NULL ? null : number(imported)));
            }
            Object outgoing = root.get("outgoing");
            if (outgoing != null) {
                vault.outgoing = new LinkedHashMap<>();
                for (Map.Entry<?, ?> entry : map(outgoing).entrySet()) {
                    Map<?, ?> item = map(entry.getValue());
                    vault.outgoing.put((String) entry.getKey(), new Outgoing(
                            number(item.get("created")), text(item.get("shareDigest")),
                            text(item.get("envelope")), text(item.get("proof")),
                            optionalText(item.get("recipientID"))));
                }
            }
            vault.activeReplyID = optionalText(root.get("activeReplyID"));
            Object waiting = root.get("waitingForDelivery");
            if (waiting instanceof Boolean) vault.waitingForDelivery = (Boolean) waiting;
            else if (waiting != Json.NULL) throw new Corrupt();
            return vault;
        } catch (Json.SyntaxError | ClassCastException | ArithmeticException e) {
            throw new Corrupt();
        }
    }

    private static Map<?, ?> map(Object value) throws Corrupt {
        if (!(value instanceof Map)) throw new Corrupt();
        return (Map<?, ?>) value;
    }

    private static String text(Object value) throws Corrupt {
        if (!(value instanceof String)) throw new Corrupt();
        return (String) value;
    }

    private static String optionalText(Object value) throws Corrupt {
        if (value == Json.NULL) return null;
        return text(value);
    }

    private static long number(Object value) throws Corrupt {
        if (!(value instanceof BigDecimal)) throw new Corrupt();
        return ((BigDecimal) value).longValueExact();
    }
}
