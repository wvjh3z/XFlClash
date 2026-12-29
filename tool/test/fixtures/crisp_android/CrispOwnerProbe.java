package com.alaminkarno.flutter_crisp_chat;

/** JVM-only exercise of the exact owner policy, without an Android account or network. */
public final class CrispOwnerProbe implements CrispOwner.Store {
    String site, owner, token, lastReset;
    boolean failReset, failSave;
    int resets;
    public String site() { return site; }
    public String owner() { return owner; }
    public String token() { return token; }
    public void reset(String site, String token) {
        if (failReset) throw new IllegalStateException();
        if (!site.equals(this.site) || !token.equals(this.token)) throw new AssertionError();
        lastReset = token;
        resets++;
    }
    public void clear() { site = owner = token = null; }
    public void save(String site, String owner, String token) {
        if (failSave) throw new IllegalStateException();
        this.site = site;
        this.owner = owner;
        this.token = token;
    }
    public static void main(String[] args) throws Exception {
        CrispOwnerProbe s = new CrispOwnerProbe();
        String a = CrispOwner.acquire(s, "one", "a@example.invalid");
        if (a.equals(s.owner) || s.owner.contains("@")) throw new AssertionError();
        if (!a.equals(CrispOwner.acquire(s, "one", "a@example.invalid")) || s.resets != 0) throw new AssertionError();
        s.failReset = true;
        try {
            CrispOwner.acquire(s, "one", "b@example.invalid");
            throw new AssertionError();
        } catch (IllegalStateException expected) {
            if (!a.equals(s.token)) throw new AssertionError();
        }
        s.failReset = false;
        String b = CrispOwner.acquire(s, "one", "b@example.invalid");
        if (a.equals(b) || !a.equals(s.lastReset)) throw new AssertionError();
        CrispOwner.reset(s);
        if (s.token != null || !b.equals(s.lastReset)) throw new AssertionError();
        String again = CrispOwner.acquire(s, "one", "b@example.invalid");
        if (again.equals(b)) throw new AssertionError();
        String guest = CrispOwner.acquire(s, "one", "");
        if (guest.equals(again) || !guest.equals(CrispOwner.acquire(s, "one", ""))) throw new AssertionError();
        if (guest.equals(CrispOwner.acquire(s, "two", ""))) throw new AssertionError();
        s.failSave = true;
        try {
            CrispOwner.acquire(s, "two", "a@example.invalid");
            throw new AssertionError();
        } catch (IllegalStateException expected) {
            if (s.token != null) throw new AssertionError();
        }
    }
}
