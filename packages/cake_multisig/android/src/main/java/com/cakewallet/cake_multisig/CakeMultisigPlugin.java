package com.cakewallet.cake_multisig;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodChannel;

public final class CakeMultisigPlugin implements FlutterPlugin, ActivityAware {
    private static final ExecutorService KEYS = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Documents documents = new Documents();
    private MethodChannel keys, files;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        Context context = binding.getApplicationContext();
        keys = new MethodChannel(binding.getBinaryMessenger(), "cake_multisig/keystore");
        files = new MethodChannel(binding.getBinaryMessenger(), "cake_multisig/files");
        files.setMethodCallHandler(documents);
        keys.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "available": case "exists": case "create": case "unlock": case "wipe":
                    break;
                default: result.notImplemented(); return;
            }
            KEYS.execute(() -> {
                try {
                    Object value = KeyStoreBridge.run(context, call.method);
                    main.post(() -> result.success(value));
                } catch (KeyStoreBridge.Failure error) {
                    main.post(() -> result.error(error.getMessage(), "Key operation refused", null));
                } catch (LinkageError error) {
                    main.post(() -> result.error("unavailable", "Native runtime unavailable", null));
                } catch (Exception error) {
                    main.post(() -> result.error("storage", "Keystore operation failed", null));
                }
            });
        });
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        documents.detach(true);
        files.setMethodCallHandler(null);
        keys.setMethodCallHandler(null);
    }
    @Override public void onAttachedToActivity(ActivityPluginBinding binding) { documents.attach(binding); }
    @Override public void onDetachedFromActivityForConfigChanges() { documents.detach(false); }
    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        documents.attach(binding);
    }
    @Override public void onDetachedFromActivity() { documents.detach(true); }
}
