package com.alaminkarno.flutter_crisp_chat;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.os.Looper;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import android.view.View;
import androidx.activity.ComponentActivity;
import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import javax.crypto.KeyGenerator;
import javax.crypto.Mac;
import javax.crypto.SecretKey;
import im.crisp.sdk.api.Crisp;
import im.crisp.sdk.api.CrispConfig;
import im.crisp.sdk.api.controller.CrispSessionController;
import im.crisp.sdk.api.controller.chatbox.CrispEventCallbacks;
import im.crisp.sdk.api.notification.CrispNotifications;
import im.crisp.sdk.model.Company;
import im.crisp.sdk.model.Message;
import im.crisp.sdk.ui.CrispChatboxView;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Android-only bridge for the operations used by XFlClash. All state is main-thread confined. */
public final class FlutterCrispChatPlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private static final String REQUEST = "xb.crisp.request";
    private static final String OWNER = "owner";
    private static final String SESSION = "nonce";
    private static final String WEBSITE = "website";
    private static final String[] ACCOUNT_FIELDS = {"Email", "Plan", "Expires", "Traffic"};
    private static Launch active;
    private static boolean warmed;
    private static boolean warming;
    private static boolean warmFailed;
    private Context context;
    private Activity activity;
    private MethodChannel channel;
    private boolean webViewFailed;

    private static final class Launch {
        final FlutterCrispChatPlugin plugin;
        final String request = UUID.randomUUID().toString();
        final CrispConfig config;
        final boolean account;
        WeakReference<ChatActivity> screen = new WeakReference<>(null);
        String sessionId;

        Launch(FlutterCrispChatPlugin plugin, CrispConfig config, boolean account) {
            this.plugin = plugin;
            this.config = config;
            this.account = account;
        }
    }

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "flutter_crisp_chat");
        channel.setMethodCallHandler(this);
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        if (active != null && active.plugin == this) close();
        channel.setMethodCallHandler(null);
        channel = null;
        activity = null;
        context = null;
    }

    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding.getActivity();
    }
    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }
    @Override public void onDetachedFromActivityForConfigChanges() { activity = null; }
    @Override public void onDetachedFromActivity() { activity = null; }

    private static void close() {
        Launch previous = active;
        active = null;
        if (previous == null) return;
        ChatActivity chat = previous.screen.get();
        if (chat != null) {
            chat.getWindow().getDecorView().setVisibility(View.INVISIBLE);
            if (chat.chat != null) chat.chat.onDestroy();
            chat.finish();
        }
    }

    private void preheat() {
        if (warmed || warming || activity == null) return;
        warming = true;
        Looper.myQueue().addIdleHandler(() -> {
            warming = false;
            if (activity == null || activity.isFinishing() || activity.isDestroyed()
                    || !activity.hasWindowFocus() || active != null) return false;
            try {
                Crisp.INSTANCE.preheat(context, true);
                warmed = true;
            } catch (RuntimeException | LinkageError ignored) {
                warmFailed = true;
                // Optional warm-up; opening still attempts normal initialization.
            }
            return false;
        });
    }

    // The local preferences hold only a random nonce. A copy of the nonce
    // alone must not be sufficient to open the corresponding conversation.
    private static String continuityId(String nonce) {
        final String alias = "xb_crisp_continuity_v3";
        try {
            KeyStore keys = KeyStore.getInstance("AndroidKeyStore");
            keys.load(null);
            SecretKey key = (SecretKey) keys.getKey(alias, null);
            if (key == null) {
                KeyGenerator generator = KeyGenerator.getInstance(
                    KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore");
                generator.init(new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                    .setDigests(KeyProperties.DIGEST_SHA256).build());
                key = generator.generateKey();
            }
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(key);
            return Base64.encodeToString(mac.doFinal(nonce.getBytes(StandardCharsets.UTF_8)),
                Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING);
        } catch (GeneralSecurityException | java.io.IOException error) {
            throw new IllegalStateException("Chat identity unavailable");
        }
    }

    private final class OwnerStore implements CrispOwner.Store {
        private final SharedPreferences store =
            context.getSharedPreferences("xb_crisp_owner_v3", Context.MODE_PRIVATE);
        public String site() { return store.getString(WEBSITE, null); }
        public String owner() { return store.getString(OWNER, null); }
        public String token() { return store.getString(SESSION, null); }
        public void reset(String site, String token) {
            new CrispSessionController(context, new CrispConfig(site, continuityId(token))).getSession().reset();
        }
        public void clear() {
            if (!store.edit().clear().commit()) throw new IllegalStateException();
        }
        public void save(String site, String owner, String token) {
            if (!store.edit().putString(OWNER, owner).putString(WEBSITE, site)
                    .putString(SESSION, token).commit()) throw new IllegalStateException();
        }
    }

    private static String required(Map<?, ?> values, String key) {
        Object value = values.get(key);
        if (!(value instanceof String) || ((String) value).trim().isEmpty()) {
            throw new IllegalArgumentException();
        }
        return (String) value;
    }

    private void open(Map<?, ?> args) throws Exception {
        Activity host = activity;
        if (host == null || host.isFinishing() || host.isDestroyed()) throw new IllegalStateException();
        String site = required(args, "websiteId");
        boolean account = Boolean.TRUE.equals(args.get("account"));
        Map<?, ?> fields = (Map<?, ?>) args.get("fields");
        Map<String, Object> data = new HashMap<>();
        data.put("Source", required(fields, "Source"));
        if (account) {
            for (String key : ACCOUNT_FIELDS) data.put(key, required(fields, key));
            data.put("client_ip", "");
        }
        String email = account ? ((String) data.get("Email")).trim() : "";
        close();
        webViewFailed = false;
        Crisp.INSTANCE.setLogLevel(Integer.MAX_VALUE);
        String nonce = CrispOwner.acquire(new OwnerStore(), site, email);
        CrispConfig config = new CrispConfig(site, continuityId(nonce));
        CrispNotifications.setEnabled(context, site, false);
        CrispSessionController controller = new CrispSessionController(context, config);
        if (account) {
            controller.getUser().setEmail(email);
            controller.getUser().setNickname(required(args, "nickname"));
            Object country = args.get("country");
            if (country instanceof String && ((String) country).matches("[A-Za-z]{2}")) {
                controller.getUser().setCompany(new Company("", null, null, null,
                    new Company.Geolocation(null, (String) country)));
            }
        }
        controller.getSession().setSegments(Collections.singletonList("Android"), true);
        // One merged write. The SDK persists pending setters and deduplicates by field.
        controller.getSession().setData(data);
        Launch launch = new Launch(this, config, account);
        active = launch;
        host.startActivity(new Intent(host, ChatActivity.class).putExtra(REQUEST, launch.request));
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "preheat":
                    preheat();
                    break;
                case "diagnosticHints":
                    Map<String, Object> hints = new HashMap<>();
                    hints.put("warm", warmed ? "ready" : warmFailed ? "failed" : "skipped");
                    if (android.os.Build.VERSION.SDK_INT >= 26) {
                        android.content.pm.PackageInfo provider =
                                android.webkit.WebView.getCurrentWebViewPackage();
                        if (provider != null && provider.versionName != null) {
                            String major = provider.versionName.split("\\.", 2)[0];
                            if (major.matches("[0-9]{1,3}")) hints.put("major", Integer.parseInt(major));
                        }
                    }
                    result.success(hints);
                    return;
                case "registerCrispEventListener":
                case "unregisterCrispEventListener":
                    break; // The view owns its callbacks.
                case "openCrispChat":
                    open((Map<?, ?>) call.arguments);
                    break;
                case "getSessionIdentifier":
                    if (webViewFailed) {
                        result.error("WEBVIEW_UNAVAILABLE", "WebView unavailable", null);
                    } else if (active == null || active.plugin != this) {
                        result.error("CHAT_CLOSED", "Chat closed", null);
                    } else {
                        result.success(active.sessionId);
                    }
                    return;
                case "setSessionString":
                    if (active == null || active.plugin != this || !active.account ||
                        active.sessionId == null || !active.sessionId.equals(call.argument("sessionId")) ||
                        !"client_ip".equals(call.argument("key")) || !(call.argument("value") instanceof String)) {
                        result.error("STALE_SESSION", "Session unavailable", null);
                        return;
                    }
                    new CrispSessionController(context, active.config).getSession().setData(
                        Collections.singletonMap("client_ip", call.argument("value")));
                    break;
                case "dismissCrispChat":
                    if (active != null && active.plugin == this) close();
                    break;
                case "resetCrispChatSession":
                    close();
                    OwnerStore store = new OwnerStore();
                    if (store.token() != null) CrispOwner.reset(store);
                    break;
                default:
                    result.notImplemented();
                    return;
            }
            result.success(null);
        } catch (Exception | LinkageError error) {
            if ("openCrispChat".equals(call.method)) close();
            result.error("CRISP_UNAVAILABLE", "Chat unavailable", null);
        }
    }

    /** A restored intent is unusable without the matching live Flutter session. */
    public static final class ChatActivity extends ComponentActivity implements CrispEventCallbacks {
        private Launch launch;
        private CrispChatboxView chat;

        @Override protected void onCreate(Bundle state) {
            super.onCreate(state);
            launch = active;
            if (launch == null || !launch.request.equals(getIntent().getStringExtra(REQUEST))) {
                finish();
                return;
            }
            launch.screen = new WeakReference<>(this);
            launch.sessionId = null;
            try {
                chat = new CrispChatboxView(this);
                chat.enableEdgeToEdge();
                chat.getController().addEventCallbacks(this);
                setContentView(chat);
                chat.load(launch.config);
            } catch (RuntimeException | LinkageError error) {
                launch.plugin.webViewFailed = true;
                active = null;
                finish();
            }
        }

        @Override public void onSessionLoaded(String id) {
            if (active != launch || launch.screen.get() != this || isFinishing()) return;
            launch.sessionId = null;
            // The page can load before a pending reset or queued setters settle.
            chat.getController().getSession().getIdentifier(current -> {
                if (active != launch || launch.screen.get() != this || isFinishing()
                        || current == null || current.isEmpty() || !current.equals(id)) return;
                launch.sessionId = current;
                launch.plugin.channel.invokeMethod("onCrispEvent", Collections.singletonMap("type", "sessionLoaded"));
            });
        }
        @Override public void onChatOpened() {}
        @Override public void onChatClosed() {}
        @Override public void onMessageSent(Message message) {}
        @Override public void onMessageReceived(Message message) {}

        @Override protected void onDestroy() {
            if (launch != null && launch.screen.get() == this) {
                launch.screen.clear();
                launch.sessionId = null;
                if (active == launch && !isChangingConfigurations()) active = null;
            }
            super.onDestroy();
        }
    }
}
