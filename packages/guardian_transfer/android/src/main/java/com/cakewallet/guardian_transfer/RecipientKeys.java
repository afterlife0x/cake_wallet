package com.cakewallet.guardian_transfer;

import android.annotation.TargetApi;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyInfo;
import android.security.keystore.KeyProperties;
import java.io.IOException;
import java.security.GeneralSecurityException;
import java.security.Key;
import java.security.KeyFactory;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.KeyStoreException;
import java.security.PrivateKey;
import java.security.ProviderException;
import java.security.SecureRandom;
import java.security.cert.Certificate;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Set;
import javax.crypto.KeyAgreement;
import javax.crypto.SecretKeyFactory;

/**
 * The recipient keys: P-256 key agreement keys in AndroidKeyStore, the counterpart of the
 * Secure Enclave keys of GuardianTransferPlugin.swift. The private key never leaves the TEE or
 * StrongBox; ECDH runs inside the Keystore and only the shared x-coordinate comes back.
 *
 * <p>Access control, against iOS {@code kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly} +
 * {@code [.privateKeyUsage, .userPresence]}:
 * <ul>
 *   <li>user authentication required, strong biometric or device credential (userPresence:
 *       biometry or passcode), valid for {@link #AUTH_SECONDS} after an authentication (iOS reuses
 *       one evaluated LAContext for at most 600 s, GuardianTransferPlugin.swift sessionLifetime).
 *       Unlike iOS, Android also counts unlocking the device as that authentication; the plugin
 *       therefore asks for its own prompt before every key use outside a session (DeviceAuth);</li>
 *   <li>not invalidated by a new fingerprint or face (userPresence, not biometryCurrentSet);</li>
 *   <li>the key becomes permanently unusable when the secure lock screen is removed, as the
 *       iOS key does when the passcode is removed; it cannot be created without one;</li>
 *   <li>unlocked device required from Android 15 (as KeyStoreBridge in cake_multisig);</li>
 *   <li>StrongBox when the device has it, else the TEE; never a software key.</li>
 * </ul>
 */
@TargetApi(31)
final class RecipientKeys implements Operations.Keys {
    static final String PROVIDER = "AndroidKeyStore";
    /** Every Keystore alias of this plugin starts with this (vault key included). */
    static final String PREFIX = "guardian_transfer.";
    static final String AGREE_PREFIX = PREFIX + "agree.v1.";
    private static final String PROBE = PREFIX + "probe";
    static final int AUTH_SECONDS = 600;

    static final class Unavailable extends Exception {
        Unavailable() { super("unavailable"); }
    }

    private final SecureRandom random;

    RecipientKeys(SecureRandom random) {
        this.random = random;
    }

    static KeyStore keyStore() throws GeneralSecurityException {
        KeyStore store = KeyStore.getInstance(PROVIDER);
        try {
            store.load(null);
        } catch (IOException e) {
            throw new KeyStoreException(e);
        }
        return store;
    }

    /** TEE or StrongBox. {@code getSecurityLevel} replaces {@code isInsideSecureHardware} on 31+. */
    static boolean hardware(KeyInfo info) {
        int level = info.getSecurityLevel();
        return level == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT
                || level == KeyProperties.SECURITY_LEVEL_STRONGBOX;
    }

    static boolean hardware(PrivateKey key) throws GeneralSecurityException {
        return hardware(KeyFactory.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER)
                .getKeySpec(key, KeyInfo.class));
    }

    static boolean hardware(javax.crypto.SecretKey key) throws GeneralSecurityException {
        return hardware((KeyInfo) SecretKeyFactory.getInstance(key.getAlgorithm(), PROVIDER)
                .getKeySpec(key, KeyInfo.class));
    }

    /**
     * Android 12+ and a hardware-backed P-256 key agreement key (SecureEnclave.isAvailable on
     * iOS). The probe key needs no authentication, so it works without a screen lock; any
     * emulator reports false.
     */
    static boolean available() {
        if (Build.VERSION.SDK_INT < 31) return false;
        KeyStore store = null;
        try {
            store = keyStore();
            store.deleteEntry(PROBE);
            KeyPairGenerator generator =
                    KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER);
            generator.initialize(new KeyGenParameterSpec.Builder(PROBE, KeyProperties.PURPOSE_AGREE_KEY)
                    .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                    .build());
            return hardware(generator.generateKeyPair().getPrivate());
        } catch (GeneralSecurityException | RuntimeException e) {
            return false;
        } finally {
            if (store != null) {
                try {
                    store.deleteEntry(PROBE);
                } catch (KeyStoreException ignored) {
                    // Left for the next probe or wipe, which delete it.
                }
            }
        }
    }

    private static PrivateKey generate(String alias, boolean strongBox)
            throws GeneralSecurityException {
        KeyGenParameterSpec.Builder spec = new KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_AGREE_KEY)
                .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                .setUserAuthenticationRequired(true)
                .setUserAuthenticationParameters(AUTH_SECONDS,
                        KeyProperties.AUTH_BIOMETRIC_STRONG | KeyProperties.AUTH_DEVICE_CREDENTIAL)
                .setInvalidatedByBiometricEnrollment(false)
                .setIsStrongBoxBacked(strongBox);
        // The platform documentation advises against this flag on Android 12-14 (same choice
        // and reason as KeyStoreBridge in cake_multisig).
        if (Build.VERSION.SDK_INT >= 35) spec.setUnlockedDeviceRequired(true);
        KeyPairGenerator generator =
                KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER);
        generator.initialize(spec.build());
        return generator.generateKeyPair().getPrivate();
    }

    @Override public String create() throws Exception {
        if (Build.VERSION.SDK_INT < 31) throw new Unavailable();
        byte[] name = new byte[16];
        random.nextBytes(name);
        String alias = AGREE_PREFIX + Transfer.hex(name);
        KeyStore store = keyStore();
        if (store.containsAlias(alias)) throw new KeyStoreException("alias in use");
        boolean done = false;
        try {
            PrivateKey key;
            try {
                key = generate(alias, true);
            } catch (ProviderException strongBoxRefused) {
                // StrongBoxUnavailableException (no StrongBox) or a StrongBox that refuses
                // P-256 key agreement: the TEE is the required baseline, checked below.
                store.deleteEntry(alias);
                key = generate(alias, false);
            }
            if (!hardware(key)) throw new Unavailable();
            done = true;
            return alias;
        } finally {
            if (!done) delete(alias);
        }
    }

    @Override public byte[] publicKey(String alias) throws GeneralSecurityException {
        Certificate certificate = keyStore().getCertificate(alias);
        if (certificate == null) throw new KeyStoreException("missing key");
        return Hpke.encodePublicKey((ECPublicKey) certificate.getPublicKey());
    }

    @Override public Hpke.Recipient recipient(String alias) throws GeneralSecurityException {
        Key key = keyStore().getKey(alias, null);
        if (!(key instanceof PrivateKey)) throw new KeyStoreException("missing key");
        PrivateKey privateKey = (PrivateKey) key;
        byte[] publicKey = publicKey(alias);
        return new Hpke.Recipient() {
            @Override public byte[] publicKey() {
                return publicKey.clone();
            }

            @Override public byte[] agree(ECPublicKey peer) throws GeneralSecurityException {
                // Throws UserNotAuthenticatedException when no authentication is recent enough.
                KeyAgreement agreement = KeyAgreement.getInstance("ECDH", PROVIDER);
                agreement.init(privateKey);
                agreement.doPhase(peer, true);
                return agreement.generateSecret();
            }
        };
    }

    @Override public void delete(String alias) {
        try {
            keyStore().deleteEntry(alias);
        } catch (GeneralSecurityException | RuntimeException ignored) {
            // retainOnly or wipe removes it later.
        }
    }

    @Override public void retainOnly(Set<String> keep) {
        try {
            for (String alias : aliases(AGREE_PREFIX)) if (!keep.contains(alias)) delete(alias);
        } catch (GeneralSecurityException | RuntimeException ignored) {
            // A later save sweeps again.
        }
    }

    static List<String> aliases(String prefix) throws GeneralSecurityException {
        List<String> result = new ArrayList<>();
        for (String alias : Collections.list(keyStore().aliases())) {
            if (alias.startsWith(prefix)) result.add(alias);
        }
        return result;
    }

    /** Deletes every key of this plugin. Returns false if any is left. */
    static boolean wipeAll() throws GeneralSecurityException {
        KeyStore store = keyStore();
        for (String alias : aliases(PREFIX)) {
            try {
                store.deleteEntry(alias);
            } catch (KeyStoreException ignored) {
                // Checked below.
            }
        }
        return aliases(PREFIX).isEmpty();
    }
}
