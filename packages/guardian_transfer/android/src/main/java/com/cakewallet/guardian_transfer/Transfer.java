package com.cakewallet.guardian_transfer;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.text.BreakIterator;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import java.util.Map;

/**
 * Port of Transfer.swift: the {@code cake-guardian.1.*} packets and the HPKE envelope. Byte for
 * byte the same as iOS: same suite, base mode, info = UTF-8 of the request packet, empty AAD,
 * envelope = SHA-256(info) || enc (65) || ciphertext, standard Base64 with padding.
 * Pure Java (no Android imports).
 */
final class Transfer {
    private Transfer() {}

    static final String PREFIX = "cake-guardian.1.";
    static final int MAX_TEXT = 2200;
    private static final byte[] NO_AAD = new byte[0];

    enum Purpose {
        DEPOSIT("deposit"), RECOVERY("recovery");

        final String raw;

        Purpose(String raw) { this.raw = raw; }

        static Purpose from(Object raw) throws Failure {
            if (raw == null) return DEPOSIT;
            for (Purpose purpose : values()) if (purpose.raw.equals(raw)) return purpose;
            throw Failure.invalid();
        }
    }

    /** TransferError in Swift: the raw value is the Flutter error code. */
    static final class Failure extends Exception {
        final String code;
        final String detail;

        Failure(String code, String detail) {
            super(code);
            this.code = code;
            this.detail = detail;
        }

        static Failure invalid() { return new Failure("invalid", null); }
        static Failure duplicate() { return new Failure("duplicate", null); }
        static Failure unavailable() { return new Failure("unavailable", null); }
        static Failure expired() { return new Failure("expired", null); }
        static Failure wrongDevice() { return new Failure("wrongDevice", null); }
        static Failure wrongInvitation() { return new Failure("wrongInvitation", null); }
        static Failure alreadyImported() { return new Failure("alreadyImported", null); }
        /** ExistingGuardian in Swift: reported as "sameBackup" with the Guardian ID. */
        static Failure sameBackup(String id) { return new Failure("sameBackup", id); }
    }

    static final class Response {
        final String offer;
        final byte[] key;

        Response(String offer, byte[] key) {
            this.offer = offer;
            this.key = key;
        }
    }

    // Canonical encodings keep the displayed fingerprint identical on both devices.
    static String packet(String type, byte[] data) {
        return PREFIX + type + "." + Base64.getEncoder().encodeToString(data);
    }

    static byte[] parse(String text, String type) throws Failure {
        String prefix = PREFIX + type + ".";
        if (text == null || utf8Length(text) > MAX_TEXT || !text.startsWith(prefix)) {
            throw Failure.invalid();
        }
        byte[] data;
        try {
            data = Base64.getDecoder().decode(text.substring(prefix.length()));
        } catch (IllegalArgumentException e) {
            throw Failure.invalid();
        }
        // Rejects every non-canonical form (missing padding, other alphabets).
        if (!packet(type, data).equals(text)) throw Failure.invalid();
        return data;
    }

    static String digest(byte[] data) {
        return hex(sha256(data));
    }

    static String request(byte[] publicKey, Purpose purpose) {
        return packet(purpose.raw, publicKey);
    }

    static String newOffer(long nowMillis, SecureRandom random) {
        byte[] bytes = new byte[36];
        long day = nowMillis / 86_400_000L;
        bytes[0] = (byte) (day >>> 24);
        bytes[1] = (byte) (day >>> 16);
        bytes[2] = (byte) (day >>> 8);
        bytes[3] = (byte) day;
        byte[] nonce = new byte[32];
        random.nextBytes(nonce);
        System.arraycopy(nonce, 0, bytes, 4, 32);
        return packet("offer", bytes);
    }

    static void validateOffer(String offer, long nowMillis) throws Failure {
        byte[] bytes = parse(offer, "offer");
        if (bytes.length != 36) throw Failure.invalid();
        long issued = ((bytes[0] & 0xffL) << 24) | ((bytes[1] & 0xffL) << 16)
                | ((bytes[2] & 0xffL) << 8) | (bytes[3] & 0xffL);
        long age = nowMillis / 86_400_000L - issued;
        if (age < 0) throw Failure.invalid();
        if (age >= 30) throw Failure.expired();
    }

    static String response(String offer, byte[] publicKey) throws Failure {
        byte[] nonce = parse(offer, "offer");
        if (nonce.length != 36) throw Failure.invalid();
        return packet("custody-key", Hpke.concat(nonce, publicKey));
    }

    static Response readResponse(String text) throws Failure, GeneralSecurityException {
        byte[] bytes = parse(text, "custody-key");
        if (bytes.length != 101) throw Failure.invalid();
        byte[] key = Arrays.copyOfRange(bytes, 36, 101);
        Hpke.decodePublicKey(key);
        return new Response(packet("offer", Arrays.copyOfRange(bytes, 0, 36)), key);
    }

    static boolean isResponse(String text) {
        try {
            readResponse(text);
            return true;
        } catch (Failure | GeneralSecurityException e) {
            return false;
        }
    }

    static byte[] recipient(String request, Purpose purpose)
            throws Failure, GeneralSecurityException {
        if (purpose == Purpose.DEPOSIT && request.startsWith(PREFIX + "custody-key.")) {
            return readResponse(request).key;
        }
        byte[] key = parse(request, purpose.raw);
        Hpke.decodePublicKey(key);
        return key;
    }

    static String seal(byte[] payload, String request, Purpose purpose)
            throws Failure, GeneralSecurityException {
        byte[] key = recipient(request, purpose);
        byte[] info = request.getBytes(StandardCharsets.UTF_8);
        Hpke.Sealed sealed = Hpke.seal(key, info, NO_AAD, payload);
        byte[] recipientID = sha256(info);
        return packet(purpose.raw + "-reply", Hpke.concat(recipientID, sealed.enc, sealed.ciphertext));
    }

    static byte[] open(String reply, Hpke.Recipient key, Purpose purpose, String requestText)
            throws Failure, GeneralSecurityException {
        byte[] data = parse(reply, purpose.raw + "-reply");
        if (data.length <= 113) throw Failure.invalid();
        byte[] publicKey = key.publicKey();
        String context = requestText != null ? requestText : request(publicKey, purpose);
        if (!Arrays.equals(recipient(context, purpose), publicKey)) throw Failure.invalid();
        byte[] info = context.getBytes(StandardCharsets.UTF_8);
        if (!Arrays.equals(Arrays.copyOfRange(data, 0, 32), sha256(info))) throw Failure.invalid();
        return Hpke.open(key, Arrays.copyOfRange(data, 32, 97), info, NO_AAD,
                Arrays.copyOfRange(data, 97, data.length));
    }

    static void validateRecovery(byte[] share, Object existingArgument) throws Failure {
        setID(share);
        if (!(existingArgument instanceof Map)) return;
        Map<?, ?> existing = (Map<?, ?>) existingArgument;
        Object label = existing.get("label");
        Object indexes = existing.get("indexes");
        if (!(label instanceof String) || !(indexes instanceof List)) throw Failure.invalid();
        List<?> list = (List<?>) indexes;
        if (list.size() > 255) throw Failure.invalid();
        for (Object index : list) if (integer(index) == null) throw Failure.invalid();
        Long threshold = integer(existing.get("threshold"));
        Long total = integer(existing.get("total"));
        long index = share[1] & 0xff;
        if (threshold == null || threshold != (share[2] & 0xff)
                || total == null || total != (share[3] & 0xff)) {
            throw Failure.invalid();
        }
        for (Object item : list) if (integer(item) == index) throw Failure.invalid();
        if (!Arrays.equals(label(share), ((String) label).getBytes(StandardCharsets.UTF_8))) {
            throw Failure.invalid();
        }
    }

    /**
     * The label of a share whose layout and checksum are right. Mirrors both formats of the
     * threshold_recovery SDK. Format 2 has a backup ID of 16 bytes before the length of the
     * label, 97 bytes of points instead of 32 and a checksum that also covers that length.
     * Only Cake reconstructs or derives wallet keys.
     */
    private static byte[] label(byte[] share) throws Failure {
        int count = share.length;
        if (count < 70 || count > 1245) throw Failure.invalid();
        int b0 = share[0] & 0xff, b1 = share[1] & 0xff, b2 = share[2] & 0xff, b3 = share[3] & 0xff;
        if (b0 < 1 || b0 > 2 || b1 == 0 || b1 > b3 || b2 < 3 || b2 > b3) throw Failure.invalid();
        int start = b0 == 1 ? 6 : 22;
        int points = b0 == 1 ? 32 : 97;
        int end = start + (share[start - 2] & 0xff) * 256 + (share[start - 1] & 0xff);
        if (count != end + points + 32) throw Failure.invalid();
        byte[] checked = Hpke.concat(Arrays.copyOfRange(share, 0, b0 == 1 ? 4 : start),
                Arrays.copyOfRange(share, start, end + points));
        if (!Arrays.equals(sha256(checked), Arrays.copyOfRange(share, count - 32, count))) {
            throw Failure.invalid();
        }
        return Arrays.copyOfRange(share, start, end);
    }

    static String setID(byte[] share) throws Failure {
        byte[] label = label(share);
        Object parsed;
        try {
            // iOS reports malformed JSON here as "storage" (NSCocoaErrorDomain); "invalid" here.
            parsed = Json.parse(label);
        } catch (Json.SyntaxError e) {
            throw Failure.invalid();
        }
        if (!(parsed instanceof List) || ((List<?>) parsed).size() != 5) throw Failure.invalid();
        List<?> fields = (List<?>) parsed;
        Object id = fields.get(2);
        if (!(id instanceof String) || !lowerHex((String) id, 32)) throw Failure.invalid();
        Object height = fields.get(3);
        if (!(height instanceof BigDecimal)) throw Failure.invalid();
        // JSONSerialization yields an NSNumber; Swift checks its doubleValue.
        double value = ((BigDecimal) height).doubleValue();
        if (Double.isNaN(value) || value < 0 || value > 4294967295.0 || value != Math.floor(value)) {
            throw Failure.invalid();
        }
        Object version = fields.get(0), kind = fields.get(1), identity = fields.get(4);
        if (!(version instanceof String) || !(kind instanceof String) || !(identity instanceof String)) {
            throw Failure.invalid();
        }
        String identityText = (String) identity;
        if ("cake-ios-1".equals(version) && "monero".equals(kind)) {
            if (utf8Length(identityText) != 95) throw Failure.invalid();
        } else {
            boolean supported = ("cake-ios-3".equals(version) && "monero".equals(kind))
                    || ("cake-ios-2".equals(version)
                            && ("zcash-16".equals(kind) || "zcash-32".equals(kind)));
            if (!supported || !lowerHex(identityText, 64)) throw Failure.invalid();
        }
        return (String) id;
    }

    // Helpers -----------------------------------------------------------------------------

    /** Swift's {@code trimmingCharacters(in: .whitespacesAndNewlines)}: Z*, U+0009-U+000D, U+0085. */
    static String trimWhitespaceAndNewlines(String text) {
        int start = 0, end = text.length();
        while (start < end) {
            int cp = text.codePointAt(start);
            if (!whitespaceOrNewline(cp)) break;
            start += Character.charCount(cp);
        }
        while (end > start) {
            int cp = text.codePointBefore(end);
            if (!whitespaceOrNewline(cp)) break;
            end -= Character.charCount(cp);
        }
        return text.substring(start, end);
    }

    private static boolean whitespaceOrNewline(int cp) {
        if ((cp >= 0x09 && cp <= 0x0d) || cp == 0x85) return true;
        int type = Character.getType(cp);
        return type == Character.SPACE_SEPARATOR || type == Character.LINE_SEPARATOR
                || type == Character.PARAGRAPH_SEPARATOR;
    }

    /** Swift's {@code String.count}: user-perceived characters (grapheme clusters). */
    static int characterCount(String text) {
        BreakIterator iterator = BreakIterator.getCharacterInstance();
        iterator.setText(text);
        int count = 0;
        while (iterator.next() != BreakIterator.DONE) count++;
        return count;
    }

    static int utf8Length(String text) {
        return text.getBytes(StandardCharsets.UTF_8).length;
    }

    private static boolean lowerHex(String text, int length) {
        if (text.length() != length) return false;
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        }
        return true;
    }

    /** An integral Flutter value (Integer or Long), else null. */
    static Long integer(Object value) {
        if (value instanceof Integer) return ((Integer) value).longValue();
        if (value instanceof Long) return (Long) value;
        return null;
    }

    static byte[] sha256(byte[] data) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(data);
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }

    static String hex(byte[] bytes) {
        char[] digits = "0123456789abcdef".toCharArray();
        StringBuilder out = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) out.append(digits[(b >> 4) & 0xf]).append(digits[b & 0xf]);
        return out.toString();
    }
}
