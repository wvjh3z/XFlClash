package com.alaminkarno.flutter_crisp_chat;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.UUID;

/** Per-installation continuity. No panel token or account-derived token goes to Crisp. */
final class CrispOwner {
    interface Store {
        String site();
        String owner();
        String token();
        void reset(String site, String token);
        void save(String site, String owner, String token);
        void clear();
    }

    static void reset(Store store) {
        String site = store.site();
        String token = store.token();
        if (site != null && token != null) store.reset(site, token);
        store.clear();
    }

    static String acquire(Store store, String site, String email) throws Exception {
        byte[] key = (site + "\n" + email).getBytes(StandardCharsets.UTF_8);
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(key);
        StringBuilder local = new StringBuilder(64);
        for (byte b : digest) {
            local.append(Character.forDigit((b & 255) >>> 4, 16));
            local.append(Character.forDigit(b & 15, 16));
        }
        String owner = local.toString();
        String token = store.token();
        if (token != null && !token.isEmpty() && site.equals(store.site()) && owner.equals(store.owner())) {
            return token;
        }
        // Reset may be deferred until a WebView is online. Don't rely on it
        // completing before another account opens the chat.
        reset(store);
        token = UUID.randomUUID().toString();
        store.save(site, owner, token);
        return token;
    }
}
