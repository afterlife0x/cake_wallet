package com.cakewallet.cake_multisig;

import android.app.KeyguardManager;
import android.content.Context;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyInfo;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileOutputStream;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.GCMParameterSpec;

/** One device wrapping key per app. Only the Rust claim token crosses the channel. */
final class KeyStoreBridge {
    private static final String PROVIDER = "AndroidKeyStore";
    private static final String ALIAS = "multisig.wrapping.v1";
    private static final int IV_SIZE = 12;
    private static native long deposit(byte[] key);
    private static native void purge();

    static final class Failure extends Exception {
        Failure(String code) { super(code); }
    }

    private static SecretKey generate(KeyStore store, String alias) throws Exception {
        if (store.containsAlias(alias)) throw new Failure("exists");
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
        KeyGenParameterSpec.Builder spec = new KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE);
        // The platform documentation advises against this flag on Android 12-14:
        // bugs there could make the key unusable (for example after a trust-agent
        // unlock). Android 15 fixed them, so the flag starts there.
        if (Build.VERSION.SDK_INT >= 35) spec.setUnlockedDeviceRequired(true);
        generator.init(spec.build());
        return generator.generateKey();
    }

    @SuppressWarnings("deprecation")
    private static boolean hardware(SecretKey secret) throws Exception {
        SecretKeyFactory factory = SecretKeyFactory.getInstance("AES", PROVIDER);
        KeyInfo info = (KeyInfo) factory.getKeySpec(secret, KeyInfo.class);
        return info.isInsideSecureHardware();
    }

    static Object run(Context context, String method) throws Exception {
        File base = context.getNoBackupFilesDir();
        try (RandomAccessFile lock = new RandomAccessFile(new File(base, ALIAS + ".lock"), "rw");
             FileLock held = lock.getChannel().lock()) {
            AtomicFile blob = new AtomicFile(new File(base, ALIAS));
            if ("wipe".equals(method)) {
                // The alias and the blob go even when a native library cannot load
                // (a duress wipe must not depend on it); the purge failure is
                // reported afterwards, once the storage is gone.
                LinkageError purgeFailure = null;
                try {
                    System.loadLibrary("monero_multisig_ffi");
                    System.loadLibrary("multisig_keystore");
                    purge();
                } catch (LinkageError error) {
                    purgeFailure = error;
                }
                KeyStore store = KeyStore.getInstance(PROVIDER);
                store.load(null);
                if (store.containsAlias(ALIAS)) store.deleteEntry(ALIAS);
                blob.delete();
                if (blob.getBaseFile().exists() || store.containsAlias(ALIAS)) {
                    throw new Failure("storage");
                }
                if (purgeFailure != null) throw purgeFailure;
                return null;
            }
            System.loadLibrary("monero_multisig_ffi");
            System.loadLibrary("multisig_keystore");
            KeyStore store = KeyStore.getInstance(PROVIDER);
            store.load(null);
            boolean present = store.containsAlias(ALIAS);
            boolean saved = blob.getBaseFile().exists();
            // An incomplete pair must never be treated as an empty vault.
            if ("exists".equals(method)) return present || saved;
            if ("available".equals(method)) {
                if (present) return hardware((SecretKey) store.getKey(ALIAS, null));
                String probe = ALIAS + ".probe";
                try {
                    store.deleteEntry(probe);
                    return hardware(generate(store, probe));
                } finally {
                    store.deleteEntry(probe);
                }
            }

            KeyguardManager guard = context.getSystemService(KeyguardManager.class);
            if (guard == null || guard.isDeviceLocked()) throw new Failure("locked");
            boolean create = "create".equals(method);
            if (create && (present || saved)) throw new Failure("exists");
            if (!create && !present && !saved) throw new Failure("missing");
            if (!create && (!present || !saved)) throw new Failure("storage");

            byte[] key = null;
            boolean committed = false;
            try {
                SecretKey secret = create ? generate(store, ALIAS) : (SecretKey) store.getKey(ALIAS, null);
                if (!hardware(secret)) throw new Failure("unavailable");
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                byte[] aad = ALIAS.getBytes(StandardCharsets.UTF_8);
                if (create) {
                    key = new byte[32];
                    new SecureRandom().nextBytes(key);
                    cipher.init(Cipher.ENCRYPT_MODE, secret);
                    cipher.updateAAD(aad);
                    byte[] iv = cipher.getIV();
                    if (iv.length != IV_SIZE) throw new Failure("storage");
                    byte[] sealed = cipher.doFinal(key);
                    FileOutputStream stream = blob.startWrite();
                    try {
                        stream.write(iv);
                        stream.write(sealed);
                        blob.finishWrite(stream);
                    } catch (Exception e) {
                        blob.failWrite(stream);
                        throw e;
                    }
                }
                // Read back the committed file before handing a new key to Rust.
                byte[] record = blob.readFully();
                if (record.length != IV_SIZE + 32 + 16) throw new Failure("storage");
                cipher.init(Cipher.DECRYPT_MODE, secret, new GCMParameterSpec(128, record, 0, IV_SIZE));
                cipher.updateAAD(aad);
                if (key != null) Arrays.fill(key, (byte) 0);
                key = cipher.doFinal(record, IV_SIZE, record.length - IV_SIZE);
                committed = true;
                if (guard.isDeviceLocked()) throw new Failure("locked");
                long token = deposit(key);
                if (token <= 0) throw new Failure("storage");
                return token;
            } finally {
                if (key != null) Arrays.fill(key, (byte) 0);
                if (create && !committed) {
                    store.deleteEntry(ALIAS);
                    blob.delete();
                }
            }
        }
    }
}
