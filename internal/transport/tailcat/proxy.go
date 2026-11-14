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
	proxyHookMu     sync.Mutex
	origHTTPClient  = http.DefaultClient
)

type activeProxyScope struct {
	adapter *proxy.LocalAdapter
	once    sync.Once
}

func (s *activeProxyScope) Close() {
	if s == nil {
		return
	}
	s.once.Do(func() {
		resetTailscaleProxyGlobals()
		if s.adapter != nil {
			s.adapter.Close()
		}
		proxyHookMu.Unlock()
	})
}

func resetTailscaleProxyGlobals() {
	envknob.Setenv("TS_DEBUG_ALWAYS_USE_DERP", "")
	envknob.Setenv("TS_DEBUG_OMIT_LOCAL_ADDRS", "")
	envknob.Setenv("TS_DEBUG_USE_DERP_HTTP", "")
	envknob.Setenv("TS_DEBUG_USE_DERP_ADDR", "")
	envknob.Setenv("TS_DEBUG_NEVER_DIRECT_UDP", "")
	feature.HookProxyFromEnvironment.Set(nil)
	feature.HookProxyGetAuthHeader.Set(nil)
	http.DefaultClient = origHTTPClient
}

// acquireProxyScope opens an authenticated 127.0.0.1 HTTP CONNECT LocalAdapter over pkg/proxy
// and locks Tailscale's global envknobs & proxy hooks for the lifetime of the Tailcat session.
func acquireProxyScope(cfg proxy.Config) (*activeProxyScope, error) {
	if !buildfeatures.HasUseProxy {
		return nil, errors.New("Tailcat proxy build feature unavailable")
	}
	adapter, err := proxy.NewTailcatAdapterWithConfig(cfg)
	if err != nil {
		return nil, err
	}
	token := adapter.Token()
	proxyURL := adapter.ProxyURL()
	if token == "" || proxyURL == nil {
		adapter.Close()
		return nil, errors.New("invalid Tailcat local proxy adapter credentials")
	}

	proxyHookMu.Lock()
	envknob.Setenv("TS_DEBUG_ALWAYS_USE_DERP", "true")
	envknob.Setenv("TS_DEBUG_OMIT_LOCAL_ADDRS", "true")
	envknob.Setenv("TS_DEBUG_USE_DERP_HTTP", "false")
	envknob.Setenv("TS_DEBUG_USE_DERP_ADDR", "")
	envknob.Setenv("TS_DEBUG_NEVER_DIRECT_UDP", "true")

	proxyForRequest := http.ProxyURL(proxyURL)
	feature.HookProxyFromEnvironment.Set(proxyForRequest)
	feature.HookProxyGetAuthHeader.Set(func(*url.URL) (string, error) {
		return "Basic " + base64.StdEncoding.EncodeToString([]byte("letsassist:"+token)), nil
	})
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.Proxy = proxyForRequest
	http.DefaultClient = &http.Client{
		Transport: tr,
		CheckRedirect: func(req *http.Request, _ []*http.Request) error {
			if req.URL.Scheme != "https" {
				return errors.New("Tailcat DERP map requires HTTPS")
			}
			return nil
		},
	}

	return &activeProxyScope{adapter: adapter}, nil
}

// ensureUnproxiedGlobals clears any leftover Tailscale proxy hooks when running an unproxied session.
func ensureUnproxiedGlobals() {
	if proxyHookMu.TryLock() {
		resetTailscaleProxyGlobals()
		proxyHookMu.Unlock()
	}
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
