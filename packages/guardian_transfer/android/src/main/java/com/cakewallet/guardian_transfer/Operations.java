package com.cakewallet.guardian_transfer;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Port of {@code GuardianTransferPlugin.run} (GuardianTransferPlugin.swift): the vault methods,
 * with the same checks, order and error codes. Pure Java: the Keystore, the encrypted file and
 * the device authentication are behind the three interfaces, so the logic runs on a plain JDK.
 */
final class Operations {
    /** Hardware recipient keys, addressed by alias (the Secure Enclave keys on iOS). */
    interface Keys {
        /** Creates a P-256 key agreement key that needs user authentication; returns its alias. */
        String create() throws Exception;

        byte[] publicKey(String alias) throws GeneralSecurityException;

        /** The key's Diffie-Hellman. Using it may need the user's authentication. */
        Hpke.Recipient recipient(String alias) throws GeneralSecurityException;

        void delete(String alias);

        /** Deletes every key of this plugin that is not in {@code keep}. */
        void retainOnly(Set<String> keep);
    }

    interface Store {
        VaultModel load() throws Exception;

        void save(VaultModel vault) throws Exception;
    }

    interface Action<T> {
        T run() throws Exception;
    }

    /** Runs a private key operation with the user's authentication (session or prompt). */
    interface Authentication {
        <T> T run(String reason, Action<T> action) throws Exception;
    }

    interface Clock {
        long now();
    }

    private final Keys keys;
    private final Store store;
    private final Authentication authentication;
    private final Clock clock;
    private final SecureRandom random;

    Operations(Keys keys, Store store, Authentication authentication, Clock clock, SecureRandom random) {
        this.keys = keys;
        this.store = store;
        this.authentication = authentication;
        this.clock = clock;
        this.random = random;
    }

    static boolean handles(String method) {
        switch (method) {
            case "fingerprint": case "inspectImport": case "activeSetup": case "setupProgress":
            case "importDates": case "pending": case "offer": case "answerOffer": case "request":
            case "outgoing": case "send": case "accept": case "list": case "return":
            case "receipt": case "forget":
                return true;
            default:
                return false;
        }
    }

    private static String string(Map<String, Object> args, String key) throws Transfer.Failure {
        Object value = args.get(key);
        if (!(value instanceof String) || Transfer.utf8Length((String) value) > Transfer.MAX_TEXT) {
            throw Transfer.Failure.invalid();
        }
        return (String) value;
    }

    // Swift's data.prefix(32): shorter data gives a shorter ID, which matches no record.
    private static String hexPrefix(byte[] data) {
        return Transfer.hex(Arrays.copyOfRange(data, 0, Math.min(32, data.length)));
    }

    private static String digest(String text) {
        return Transfer.digest(text.getBytes(StandardCharsets.UTF_8));
    }

    /** Saves, then drops the Keystore keys of removed records and of any interrupted creation. */
    private void save(VaultModel vault) throws Exception {
        store.save(vault);
        keys.retainOnly(vault.aliases());
    }

    Object run(String method, Map<String, Object> args) throws Exception {
        Object rawText = args.get("text");
        String text = rawText instanceof String ? (String) rawText : "";
        if (Transfer.utf8Length(text) > Transfer.MAX_TEXT) throw Transfer.Failure.invalid();
        if ("fingerprint".equals(method)) return digest(text);
        long now = clock.now();
        VaultModel vault = store.load();
        Transfer.Purpose purpose = Transfer.Purpose.from(args.get("purpose"));
        switch (method) {
            case "inspectImport": {
                if (text.startsWith(Transfer.PREFIX + "offer.")) {
                    for (Map.Entry<String, VaultModel.Held> item : vault.held.entrySet()) {
                        String request = item.getValue().request;
                        if (request != null && offerOf(request, text)) return used(item.getKey());
                    }
                    Transfer.validateOffer(text, now);
                    Map<String, Object> result = new HashMap<>();
                    result.put("kind", "offer");
                    return result;
                }
                byte[] envelope = Transfer.parse(text, "deposit-reply");
                if (envelope.length < 215 || envelope.length > 1390) throw Transfer.Failure.invalid();
                String recipientID = hexPrefix(envelope);
                Object expected = args.get("expectedReply");
                if (expected instanceof String && !digest((String) expected).equals(recipientID)) {
                    throw Transfer.Failure.wrongInvitation();
                }
                for (Map.Entry<String, VaultModel.Held> item : vault.held.entrySet()) {
                    if (item.getValue().envelope.equals(text)) return used(item.getKey());
                }
                VaultModel.Pending entry = vault.pending.get(recipientID);
                if (entry == null) throw Transfer.Failure.wrongDevice();
                if (now - entry.created > VaultModel.LIFETIME) throw Transfer.Failure.expired();
                Map<String, Object> result = new HashMap<>();
                result.put("kind", "deposit");
                result.put("expires", entry.created + VaultModel.LIFETIME);
                return result;
            }
            case "activeSetup":
                return vault.activeSetup(now);
            case "setupProgress": {
                String id = digest(text);
                VaultModel.Pending entry = vault.pending.get(id);
                if (entry == null || !text.equals(entry.request)) return null;
                if (Boolean.TRUE.equals(args.get("pause"))) {
                    if (!(id.equals(vault.activeReplyID) || vault.activeReplyID == null)) return null;
                    vault.activeReplyID = "";
                } else {
                    vault.activeReplyID = id;
                    Object waiting = args.get("waiting");
                    vault.waitingForDelivery = waiting instanceof Boolean ? (Boolean) waiting : Boolean.TRUE;
                }
                save(vault);
                return null;
            }
            case "importDates": {
                Map<String, Object> dates = new HashMap<>();
                for (Map.Entry<String, VaultModel.Held> item : vault.held.entrySet()) {
                    if (item.getValue().importedAt != null) dates.put(item.getKey(), item.getValue().importedAt);
                }
                return dates;
            }
            case "pending": {
                long cutoff = now - VaultModel.LIFETIME;
                List<Map.Entry<String, VaultModel.Pending>> entries = new ArrayList<>();
                for (Map.Entry<String, VaultModel.Pending> entry : vault.pending.entrySet()) {
                    if (purpose == Transfer.Purpose.DEPOSIT || entry.getValue().created >= cutoff) {
                        entries.add(entry);
                    }
                }
                entries.sort((a, b) -> Long.compare(b.getValue().created, a.getValue().created));
                List<Object> result = new ArrayList<>();
                for (Map.Entry<String, VaultModel.Pending> entry : entries) {
                    String request = entry.getValue().request;
                    if (request == null) continue;
                    if (purpose == Transfer.Purpose.DEPOSIT) {
                        if (!Transfer.isResponse(request)) continue;
                    } else {
                        try {
                            Transfer.parse(request, purpose.raw);
                        } catch (Transfer.Failure e) {
                            continue;
                        }
                    }
                    long created = entry.getValue().created;
                    Map<String, Object> item = new HashMap<>();
                    item.put("id", entry.getKey());
                    item.put("text", request);
                    item.put("expired", created < cutoff);
                    item.put("created", created);
                    item.put("expires", created + VaultModel.LIFETIME);
                    result.add(item);
                }
                return result;
            }
            case "offer":
                if (!text.isEmpty()) {
                    try {
                        Transfer.validateOffer(text, now);
                        return text;
                    } catch (Transfer.Failure ignored) {
                        // A fresh offer replaces an invalid or expired one.
                    }
                }
                return Transfer.newOffer(now, random);
            case "answerOffer":
            case "request":
                return answer(vault, method, text, purpose, now);
            case "outgoing":
                return vault.envelope(text, string(args, "proof"), now);
            case "send": {
                Object share = args.get("share");
                if (!(share instanceof byte[])) throw Transfer.Failure.invalid();
                try {
                    VaultModel.Outgoing sent =
                            vault.send((byte[]) share, text, string(args, "offer"), now, random);
                    save(vault);
                    Map<String, Object> result = new HashMap<>();
                    result.put("text", sent.envelope);
                    result.put("proof", sent.proof);
                    return result;
                } finally {
                    Hpke.zero((byte[]) share);
                }
            }
            case "accept":
                return accept(vault, args, text, purpose, now);
            case "list": {
                Map<String, Object> names = new HashMap<>();
                for (Map.Entry<String, VaultModel.Held> item : vault.held.entrySet()) {
                    names.put(item.getKey(), item.getValue().name);
                }
                return names;
            }
            case "return":
            case "receipt":
            case "forget": {
                String id = string(args, "id");
                VaultModel.Held held = vault.held.get(id);
                if (held == null) throw Transfer.Failure.invalid();
                byte[] payload = authentication.run("Access Offline Guardians", () -> Transfer.open(
                        held.envelope, keys.recipient(held.alias), Transfer.Purpose.DEPOSIT, held.request));
                try {
                    if ("forget".equals(method)) {
                        // Removing the record and then its key discards the Guardian.
                        vault.held.remove(id);
                        save(vault);
                        return null;
                    }
                    if ("receipt".equals(method)) {
                        return Transfer.packet("receipt", Arrays.copyOfRange(payload, 0, 32));
                    }
                    byte[] share = Arrays.copyOfRange(payload, 32, payload.length);
                    try {
                        return Transfer.seal(share, text, Transfer.Purpose.RECOVERY);
                    } finally {
                        Hpke.zero(share);
                    }
                } finally {
                    Hpke.zero(payload);
                }
            }
            default:
                throw Transfer.Failure.invalid();
        }
    }

    private static boolean offerOf(String request, String offer) {
        try {
            return Transfer.readResponse(request).offer.equals(offer);
        } catch (Transfer.Failure | GeneralSecurityException e) {
            return false;
        }
    }

    private static Map<String, Object> used(String id) {
        Map<String, Object> result = new HashMap<>();
        result.put("kind", "used");
        result.put("id", id);
        return result;
    }

    private Object answer(VaultModel vault, String method, String text, Transfer.Purpose purpose,
            long now) throws Exception {
        // Dropping an expired record discards its key for good (after the next save).
        long cutoff = now - VaultModel.LIFETIME;
        vault.pending.values().removeIf(entry -> entry.created < cutoff);
        boolean answering = "answerOffer".equals(method);
        if (answering) {
            Transfer.validateOffer(text, now);
            Set<String> recorded = new LinkedHashSet<>();
            for (VaultModel.Pending entry : vault.pending.values()) if (entry.request != null) recorded.add(entry.request);
            for (VaultModel.Held entry : vault.held.values()) if (entry.request != null) recorded.add(entry.request);
            for (String existing : recorded) {
                if (!offerOf(existing, text)) continue;
                String id = digest(existing);
                if (vault.pending.containsKey(id)) {
                    vault.activeReplyID = id;
                    vault.waitingForDelivery = false;
                    save(vault);
                }
                return existing;
            }
        } else if (purpose != Transfer.Purpose.RECOVERY) {
            throw Transfer.Failure.invalid();
        }
        if (vault.pending.size() >= 512) throw Transfer.Failure.unavailable();
        String alias = keys.create();
        boolean committed = false;
        try {
            byte[] publicKey = keys.publicKey(alias);
            String request = answering
                    ? Transfer.response(text, publicKey)
                    : Transfer.request(publicKey, purpose);
            String id = digest(request);
            if (answering) {
                vault.activeReplyID = id;
                vault.waitingForDelivery = false;
            }
            vault.pending.put(id, new VaultModel.Pending(alias, now, request));
            store.save(vault);
            committed = true;
            keys.retainOnly(vault.aliases());
            return request;
        } finally {
            // A key whose record was never saved would be unreachable.
            if (!committed) keys.delete(alias);
        }
    }

    private Object accept(VaultModel vault, Map<String, Object> args, String text,
            Transfer.Purpose purpose, long now) throws Exception {
        byte[] data = Transfer.parse(text, purpose.raw + "-reply");
        String recipientID = hexPrefix(data);
        if (purpose == Transfer.Purpose.DEPOSIT) {
            for (VaultModel.Held held : vault.held.values()) {
                if (held.envelope.equals(text)) throw Transfer.Failure.alreadyImported();
            }
        }
        VaultModel.Pending entry = vault.pending.get(recipientID);
        if (entry == null) throw Transfer.Failure.wrongDevice();
        if (now - entry.created > VaultModel.LIFETIME) throw Transfer.Failure.expired();
        String reason = purpose == Transfer.Purpose.DEPOSIT ? "Save the Guardian in Cupcake" : "Receive your Guardian";
        byte[] payload = authentication.run(reason, () ->
                Transfer.open(text, keys.recipient(entry.alias), purpose, entry.request));
        boolean returned = false;
        try {
            if (purpose == Transfer.Purpose.RECOVERY) {
                Transfer.validateRecovery(payload, args.get("existing"));
                // Removing the record and its key discards the one-time recovery key.
                vault.pending.remove(recipientID);
                save(vault);
                returned = true;
                return payload;
            }
            if (payload.length < 102) throw Transfer.Failure.invalid();
            String id = Transfer.setID(Arrays.copyOfRange(payload, 32, payload.length));
            if (vault.held.containsKey(id)) throw Transfer.Failure.sameBackup(id);
            String name = Transfer.trimWhitespaceAndNewlines(string(args, "name"));
            if (name.isEmpty() || Transfer.characterCount(name) > 64) throw Transfer.Failure.invalid();
            vault.accept(id, recipientID, name, text, now);
            save(vault);
            return Transfer.packet("receipt", Arrays.copyOfRange(payload, 0, 32));
        } finally {
            // The recovered share goes back to Dart; the caller clears it after replying.
            if (!returned) Hpke.zero(payload);
        }
    }
}
