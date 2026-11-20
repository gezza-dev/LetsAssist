package tailcat

import (
	"context"
	"encoding/base64"
	"errors"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/LetsAssistProject/letsassist/pkg/proxy"
	tc "github.com/tailscale/tailcat"
	"tailscale.com/derp/derphttp"
	"tailscale.com/envknob"
	"tailscale.com/feature"
	"tailscale.com/feature/buildfeatures"
	"tailscale.com/net/netmon"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"
	"tailscale.com/types/logger"
)

var (
	proxyHookMu sync.RWMutex
	activeProxy atomic.Pointer[url.URL]
)

// Tailscale hooks are single-assignment. The installed functions read the
// current scope, and direct sessions keep the process's existing environment.
func init() {
	if buildfeatures.HasUseProxy && !feature.HookProxyFromEnvironment.IsSet() && !feature.HookProxyGetAuthHeader.IsSet() {
		feature.HookProxyFromEnvironment.Set(func(*http.Request) (*url.URL, error) {
			return activeProxy.Load(), nil
		})
		feature.HookProxyGetAuthHeader.Set(func(target *url.URL) (string, error) {
			current := activeProxy.Load()
			if current == nil || target == nil || current.Host != target.Host {
				return "", nil
			}
			password, _ := current.User.Password()
			return "Basic " + base64.StdEncoding.EncodeToString([]byte(current.User.Username()+":"+password)), nil
		})
		proxyHooksInstalled = true
	}
}

var proxyHooksInstalled bool

type activeProxyScope struct {
	adapter *proxy.LocalAdapter
	restore func()
	once    sync.Once
}

func (s *activeProxyScope) Close() {
	if s == nil {
		return
	}
	s.once.Do(func() {
		if s.adapter == nil {
			proxyHookMu.RUnlock()
			return
		}
		s.restore()
		s.adapter.Close()
		proxyHookMu.Unlock()
	})
}

// Proxied endpoints own Tailscale's process-wide settings for their lifetime.
// Direct endpoints can coexist with each other.
func acquireProxyScope(cfg proxy.Config) (*activeProxyScope, error) {
	if !cfg.RequiresRelay() {
		if !proxyHookMu.TryRLock() {
			return nil, errors.New("Tailcat proxy settings are in use")
		}
		return &activeProxyScope{}, nil
	}
	if !proxyHooksInstalled {
		return nil, errors.New("Tailcat proxy build feature unavailable")
	}
	if !proxyHookMu.TryLock() {
		return nil, errors.New("Tailcat network settings are in use")
	}
	adapter, err := proxy.NewTailcatAdapterWithConfig(cfg)
	if err != nil {
		proxyHookMu.Unlock()
		return nil, err
	}
	token := adapter.Token()
	proxyURL := adapter.ProxyURL()
	if token == "" || proxyURL == nil {
		adapter.Close()
		proxyHookMu.Unlock()
		return nil, errors.New("invalid Tailcat local proxy adapter credentials")
	}

	knobs := map[string]string{
		"TS_DEBUG_ALWAYS_USE_DERP":  "true",
		"TS_DEBUG_OMIT_LOCAL_ADDRS": "true",
		"TS_DEBUG_USE_DERP_HTTP":    "false",
		"TS_DEBUG_USE_DERP_ADDR":    "",
		"TS_DEBUG_NEVER_DIRECT_UDP": "true",
	}
	previous := make(map[string]string, len(knobs))
	for name, value := range knobs {
		previous[name] = envknob.String(name)
		envknob.Setenv(name, value)
	}
	activeProxy.Store(proxyURL)
	originalHTTPClient := http.DefaultClient
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.Proxy = http.ProxyURL(proxyURL)
	http.DefaultClient = &http.Client{
		Transport: tr,
		CheckRedirect: func(req *http.Request, _ []*http.Request) error {
			if req.URL.Scheme != "https" {
				return errors.New("Tailcat DERP map requires HTTPS")
			}
			return nil
		},
	}

	return &activeProxyScope{adapter: adapter, restore: func() {
		activeProxy.Store(nil)
		http.DefaultClient = originalHTTPClient
		tr.CloseIdleConnections()
		for name, value := range previous {
			envknob.Setenv(name, value)
		}
	}}, nil
}

// FilterProxyRegion filters a DERPRegion to HTTPS port-443 nodes with STUN/ICMP disabled,
// matching native/tailcat/proxy.go's proxyRegion logic byte-for-byte.
func FilterProxyRegion(region *tailcfg.DERPRegion) *tailcfg.DERPRegion {
	if region == nil {
		return nil
	}
	copyRegion := *region
	copyRegion.Nodes = nil
	for _, node := range region.Nodes {
		if node == nil || node.STUNOnly || (node.DERPPort != 0 && node.DERPPort != 443) ||
			node.HostName == "" || strings.ContainsFunc(node.HostName, func(c rune) bool {
			return !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' ||
				c >= '0' && c <= '9' || c == '.' || c == '-')
		}) {
			continue
		}
		copyNode := *node
		copyNode.STUNPort = -1
		copyNode.InsecureForTests = false
		copyRegion.Nodes = append(copyRegion.Nodes, &copyNode)
	}
	if len(copyRegion.Nodes) == 0 {
		return nil
	}
	return &copyRegion
}

func reachableProxyRegion(ctx context.Context, regions []*tailcfg.DERPRegion) (*tailcfg.DERPRegion, error) {
	for _, region := range regions {
		region = FilterProxyRegion(region)
		if region == nil {
			continue
		}
		probe := derphttp.NewRegionClient(
			key.NewNode(),
			logger.Discard,
			netmon.NewStatic(),
			func() *tailcfg.DERPRegion { return region },
		)
		_, conn, _, err := probe.DialRegionTLS(ctx, region)
		if conn != nil {
			_ = conn.Close()
		}
		probe.Close()
		if err == nil {
			return region, nil
		}
		if ctx.Err() != nil {
			break
		}
	}
	return nil, errors.New("no DERP relay reachable through the proxy")
}

func proxyServerRegion(ctx context.Context) (*tailcfg.DERPRegion, error) {
	m, err := tc.FetchDERPMap(ctx, tc.ExpandForServer)
	if err != nil {
		return nil, err
	}
	var ids []tailcfg.DERPRegionID
	for id, region := range m.Regions {
		if region != nil && !region.Avoid && !region.NoMeasureNoHome {
			ids = append(ids, id)
		}
	}
	slices.Sort(ids)
	regions := make([]*tailcfg.DERPRegion, 0, len(ids))
	for _, id := range ids {
		regions = append(regions, m.Regions[id])
	}
	return reachableProxyRegion(ctx, regions)
}

func proxyClientAddress(ctx context.Context, address tc.Addr) (tc.Addr, error) {
	info, err := tc.ParseAddr(address)
	if err != nil {
		return "", err
	}
	region, err := reachableProxyRegion(ctx, info.Region)
	if err != nil {
		return "", err
	}
	info.Region = []*tailcfg.DERPRegion{region}
	info.RegionID = 0
	return info.Addr(), nil
}
