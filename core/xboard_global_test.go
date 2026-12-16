package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/constant"
)

func globalTestPolicy(t *testing.T) string {
	t.Helper()
	data, err := os.ReadFile("testdata/xboard_global.yaml")
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func TestXboardGlobalRuntimeProfile(t *testing.T) {
	const profile = `proxies:
  - &server {name: "剩余流量 2GB", type: socks5, server: 127.0.0.1, port: 1080}
  - {<<: *server, name: Z}
  - {<<: *server, name: A}
  - {name: local, type: direct}
proxy-groups:
  - {name: manual, type: select, proxies: [DIRECT, REJECT, A]}
rules: ["MATCH,manual"]
`
	policy := globalTestPolicy(t)
	for _, tc := range []struct {
		name, source, overlay string
		want                  []string
	}{
		{"static", profile, policy, []string{"Z", "A"}},
		{"blank", strings.Replace(profile, "name: Z", "name: '   '", 1), policy, []string{"A"}},
		{"empty", "proxies: []", policy, []string{"REJECT"}},
		{"filtered", "proxies: [{name: local, type: direct}]", policy, []string{"REJECT"}},
		{"custom", "proxy-groups: [{name: GLOBAL, type: select, proxies: [DIRECT, REJECT]}]", policy, []string{"DIRECT", "REJECT"}},
		{"unmanaged", "proxies: []", "{}", []string{"DIRECT", "REJECT"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := writeBaseProfile(t, tc.source)
			running := filepath.Join(t.TempDir(), "config.yaml")
			cfg, err := loadConfigWithBase(&SetupBase{Path: path, Overlay: tc.overlay}, running)
			if err != nil {
				t.Fatal(err)
			}
			group := cfg.Proxies["GLOBAL"].Adapter().(interface {
				Now() string
				ForceSet(string)
			})
			got := clientGroupMembers(t, cfg.Proxies["GLOBAL"])
			if !reflect.DeepEqual(got, tc.want) || group.Now() != tc.want[0] {
				t.Fatalf("members=%v now=%s, want %v", got, group.Now(), tc.want)
			}
			if tc.source == profile {
				for _, old := range []string{"DIRECT", "REJECT", "removed", "manual"} {
					group.ForceSet(old)
					if group.Now() != "Z" {
						t.Fatalf("stale %s -> %s", old, group.Now())
					}
				}
				group.ForceSet("A")
				if group.Now() != "A" || cfg.Proxies["manual"].Adapter().(interface{ Now() string }).Now() != "DIRECT" {
					t.Fatal("lost valid choice or changed rule group")
				}
			}
			original, err := os.ReadFile(path)
			if err != nil || string(original) != tc.source {
				t.Fatal("source profile changed")
			}
			raw, err := readRawConfig(running)
			if err != nil || (tc.name != "unmanaged" && len(raw.ProxyGroup) == 0) {
				t.Fatalf("runtime profile missing groups: %v", err)
			}
		})
	}
}

func clientGroupMembers(t *testing.T, proxy constant.Proxy) []string {
	t.Helper()
	data, err := groupView(proxy)
	if err != nil {
		t.Fatal(err)
	}
	var view struct{ All []string }
	if err := json.Unmarshal(data, &view); err != nil {
		t.Fatal(err)
	}
	return view.All
}

func TestXboardGlobalStaticReservedName(t *testing.T) {
	const source = `proxies:
  - &server {name: GLOBAL, type: socks5, server: 127.0.0.1, port: 1080}
  - {<<: *server, name: GLOBAL (全局)}
  - {<<: *server, name: chain, dialer-proxy: GLOBAL}
proxy-groups:
  - {name: manual, type: select, proxies: &refs [DIRECT, GLOBAL], default-selected: GLOBAL}
  - {name: other, type: select, proxies: *refs}
rules: ["MATCH,manual"]
`
	path := writeBaseProfile(t, source)
	running := filepath.Join(t.TempDir(), "config.yaml")
	if _, err := loadConfigWithBase(&SetupBase{Path: path, Overlay: globalTestPolicy(t)}, running); err != nil {
		t.Fatal(err)
	}
	cfg, err := loadConfig(running)
	if err != nil {
		t.Fatal(err)
	}
	const alias = "GLOBAL (全局)·2"
	for group, want := range map[string][]string{"GLOBAL": {alias, "GLOBAL (全局)", "chain"}, "manual": {"DIRECT", alias}, "other": {"DIRECT", alias}} {
		if got := clientGroupMembers(t, cfg.Proxies[group]); !reflect.DeepEqual(got, want) {
			t.Fatalf("%s: %v want %v", group, got, want)
		}
	}
	if cfg.Proxies["chain"].ProxyInfo().DialerProxy != alias || cfg.Proxies["manual"].Adapter().(interface{ Now() string }).Now() != alias {
		t.Fatal("lost static reference")
	}
	if data, err := os.ReadFile(path); err != nil || string(data) != source {
		t.Fatal("source profile changed")
	}
}
