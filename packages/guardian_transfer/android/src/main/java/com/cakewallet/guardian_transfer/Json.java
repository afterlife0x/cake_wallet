package com.cakewallet.guardian_transfer;

import java.math.BigDecimal;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Strict RFC 8259 JSON for the share metadata check and the vault file. No Android imports
 * (Android's org.json accepts comments, single quotes and unquoted names, which
 * Foundation's JSONSerialization does not).
 *
 * <p>Values: {@link Map} (insertion order), {@link List}, {@link String}, {@link BigDecimal},
 * {@link Boolean} and {@link #NULL}.
 */
final class Json {
    private Json() {}

    static final Object NULL = new Object() {
        @Override public String toString() { return "null"; }
    };
    private static final int MAX_DEPTH = 32;

    static final class SyntaxError extends Exception {
        SyntaxError(String message) { super(message); }
    }

    /** Parses UTF-8 bytes; malformed UTF-8 is an error, like JSONSerialization. */
    static Object parse(byte[] utf8) throws SyntaxError {
        String text;
        try {
            text = StandardCharsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(utf8)).toString();
        } catch (CharacterCodingException e) {
            throw new SyntaxError("utf8");
        }
        return parse(text);
    }

    static Object parse(String text) throws SyntaxError {
        Parser parser = new Parser(text);
        parser.whitespace();
        Object value = parser.value(0);
        parser.whitespace();
        if (parser.index != text.length()) throw new SyntaxError("trailing");
        return value;
    }

    private static final class Parser {
        final String text;
        int index;

        Parser(String text) { this.text = text; }

        void whitespace() {
            while (index < text.length()) {
                char c = text.charAt(index);
                if (c != ' ' && c != '\t' && c != '\n' && c != '\r') return;
                index++;
            }
        }

        char peek() throws SyntaxError {
            if (index >= text.length()) throw new SyntaxError("end");
            return text.charAt(index);
        }

        void expect(String literal) throws SyntaxError {
            if (!text.startsWith(literal, index)) throw new SyntaxError("literal");
            index += literal.length();
        }

        Object value(int depth) throws SyntaxError {
            if (depth > MAX_DEPTH) throw new SyntaxError("depth");
            char c = peek();
            switch (c) {
                case '{': return object(depth);
                case '[': return array(depth);
                case '"': return string();
                case 't': expect("true"); return Boolean.TRUE;
                case 'f': expect("false"); return Boolean.FALSE;
                case 'n': expect("null"); return NULL;
                default:
                    if (c == '-' || (c >= '0' && c <= '9')) return number();
                    throw new SyntaxError("value");
            }
        }

        Map<String, Object> object(int depth) throws SyntaxError {
            index++;
            Map<String, Object> map = new LinkedHashMap<>();
            whitespace();
            if (peek() == '}') { index++; return map; }
            while (true) {
                whitespace();
                if (peek() != '"') throw new SyntaxError("name");
                String name = string();
                whitespace();
                if (peek() != ':') throw new SyntaxError("colon");
                index++;
                whitespace();
                if (map.containsKey(name)) throw new SyntaxError("duplicate");
                map.put(name, value(depth + 1));
                whitespace();
                char c = peek();
                index++;
                if (c == '}') return map;
                if (c != ',') throw new SyntaxError("object");
            }
        }

        List<Object> array(int depth) throws SyntaxError {
            index++;
            List<Object> list = new ArrayList<>();
            whitespace();
            if (peek() == ']') { index++; return list; }
            while (true) {
                whitespace();
                list.add(value(depth + 1));
                whitespace();
                char c = peek();
                index++;
                if (c == ']') return list;
                if (c != ',') throw new SyntaxError("array");
            }
        }

        String string() throws SyntaxError {
            index++;
            StringBuilder out = new StringBuilder();
            while (true) {
                char c = peek();
                index++;
                if (c == '"') return out.toString();
                if (c < 0x20) throw new SyntaxError("control");
                if (c != '\\') { out.append(c); continue; }
                char e = peek();
                index++;
                switch (e) {
                    case '"': out.append('"'); break;
                    case '\\': out.append('\\'); break;
                    case '/': out.append('/'); break;
                    case 'b': out.append('\b'); break;
                    case 'f': out.append('\f'); break;
                    case 'n': out.append('\n'); break;
                    case 'r': out.append('\r'); break;
                    case 't': out.append('\t'); break;
                    case 'u':
                        if (index + 4 > text.length()) throw new SyntaxError("escape");
                        int code = 0;
                        for (int i = 0; i < 4; i++) {
                            int digit = Character.digit(text.charAt(index + i), 16);
                            if (digit < 0) throw new SyntaxError("escape");
                            code = (code << 4) | digit;
                        }
                        index += 4;
                        out.append((char) code);
                        break;
                    default: throw new SyntaxError("escape");
                }
            }
        }

        BigDecimal number() throws SyntaxError {
            int start = index;
            if (peek() == '-') index++;
            if (peek() == '0') {
                index++;
            } else if (peek() >= '1' && peek() <= '9') {
                digits();
            } else {
                throw new SyntaxError("number");
            }
            if (index < text.length() && text.charAt(index) == '.') {
                index++;
                digits();
            }
            if (index < text.length() && (text.charAt(index) == 'e' || text.charAt(index) == 'E')) {
                index++;
                if (index < text.length() && (text.charAt(index) == '+' || text.charAt(index) == '-')) {
                    index++;
                }
                int exponentStart = index;
                digits();
                // Keeps BigDecimal away from huge scales; such values fail every range check.
                if (index - exponentStart > 6) throw new SyntaxError("exponent");
            }
            try {
                return new BigDecimal(text.substring(start, index));
            } catch (NumberFormatException e) {
                throw new SyntaxError("number");
            }
        }

        void digits() throws SyntaxError {
            int start = index;
            while (index < text.length() && text.charAt(index) >= '0' && text.charAt(index) <= '9') {
                index++;
            }
            if (index == start) throw new SyntaxError("digits");
        }
    }

    // Writer: Map, List, String, Number (integral), Boolean and NULL / null. ----------------

    static byte[] encode(Object value) {
        StringBuilder out = new StringBuilder();
        write(out, value);
        return out.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static void write(StringBuilder out, Object value) {
        if (value == null || value == NULL) {
            out.append("null");
        } else if (value instanceof String) {
            quote(out, (String) value);
        } else if (value instanceof Boolean) {
            out.append(((Boolean) value) ? "true" : "false");
        } else if (value instanceof Long || value instanceof Integer) {
            out.append(value.toString());
        } else if (value instanceof Map) {
            out.append('{');
            boolean first = true;
            for (Map.Entry<?, ?> entry : ((Map<?, ?>) value).entrySet()) {
                if (!first) out.append(',');
                first = false;
                quote(out, (String) entry.getKey());
                out.append(':');
                write(out, entry.getValue());
            }
            out.append('}');
        } else if (value instanceof List) {
            out.append('[');
            boolean first = true;
            for (Object item : (List<?>) value) {
                if (!first) out.append(',');
                first = false;
                write(out, item);
            }
            out.append(']');
        } else {
            throw new IllegalArgumentException("Unsupported JSON value");
        }
    }

    private static void quote(StringBuilder out, String text) {
        out.append('"');
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '"' || c == '\\') {
                out.append('\\').append(c);
            } else if (c < 0x20 || (c >= 0xd800 && c <= 0xdfff && !validSurrogate(text, i))) {
                out.append(String.format("\\u%04x", (int) c));
            } else {
                out.append(c);
            }
        }
        out.append('"');
    }

    // A lone surrogate cannot be written as UTF-8, so it is escaped instead of replaced.
    private static boolean validSurrogate(String text, int i) {
        char c = text.charAt(i);
        if (Character.isHighSurrogate(c)) {
            return i + 1 < text.length() && Character.isLowSurrogate(text.charAt(i + 1));
        }
        return i > 0 && Character.isHighSurrogate(text.charAt(i - 1));
    }
}
