package com.cakewallet.cake_wallet;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.OpenableColumns;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/**
 * "import" on {@code com.cake_wallet/guardians}, as AppDelegate.swift does on iOS: the
 * system document picker, then at most {@link #MAX_FILES} {@code .cake} files of at most
 * {@link #MAX_BYTES} bytes, returned as byte arrays.
 *
 * Every name and declared size is checked before any content is read, and each file is
 * read into memory with a bound. Nothing is copied into the app's storage (a generic
 * picker plugin caches whole files before the app can see their size).
 *
 * Shared by the three flavor activities.
 */
public final class GuardianFileImport {
    public static final String CHANNEL = "com.cake_wallet/guardians";
    static final int REQUEST_CODE = 0x4A71;
    static final int MAX_FILES = 255;
    static final int MAX_BYTES = 1600;

    private final Activity activity;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    @Nullable private MethodChannel.Result pending;

    public GuardianFileImport(@NonNull Activity activity, @NonNull BinaryMessenger messenger) {
        this.activity = activity;
        new MethodChannel(messenger, CHANNEL).setMethodCallHandler((call, result) -> {
            if (!"import".equals(call.method)) {
                result.notImplemented();
                return;
            }
            if (pending != null) {
                result.error("guardian_import", "A file picker is already open.", null);
                return;
            }
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            pending = result;
            try {
                activity.startActivityForResult(intent, REQUEST_CODE);
            } catch (ActivityNotFoundException e) {
                pending = null;
                result.error("guardian_import", "No document picker on this device.", null);
            }
        });
    }

    /** True when the result belonged to the picker opened here. */
    public boolean onActivityResult(int requestCode, int resultCode, @Nullable Intent data) {
        if (requestCode != REQUEST_CODE) return false;
        MethodChannel.Result result = pending;
        pending = null;
        if (result == null) return true;
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(null); // Cancelled, as iOS reports it.
            return true;
        }
        List<Uri> uris = new ArrayList<>();
        ClipData clip = data.getClipData();
        if (clip != null) {
            for (int i = 0; i < clip.getItemCount(); i++) uris.add(clip.getItemAt(i).getUri());
        } else if (data.getData() != null) {
            uris.add(data.getData());
        }
        io.execute(() -> {
            try {
                List<byte[]> files = read(activity.getContentResolver(), uris);
                main.post(() -> result.success(files));
            } catch (IOException | RuntimeException e) {
                main.post(() -> result.error("guardian_import", "Invalid guardian file.", null));
            }
        });
        return true;
    }

    static List<byte[]> read(ContentResolver resolver, List<Uri> uris) throws IOException {
        if (uris.size() > MAX_FILES) throw new IOException("Too many files.");
        for (Uri uri : uris) {
            String name = null;
            long size = -1;
            try (Cursor cursor = resolver.query(uri,
                    new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE}, null, null, null)) {
                if (cursor != null && cursor.moveToFirst()) {
                    int nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                    int sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE);
                    if (nameColumn >= 0 && !cursor.isNull(nameColumn)) name = cursor.getString(nameColumn);
                    if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) size = cursor.getLong(sizeColumn);
                }
            }
            if (name == null || !name.toLowerCase(Locale.ROOT).endsWith(".cake")) {
                throw new IOException("Not a .cake file.");
            }
            if (size > MAX_BYTES) throw new IOException("File too large.");
        }
        List<byte[]> files = new ArrayList<>();
        try {
            for (Uri uri : uris) files.add(readBounded(resolver, uri));
        } catch (IOException | RuntimeException e) {
            for (byte[] file : files) Arrays.fill(file, (byte) 0);
            throw e;
        }
        return files;
    }

    /** At most MAX_BYTES, whatever size the provider declared. */
    private static byte[] readBounded(ContentResolver resolver, Uri uri) throws IOException {
        byte[] buffer = new byte[MAX_BYTES + 1];
        try (InputStream in = resolver.openInputStream(uri)) {
            if (in == null) throw new IOException("Unreadable file.");
            int total = 0;
            int read;
            while (total < buffer.length && (read = in.read(buffer, total, buffer.length - total)) > 0) {
                total += read;
            }
            if (total > MAX_BYTES) throw new IOException("File too large.");
            return Arrays.copyOf(buffer, total);
        } finally {
            Arrays.fill(buffer, (byte) 0);
        }
    }
}
