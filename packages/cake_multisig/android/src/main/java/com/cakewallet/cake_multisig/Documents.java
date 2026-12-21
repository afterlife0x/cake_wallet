package com.cakewallet.cake_multisig;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Intent;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

final class Documents implements MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private static final int LIMIT = 1 << 20;
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private ActivityPluginBinding binding;
    private MethodChannel.Result pending;
    private byte[] export;
    private int request = 0x4d00;
    private boolean writing;

    void attach(ActivityPluginBinding activity) {
        binding = activity;
        activity.addActivityResultListener(this);
    }

    void detach(boolean cancel) {
        if (binding != null) binding.removeActivityResultListener(this);
        binding = null;
        if (cancel && pending != null) finish(pending, null, true);
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        boolean save = "share".equals(call.method);
        if (!save && !"pick".equals(call.method)) { result.notImplemented(); return; }
        if (pending != null || binding == null) {
            result.error("busy", "Document picker unavailable", null);
            return;
        }
        Intent intent = new Intent(save ? Intent.ACTION_CREATE_DOCUMENT : Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType(save ? "application/octet-stream" : "*/*");
        if (save) {
            byte[] data = call.argument("bytes");
            String name = call.argument("name");
            if (data == null || data.length > LIMIT || name == null) {
                result.error("invalid", "Invalid backup", null);
                return;
            }
            export = data;
            intent.putExtra(Intent.EXTRA_TITLE, name);
        }
        pending = result;
        request = request == 0x4dff ? 0x4d00 : request + 1;
        try {
            binding.getActivity().startActivityForResult(intent, request);
        } catch (RuntimeException error) {
            finish(result, null, true);
        }
    }

    @Override public boolean onActivityResult(int code, int status, Intent intent) {
        if (code != request || pending == null || writing) return false;
        MethodChannel.Result result = pending;
        Uri uri = intent == null ? null : intent.getData();
        byte[] bytes = export;
        if (status != Activity.RESULT_OK || uri == null) {
            finish(result, bytes == null ? null : false, false);
        } else if (!ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) {
            finish(result, null, true);
        } else {
            writing = true;
            ContentResolver resolver = binding.getActivity().getApplicationContext().getContentResolver();
            IO.execute(() -> {
                try {
                    Object value = transfer(resolver, uri, bytes);
                    main.post(() -> finish(result, value, false));
                } catch (Exception error) {
                    main.post(() -> finish(result, null, true));
                }
            });
        }
        return true;
    }

    private void finish(MethodChannel.Result result, Object value, boolean failed) {
        if (result != pending) return;
        pending = null;
        writing = false;
        export = null;
        if (failed) result.error("file", "Backup transfer failed", null);
        else result.success(value);
    }

    private static Object transfer(ContentResolver resolver, Uri uri, byte[] bytes) throws Exception {
        if (bytes != null) {
            try (OutputStream out = resolver.openOutputStream(uri, "wt")) {
                out.write(bytes);
            }
            return true;
        }
        try (InputStream in = resolver.openInputStream(uri)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            int count;
            while ((count = in.read(buffer)) != -1) {
                if (count <= 0 || count > LIMIT - out.size()) throw new java.io.IOException();
                out.write(buffer, 0, count);
            }
            return out.toByteArray();
        }
    }
}
