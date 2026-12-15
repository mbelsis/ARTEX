package sandbox

import (
	"context"
	"encoding/json"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"testing"
)

// poolFake is a Docker Engine that holds networks with subnets, refuses a
// create whose subnet is in refuse as overlapping, and records the subnet of
// every create it accepts.
type poolFake struct {
	mu       sync.Mutex
	existing []string // subnets already on the host
	refuse   map[string]bool
	created  map[string]string // network name -> subnet ("" when none was sent)
}

func (f *poolFake) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	switch {
	case r.Method == http.MethodGet && r.URL.Path == "/networks":
		var out []map[string]any
		for _, s := range f.existing {
			out = append(out, map[string]any{"Name": "n" + s, "IPAM": map[string]any{"Config": []map[string]string{{"Subnet": s}}}})
		}
		_ = json.NewEncoder(w).Encode(out)
	case r.Method == http.MethodGet && strings.HasPrefix(r.URL.Path, "/networks/"):
		w.WriteHeader(http.StatusNotFound)
	case r.Method == http.MethodPost && r.URL.Path == "/networks/create":
		var req struct {
			Name string
			IPAM struct {
				Config []struct{ Subnet string }
			}
		}
		_ = json.NewDecoder(r.Body).Decode(&req)
		subnet := ""
		if len(req.IPAM.Config) > 0 {
			subnet = req.IPAM.Config[0].Subnet
		}
		if f.refuse[subnet] {
			w.WriteHeader(http.StatusForbidden)
			_, _ = w.Write([]byte(`{"message":"invalid pool request: Pool overlaps with other one on this address space"}`))
			return
		}
		if f.created == nil {
			f.created = map[string]string{}
		}
		f.created[req.Name] = subnet
		if subnet != "" {
			f.existing = append(f.existing, subnet)
		}
		_, _ = w.Write([]byte("{}"))
	default:
		http.NotFound(w, r)
	}
}

func TestEnsureNetworkWithoutPoolSendsNoSubnet(t *testing.T) {
	f := &poolFake{}
	b := newExtraBindsBackend(t, DockerConfig{}, f)
	if err := b.ensureNetwork(context.Background(), "artex-task-1", true, "1"); err != nil {
		t.Fatal(err)
	}
	if got, ok := f.created["artex-task-1"]; !ok || got != "" {
		t.Fatalf("created = %#v, want artex-task-1 with no subnet", f.created)
	}
}

func TestEnsureNetworkTakesFreePoolSubnets(t *testing.T) {
	// 10.210.0.0/24 is taken by another network and a wider one covers
	// 10.210.2.0/23, so the tasks get .1 and .4, and the egress network .5.
	f := &poolFake{existing: []string{"192.168.96.0/20", "10.210.0.0/24", "10.210.2.0/23"}}
	b := newExtraBindsBackend(t, DockerConfig{TaskNetPool: netip.MustParsePrefix("10.210.0.0/16")}, f)
	ctx := context.Background()
	for _, n := range []struct{ name, task string }{{"artex-task-1", "1"}, {"artex-task-2", "2"}, {DefaultEgressNet, ""}} {
		if err := b.ensureNetwork(ctx, n.name, n.task != "", n.task); err != nil {
			t.Fatalf("%s: %v", n.name, err)
		}
	}
	want := map[string]string{"artex-task-1": "10.210.1.0/24", "artex-task-2": "10.210.4.0/24", DefaultEgressNet: "10.210.5.0/24"}
	for name, subnet := range want {
		if f.created[name] != subnet {
			t.Errorf("%s subnet = %q, want %q", name, f.created[name], subnet)
		}
	}
}

func TestEnsureNetworkRetriesAnOverlapRefusal(t *testing.T) {
	// Docker refuses the first two candidates (taken after the list was read).
	f := &poolFake{refuse: map[string]bool{"10.210.128.0/24": true, "10.210.129.0/24": true}}
	b := newExtraBindsBackend(t, DockerConfig{TaskNetPool: netip.MustParsePrefix("10.210.128.0/17")}, f)
	if err := b.ensureNetwork(context.Background(), "artex-task-1", true, "1"); err != nil {
		t.Fatal(err)
	}
	if got := f.created["artex-task-1"]; got != "10.210.130.0/24" {
		t.Fatalf("subnet = %q, want 10.210.130.0/24", got)
	}
}

func TestEnsureNetworkFailsWhenPoolIsFull(t *testing.T) {
	f := &poolFake{existing: []string{"10.210.0.0/22"}}
	b := newExtraBindsBackend(t, DockerConfig{TaskNetPool: netip.MustParsePrefix("10.210.0.0/22")}, f)
	err := b.ensureNetwork(context.Background(), "artex-task-1", true, "1")
	if err == nil || !strings.Contains(err.Error(), "no free /24 subnet left in pool 10.210.0.0/22") {
		t.Fatalf("err = %v, want a full-pool error", err)
	}
	if len(f.created) != 0 {
		t.Fatalf("created = %#v, want none", f.created)
	}
}

func TestValidateTaskNetPool(t *testing.T) {
	for _, ok := range []string{"10.210.0.0/16", "10.210.128.0/17", "172.20.0.0/22", "10.0.0.0/8"} {
		if err := ValidateTaskNetPool(netip.MustParsePrefix(ok)); err != nil {
			t.Errorf("%s: %v", ok, err)
		}
	}
	for _, bad := range []string{"10.210.0.0/24", "10.210.0.0/23", "10.210.1.0/16", "fd00::/48", "0.0.0.0/0"} {
		if err := ValidateTaskNetPool(netip.MustParsePrefix(bad)); err == nil {
			t.Errorf("%s: accepted", bad)
		}
	}
}
