package com.cakewallet.guardian_transfer;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ClipDescription;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PersistableBundle;
import java.io.IOException;
import java.security.SecureRandom;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Android side of channel "cake.guardian.transfer" (GuardianTransferPlugin.swift on iOS).
 * Available on Android 12+ with a hardware Keystore only (never on an emulator). The vault
 * logic is the pure-Java port in {@link Operations}; this class adds the Keystore, the encrypted
 * file, the device authentication and the system actions. "qr" is rendered in Dart on Android
 * and "photo" (decoding a QR image) is not offered there.
 */
public final class GuardianTransferPlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler {
    // One thread for every Keystore and vault operation, shared by all engines.
    private static final ExecutorService KEYS = Executors.newSingleThreadExecutor();
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final long CLIPBOARD_MILLIS = 300_000L;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final DeviceAuth auth = new DeviceAuth();
    private MethodChannel channel;
    private Context context;
    private Activity activity;
    private Runnable clearClipboard;

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "cake.guardian.transfer");
        channel.setMethodCallHandler(this);
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        if (clearClipboard != null) main.removeCallbacks(clearClipboard);
    }

    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding.getActivity();
        auth.attach(activity);
    }

    @Override public void onDetachedFromActivityForConfigChanges() { onDetachedFromActivity(); }

    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override public void onDetachedFromActivity() {
        activity = null;
        auth.detach();
    }

    private static String text(MethodCall call) {
        Object args = call.arguments;
        Object value = args instanceof Map ? ((Map<?, ?>) args).get("text") : null;
        return value instanceof String && Transfer.utf8Length((String) value) <= Transfer.MAX_TEXT
                ? (String) value : null;
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        String method = call.method;
        if ("available".equals(method)) {
            KEYS.execute(() -> {
                boolean available = RecipientKeys.available();
                main.post(() -> result.success(available));
            });
            return;
        }
        if ("endSession".equals(method)) {
            DeviceAuth.endSession();
            result.success(null);
            return;
        }
        if ("wipe".equals(method)) {
            // Works on every Android version, so a duress wipe never depends on availability.
            KEYS.execute(() -> {
                DeviceAuth.endSession();
                boolean clean;
                try {
                    VaultStore store = new VaultStore(context);
                    clean = store.locked(() -> store.wipe() & RecipientKeys.wipeAll());
                } catch (Exception e) {
                    clean = false;
                }
                boolean done = clean;
                main.post(() -> {
                    if (done) result.success(null);
                    else result.error("storage", null, null);
                });
            });
            return;
        }
        if (Build.VERSION.SDK_INT < 31) {
            // As iOS before 17: everything but "available" is unsupported.
            result.error("unsupported", null, null);
            return;
        }
        switch (method) {
            case "authorize": {
                Object args = call.arguments;
                Object requested = args instanceof Map ? ((Map<?, ?>) args).get("reason") : null;
                String reason = requested instanceof String && !((String) requested).isEmpty()
                        && ((String) requested).length() <= 120
                        ? (String) requested : "Access Offline Guardians";
                auth.prompt(reason, outcome -> {
                    if (outcome == DeviceAuth.Outcome.GRANTED) {
                        DeviceAuth.startSession();
                        result.success(true);
                    } else if (outcome == DeviceAuth.Outcome.NO_CREDENTIAL) {
                        // Without a screen lock the system cannot ask: let the app say so.
                        result.error("passcodeNotSet", null, null);
                    } else {
                        result.success(false);
                    }
                });
                return;
            }
            case "copy":
                copy(call, result);
                return;
            case "openLink": {
                String link = text(call);
                if (link == null) {
                    result.error("invalid", null, null);
                } else if (!link.startsWith("cupcake-guardian://import/")) {
                    result.success(false);
                } else {
                    result.success(open(link));
                }
                return;
            }
            default:
                break;
        }
        if (!Operations.handles(method)) {
            // "qr" and "photo" included: see the class comment.
            result.notImplemented();
            return;
        }
        Map<String, Object> args = new HashMap<>();
        if (call.arguments instanceof Map) {
            for (Map.Entry<?, ?> entry : ((Map<?, ?>) call.arguments).entrySet()) {
                if (entry.getKey() instanceof String) args.put((String) entry.getKey(), entry.getValue());
            }
        }
        KEYS.execute(() -> {
            try {
                VaultStore store = new VaultStore(context);
                Operations operations = new Operations(new RecipientKeys(RANDOM), store, auth,
                        System::currentTimeMillis, RANDOM);
                Object value = store.locked(() -> operations.run(method, args));
                main.post(() -> {
                    result.success(value);
                    // The codec has copied a recovered share; clear ours.
                    if (value instanceof byte[]) Hpke.zero((byte[]) value);
                });
            } catch (Exception error) {
                String code = code(error);
                String detail = error instanceof Transfer.Failure ? ((Transfer.Failure) error).detail : null;
                main.post(() -> result.error(code, null, detail));
            }
        });
    }

    private static String code(Exception error) {
        if (error instanceof Transfer.Failure) return ((Transfer.Failure) error).code;
        if (error instanceof DeviceAuth.Denied || DeviceAuth.notAuthenticated(error)) return "authentication";
        if (error instanceof RecipientKeys.Unavailable) return "unavailable";
        if (error instanceof VaultModel.Corrupt || error instanceof IOException) return "storage";
        // Everything else, as CryptoKit errors on iOS: an AEAD failure, an invalid point, or
        // KeyPermanentlyInvalidatedException (screen lock removed, so the key is gone).
        return "deviceOperation";
    }

    private void copy(MethodCall call, MethodChannel.Result result) {
        String value = text(call);
        ClipboardManager clipboard = context.getSystemService(ClipboardManager.class);
        if (value == null || clipboard == null) {
            result.error("invalid", null, null);
            return;
        }
        ClipData clip = ClipData.newPlainText("Guardian", value);
        if (Build.VERSION.SDK_INT >= 33) {
            // Not shown in the clipboard preview (iOS: local only, no Universal Clipboard).
            PersistableBundle extras = new PersistableBundle();
            extras.putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true);
            clip.getDescription().setExtras(extras);
        }
        clipboard.setPrimaryClip(clip);
        // iOS expires the item after 300 s. Android has no expiry: clear it then if it is still
        // ours and readable (only while this process lives; Android hides the clipboard from
        // apps in the background).
        if (clearClipboard != null) main.removeCallbacks(clearClipboard);
        clearClipboard = () -> {
            try {
                ClipData current = clipboard.getPrimaryClip();
                if (current != null && current.getItemCount() == 1
                        && value.contentEquals(String.valueOf(current.getItemAt(0).getText()))) {
                    clipboard.clearPrimaryClip();
                }
            } catch (RuntimeException ignored) {
                // Nothing to clear.
            }
        };
        main.postDelayed(clearClipboard, CLIPBOARD_MILLIS);
        result.success(null);
    }

    private boolean open(String link) {
        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(link));
        Activity current = activity;
        try {
            if (current != null) {
                current.startActivity(intent);
            } else {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                context.startActivity(intent);
            }
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }
}
