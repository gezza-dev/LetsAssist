// Creates files only; never imports a certificate into the Windows trust store.
package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"fmt"
	"golang.org/x/crypto/bcrypt"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"time"
)

func prepare(dir string) (string, error) {
	if err := os.Mkdir(dir, 0700); err != nil {
		return "", fmt.Errorf("cannot create generated folder; existing files are never overwritten: %w", err)
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return "", err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return "", err
	}
	now := time.Now()
	cert := &x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "LetsAssist HTTPS lab"}, NotBefore: now.Add(-time.Hour), NotAfter: now.Add(90 * 24 * time.Hour), IPAddresses: []net.IP{net.ParseIP("192.168.178.3")}, KeyUsage: x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}, BasicConstraintsValid: true}
	der, err := x509.CreateCertificate(rand.Reader, cert, cert, &key.PublicKey, key)
	if err != nil {
		return "", err
	}
	public := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	combined := append(append([]byte{}, public...), pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)})...)
	if err = os.WriteFile(filepath.Join(dir, "proxy.pem"), combined, 0600); err != nil {
		return "", err
	}
	if err = os.WriteFile(filepath.Join(dir, "proxy.crt"), public, 0644); err != nil {
		return "", err
	}
	b := make([]byte, 18)
	if _, err = rand.Read(b); err != nil {
		return "", err
	}
	password := base64.RawURLEncoding.EncodeToString(b)
	hash, err := bcrypt.GenerateFromPassword([]byte(password), 12)
	if err != nil {
		return "", err
	}
	if err = os.WriteFile(filepath.Join(dir, "users"), []byte("letsassist-lab:"+string(hash)+"\n"), 0644); err != nil {
		return "", err
	}
	return password, nil
}
func main() {
	exe, err := os.Executable()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	password, err := prepare(filepath.Join(filepath.Dir(exe), "generated"))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Println("Created generated folder: self-signed certificate, private PEM and password hash.")
	fmt.Println("No certificate was installed in Windows. Copy generated to the NAS with the configuration files.")
	fmt.Println("Username: letsassist-lab")
	fmt.Println("Password:", password)
	fmt.Println("Save this disposable password now; it is not saved in plaintext.")
}
