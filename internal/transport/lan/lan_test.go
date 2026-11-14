package lan

import (
	"crypto/sha256"
	"net"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
)

func TestLanDiscoveryHandshakeAndSubnetFiltering(t *testing.T) {
	ipA, _ := IPv4ToUint32(net.IPv4(192, 168, 1, 10))
	ipB, _ := IPv4ToUint32(net.IPv4(192, 168, 1, 20))
	ipForeign, _ := IPv4ToUint32(net.IPv4(10, 0, 0, 5))
	mask := uint32(0xFFFFFF00)

	subA := []Subnet{{Address: ipA, Mask: mask}}
	subB := []Subnet{{Address: ipB, Mask: mask}}

	if IsLocalLanPeer(subA, ipA) {
		t.Fatal("own IP accepted as LAN peer")
	}
	if IsLocalLanPeer(subA, ipForeign) {
		t.Fatal("foreign subnet IP accepted as LAN peer")
	}
	if !IsLocalLanPeer(subA, ipB) {
		t.Fatal("valid same-subnet peer rejected")
	}

	dA, err := NewDiscovery()
	if err != nil {
		t.Fatal(err)
	}
	dB, err := NewDiscovery()
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	helloA, err := dA.BeginRound(subA)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = dB.BeginRound(subB)

	queryB := dB.Receive(ipA, helloA, now)
	if queryB == "" {
		t.Fatal("expected LA-LAN1|Q challenge from B")
	}
	ansA := dA.Receive(ipB, queryB, now)
	if ansA == "" {
		t.Fatal("expected LA-LAN1|A answer from A")
	}
	if reply := dB.Receive(ipA, ansA, now); reply != "" {
		t.Fatalf("unexpected reply after A: %q", reply)
	}
	if !dB.Available(now.Add(time.Second)) {
		t.Fatal("expected B to mark LAN presence available")
	}
	if dB.Available(now.Add(DiscoveryExpiry + time.Second)) {
		t.Fatal("expected LAN presence to expire after 12s")
	}
}

func TestLanIdentitySignedLookupAndPinVerification(t *testing.T) {
	receiverID, err := crypto.GenerateDeviceKeyIdentity()
	if err != nil {
		t.Fatal(err)
	}
	assistantID, err := crypto.GenerateDeviceKeyIdentity()
	if err != nil {
		t.Fatal(err)
	}
	receiverCertHash := sha256.Sum256([]byte("receiver-leaf-der"))
	assistantCertHash := sha256.Sum256([]byte("assistant-leaf-der"))

	recv := NewIdentityResponder(receiverID, receiverCertHash, 45820)
	asst := NewIdentityResponder(assistantID, assistantCertHash, 45820)

	now := time.Now()
	query, err := asst.BeginLookup(receiverID.DeviceID, now)
	if err != nil {
		t.Fatalf("BeginLookup: %v", err)
	}

	ipRecv, _ := IPv4ToUint32(net.IPv4(192, 168, 1, 50))
	ipAsst, _ := IPv4ToUint32(net.IPv4(192, 168, 1, 51))

	signedReply := recv.Receive(ipAsst, query, now)
	if signedReply == "" {
		t.Fatal("receiver did not answer LA-ID1 query for its own 12-digit ID")
	}

	if out := asst.Receive(ipRecv, signedReply, now.Add(50*time.Millisecond)); out != "" {
		t.Fatalf("unexpected assistant reply: %q", out)
	}
	res, ok := asst.Found()
	if !ok {
		t.Fatal("assistant did not accept valid Ed25519-signed LA-ID1 response")
	}
	if res.Port != 45820 || !res.IP.Equal(net.IPv4(192, 168, 1, 50)) {
		t.Fatalf("unexpected lookup result: %+v", res)
	}
	if !LanCertificateMatches(res.CertPinHex, receiverCertHash) {
		t.Fatal("LanCertificateMatches failed for genuine TLS cert hash")
	}
}
