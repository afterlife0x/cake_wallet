package com.cakewallet.guardian_transfer;

import android.annotation.TargetApi;
import android.content.Context;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.security.Key;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.concurrent.Callable;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * The vault file (Library/GuardianTransfers/vault on iOS, complete file protection, excluded
 * from backup). Here: {@code noBackupFilesDir/guardian_transfer/vault}, written with
 * {@link AtomicFile}, encrypted with AES-256-GCM under a hardware Keystore key that never leaves
 * the TEE, so the file is only readable on this device through the Keystore. The Guardians in it
 * are additionally HPKE envelopes that only the user-authenticated recipient keys can open.
 *
 * <p>Layout: "GTV1" || IV (12) || ciphertext || tag (16), AAD = the key alias.
 * A missing file is an empty vault; a file that cannot be decrypted is a storage error and is
 * never replaced silently.
 */
@TargetApi(31)
final class VaultStore implements Operations.Store {
    static final String KEY_ALIAS = RecipientKeys.PREFIX + "vault.v1";
    private static final byte[] MAGIC = {'G', 'T', 'V', '1'};
    private static final byte[] AAD = KEY_ALIAS.getBytes(StandardCharsets.UTF_8);
    private static final int IV_SIZE = 12;
    private static final int TAG_SIZE = 16;
    private static final int MAX_SIZE = 32 << 20;

    private final File directory;
    private final File lockFile;
    private final AtomicFile file;

    VaultStore(Context context) {
        File base = context.getNoBackupFilesDir();
        directory = new File(base, "guardian_transfer");
        lockFile = new File(base, "guardian_transfer.lock");
        file = new AtomicFile(new File(directory, "vault"));
    }

    /** Serializes vault access between processes; the plugin's executor does so within one. */
    <T> T locked(Callable<T> body) throws Exception {
        try (RandomAccessFile handle = new RandomAccessFile(lockFile, "rw");
             FileLock ignored = handle.getChannel().lock()) {
            return body.call();
        }
    }

    private static SecretKey existingKey(KeyStore store) throws Exception {
        Key key = store.getKey(KEY_ALIAS, null);
        return key instanceof SecretKey ? (SecretKey) key : null;
    }

    private static SecretKey createKey(KeyStore store) throws Exception {
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,
                RecipientKeys.PROVIDER);
        KeyGenParameterSpec.Builder spec = new KeyGenParameterSpec.Builder(KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE);
        // Like iOS complete file protection: unreadable while the device is locked. Android 15+
        // only, for the reason given in RecipientKeys and KeyStoreBridge.
        if (Build.VERSION.SDK_INT >= 35) spec.setUnlockedDeviceRequired(true);
        generator.init(spec.build());
        SecretKey key = generator.generateKey();
        if (!RecipientKeys.hardware(key)) {
            store.deleteEntry(KEY_ALIAS);
            throw new RecipientKeys.Unavailable();
        }
        return key;
    }

    @Override public VaultModel load() throws Exception {
        byte[] record;
        try {
            record = file.readFully();
        } catch (FileNotFoundException e) {
            return new VaultModel();
        }
        if (record.length > MAX_SIZE || record.length < MAGIC.length + IV_SIZE + TAG_SIZE
                || !Arrays.equals(Arrays.copyOfRange(record, 0, MAGIC.length), MAGIC)) {
            throw new VaultModel.Corrupt();
        }
        SecretKey key = existingKey(RecipientKeys.keyStore());
        if (key == null) throw new VaultModel.Corrupt();
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key,
                new GCMParameterSpec(TAG_SIZE * 8, record, MAGIC.length, IV_SIZE));
        cipher.updateAAD(AAD);
        int offset = MAGIC.length + IV_SIZE;
        byte[] plaintext = cipher.doFinal(record, offset, record.length - offset);
        try {
            return VaultModel.decode(plaintext);
        } finally {
            Hpke.zero(plaintext);
        }
    }

    @Override public void save(VaultModel vault) throws Exception {
        byte[] plaintext = vault.encode();
        try {
            if (plaintext.length > MAX_SIZE - 64) throw new IOException("vault too large");
            KeyStore store = RecipientKeys.keyStore();
            SecretKey key = existingKey(store);
            if (key == null) {
                // Without the key an existing file is unreadable: never overwrite it here.
                if (file.getBaseFile().exists()) throw new VaultModel.Corrupt();
                key = createKey(store);
            }
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, key);
            cipher.updateAAD(AAD);
            byte[] iv = cipher.getIV();
            if (iv == null || iv.length != IV_SIZE) throw new IOException("unexpected IV");
            byte[] sealed = cipher.doFinal(plaintext);
            if (!directory.isDirectory() && !directory.mkdirs()) throw new IOException("mkdirs");
            FileOutputStream stream = file.startWrite();
            try {
                stream.write(MAGIC);
                stream.write(iv);
                stream.write(sealed);
                file.finishWrite(stream);
            } catch (IOException | RuntimeException e) {
                file.failWrite(stream);
                throw e;
            }
        } finally {
            Hpke.zero(plaintext);
        }
    }

    /** Deletes the vault file and its key. Returns false if anything is left. */
    boolean wipe() {
        file.delete();
        File[] leftovers = directory.listFiles();
        if (leftovers != null) for (File leftover : leftovers) leftover.delete();
        directory.delete();
        return !directory.exists();
    }
}
