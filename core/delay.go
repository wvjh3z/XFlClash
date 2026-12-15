package core

import (
	"context"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/metacubex/mihomo/common/utils"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

const (
	delayTestConcurrency    = 50
	defaultTestURL          = "https://www.gstatic.com/generate_204"
	defaultDelayTestTimeout = 5 * time.Second
	fixedDelayTestTimeout   = 15 * time.Second
)

var (
	delayTestSlots     = make(slots, delayTestConcurrency)
	anyDelayTestStatus utils.IntRanges[uint16]

	testURL                 atomic.Pointer[string]
	missingDelayTestProxyAt atomic.Int64
)

func setTestURL(url string) {
	if url == "" {
		return
	}
	constant.DefaultTestURL = url
	testURL.Store(&url)
}

func currentTestURL() string {
	if url := testURL.Load(); url != nil && *url != "" {
		return *url
	}
	return defaultTestURL
}

const (
	delayTimedOut int32 = -1
	delayFailed   int32 = -2
)

func delayValue(delay uint16, timedOut bool) int32 {
	switch {
	// A second HEAD can exhaust the deadline after the first succeeded.
	// The callback and the direct reply must agree even for a positive delay.
	case timedOut:
		return delayTimedOut
	case delay > 0:
		return int32(delay)
	default:
		return delayFailed
	}
}

// Brand probes use a fixed budget regardless of saved or provider timeouts.
func manualDelayTimeout(params *TestDelayParams, name, url string) time.Duration {
	if params.Fixed {
		return fixedDelayTestTimeout
	}
	if timeout, configured := configuredTestTimeout(name, url); configured {
		return timeout
	}
	return timeoutFromMillis(params.Timeout, defaultDelayTestTimeout)
}

// URLTest reports to the process-wide hook before returning to its caller.
// Only the direct reply has a request owner. Concurrent probes for the same
// target share the suppression window, including any overlapping health check.
type probeTarget struct{ name, url string }

var fixedProbes = struct {
	sync.Mutex
	active map[probeTarget]int
}{active: make(map[probeTarget]int)}

func holdFixedProbe(target probeTarget) func() {
	fixedProbes.Lock()
	fixedProbes.active[target]++
	fixedProbes.Unlock()
	return func() {
		fixedProbes.Lock()
		defer fixedProbes.Unlock()
		fixedProbes.active[target]--
		if fixedProbes.active[target] == 0 {
			delete(fixedProbes.active, target)
		}
	}
}

func hasFixedProbe(target probeTarget) bool {
	fixedProbes.Lock()
	defer fixedProbes.Unlock()
	return fixedProbes.active[target] != 0
}

// A name the tunnel does not know is what an apply that fell back to the
// default config looks like: every node of the profile fails its test. Say so
// once a second, not once per node, so the log names the real failure.
func reportMissingDelayTestProxy(name string) {
	now := time.Now().UnixNano()
	last := missingDelayTestProxyAt.Load()
	if last != 0 && now-last < int64(time.Second) {
		return
	}
	if !missingDelayTestProxyAt.CompareAndSwap(last, now) {
		return
	}
	logError("delay test: %q is not part of the applied config", name)
}

// A nil answer means the test never got a slot, which says nothing about the proxy.
func handleTestDelay(params *TestDelayParams) *Delay {
	url := params.TestUrl
	if url == "" {
		url = currentTestURL()
	}
	result := &Delay{Name: params.ProxyName, Url: url, Value: delayFailed}

	proxy := lookupProxy(params.ProxyName)
	if proxy == nil {
		reportMissingDelayTestProxy(params.ProxyName)
		return result
	}

	timeout := manualDelayTimeout(params, proxy.Name(), url)
	result.Timeout = timeout.Milliseconds()
	if !delayTestSlots.acquireWithin(context.Background(), timeout) {
		return nil
	}
	defer delayTestSlots.release()

	if params.Fixed {
		release := holdFixedProbe(probeTarget{proxy.Name(), url})
		defer release()
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	delay, err := proxy.URLTest(ctx, url, anyDelayTestStatus)
	if err != nil {
		delay = 0
	}
	result.Value = delayValue(delay, ctx.Err() != nil)
	return result
}

type testTimeoutProvider interface {
	TestTimeout(url string) (time.Duration, bool)
}

// The longest stands, so no scheduled check passes a node the manual test fails.
func configuredTestTimeout(name, url string) (time.Duration, bool) {
	var longest time.Duration
	for _, pd := range tunnel.ProvidersSnapshot() {
		timed, ok := pd.(testTimeoutProvider)
		if !ok {
			continue
		}
		timeout, ok := timed.TestTimeout(url)
		if !ok || timeout <= longest {
			continue
		}
		if slices.ContainsFunc(pd.Proxies(), func(p constant.Proxy) bool { return p.Name() == name }) {
			longest = timeout
		}
	}
	return longest, longest > 0
}
