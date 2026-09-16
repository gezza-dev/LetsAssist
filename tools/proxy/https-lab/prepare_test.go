package main

import (
	"crypto/tls"
	"crypto/x509"
	"golang.org/x/crypto/bcrypt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPreparation(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "generated")
	password, err := prepare(dir)
	if err != nil {
		t.Fatal(err)
	}
	pair, err := tls.LoadX509KeyPair(filepath.Join(dir, "proxy.pem"), filepath.Join(dir, "proxy.pem"))
	if err != nil {
		t.Fatal(err)
	}
	cert, err := x509.ParseCertificate(pair.Certificate[0])
	if err != nil {
		t.Fatal(err)
	}
	if err = cert.VerifyHostname("192.168.178.3"); err != nil {
		t.Fatal(err)
	}
	if err = cert.CheckSignature(cert.SignatureAlgorithm, cert.RawTBSCertificate, cert.Signature); err != nil {
		t.Fatal(err)
	}
	if _, err = cert.Verify(x509.VerifyOptions{DNSName: "192.168.178.3"}); err == nil {
		t.Fatal("lab certificate unexpectedly trusted")
	}
	users, err := os.ReadFile(filepath.Join(dir, "users"))
	if err != nil {
		t.Fatal(err)
	}
	if err = bcrypt.CompareHashAndPassword([]byte(strings.TrimSpace(strings.TrimPrefix(string(users), "letsassist-lab:"))), []byte(password)); err != nil {
		t.Fatal(err)
	}
	if _, err = prepare(dir); err == nil {
		t.Fatal("existing files overwritten")
	}
}
