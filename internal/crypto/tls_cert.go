package crypto

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"runtime"
	"time"
)

const (
	tlsKeyBits      = 2048
	tlsCertLifetime = 10 * 365 * 24 * time.Hour
	tlsCommonName   = "LetsAssist"
)

// EnsureTLSCertificate loads an existing RSA-2048 self-signed TLS server certificate
// from dir/tls-identity/{cert.pem,key.pem} if valid and privately permissioned, or
// generates and atomically persists a new 10-year certificate.
func EnsureTLSCertificate(baseDataDir string) (tls.Certificate, [32]byte, error) {
	var zeroHash [32]byte
	tlsDir := filepath.Join(baseDataDir, "tls-identity")
	if err := os.MkdirAll(tlsDir, 0o700); err != nil {
		return tls.Certificate{}, zeroHash, fmt.Errorf("create tls-identity dir: %w", err)
	}
	if runtime.GOOS != "windows" {
		_ = os.Chmod(tlsDir, 0o700)
	}

	certPath := filepath.Join(tlsDir, "cert.pem")
	keyPath := filepath.Join(tlsDir, "key.pem")

	if cert, hash, err := loadExistingTLSCertificate(certPath, keyPath); err == nil {
		return cert, hash, nil
	}

	return generateAndStoreTLSCertificate(tlsDir, certPath, keyPath)
}

// EphemeralTLSCertificate generates an in-memory RSA-2048 self-signed TLS server
// certificate without touching disk (used for ephemeral sessions and tests).
func EphemeralTLSCertificate() (tls.Certificate, [32]byte, error) {
	var zeroHash [32]byte
	certPEM, keyPEM, der, err := generateSelfSignedRSA()
	if err != nil {
		return tls.Certificate{}, zeroHash, err
	}
	defer clear(keyPEM)
	cert, err := tls.X509KeyPair(certPEM, keyPEM)
	if err != nil {
		return tls.Certificate{}, zeroHash, err
	}
	return cert, sha256.Sum256(der), nil
}

// CertificateChannelBinding returns SHA-256(leafCert.Raw) used to bind OPAQUE
// authentication transcripts to the active QUIC TLS server certificate.
func CertificateChannelBinding(cert tls.Certificate) ([32]byte, error) {
	var zero [32]byte
	if len(cert.Certificate) == 0 || len(cert.Certificate[0]) == 0 {
		return zero, errors.New("tls certificate missing DER leaf")
	}
	return sha256.Sum256(cert.Certificate[0]), nil
}

func loadExistingTLSCertificate(certPath, keyPath string) (tls.Certificate, [32]byte, error) {
	var zero [32]byte
	keyInfo, err := os.Lstat(keyPath)
	if err != nil {
		return tls.Certificate{}, zero, err
	}
	if !keyInfo.Mode().IsRegular() {
		return tls.Certificate{}, zero, errors.New("tls key is not a regular file")
	}
	if runtime.GOOS != "windows" && keyInfo.Mode().Perm()&0o077 != 0 {
		return tls.Certificate{}, zero, errors.New("tls key permissions are too broad")
	}
	certInfo, err := os.Lstat(certPath)
	if err != nil || !certInfo.Mode().IsRegular() {
		return tls.Certificate{}, zero, errors.New("tls cert missing or irregular")
	}

	certPEM, err := os.ReadFile(certPath)
	if err != nil {
		return tls.Certificate{}, zero, err
	}
	keyPEM, err := os.ReadFile(keyPath)
	if err != nil {
		return tls.Certificate{}, zero, err
	}
	defer clear(keyPEM)

	pair, err := tls.X509KeyPair(certPEM, keyPEM)
	if err != nil || len(pair.Certificate) == 0 {
		return tls.Certificate{}, zero, errors.New("invalid tls keypair")
	}
	leaf, err := x509.ParseCertificate(pair.Certificate[0])
	if err != nil {
		return tls.Certificate{}, zero, err
	}
	now := time.Now()
	if now.Before(leaf.NotBefore.Add(-24*time.Hour)) || now.After(leaf.NotAfter.Add(-24*time.Hour)) {
		return tls.Certificate{}, zero, errors.New("tls certificate expired or not yet valid")
	}
	pair.Leaf = leaf
	return pair, sha256.Sum256(leaf.Raw), nil
}

func generateAndStoreTLSCertificate(tlsDir, certPath, keyPath string) (tls.Certificate, [32]byte, error) {
	var zero [32]byte
	certPEM, keyPEM, der, err := generateSelfSignedRSA()
	if err != nil {
		return tls.Certificate{}, zero, err
	}
	defer clear(keyPEM)

	if err := writePrivateFileAtomic(tlsDir, keyPath, keyPEM, 0o600); err != nil {
		return tls.Certificate{}, zero, err
	}
	if err := writePrivateFileAtomic(tlsDir, certPath, certPEM, 0o600); err != nil {
		return tls.Certificate{}, zero, err
	}

	pair, err := tls.X509KeyPair(certPEM, keyPEM)
	if err != nil {
		return tls.Certificate{}, zero, err
	}
	if leaf, err := x509.ParseCertificate(der); err == nil {
		pair.Leaf = leaf
	}
	return pair, sha256.Sum256(der), nil
}

func generateSelfSignedRSA() (certPEM []byte, keyPEM []byte, certDER []byte, err error) {
	priv, err := rsa.GenerateKey(rand.Reader, tlsKeyBits)
	if err != nil {
		return nil, nil, nil, err
	}
	serialLimit := new(big.Int).Lsh(big.NewInt(1), 128)
	serial, err := rand.Int(rand.Reader, serialLimit)
	if err != nil {
		return nil, nil, nil, err
	}
	now := time.Now().UTC()
	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName: tlsCommonName,
		},
		NotBefore:             now.Add(-5 * time.Minute),
		NotAfter:              now.Add(tlsCertLifetime),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
		BasicConstraintsValid: true,
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		return nil, nil, nil, err
	}
	pkcs8, err := x509.MarshalPKCS8PrivateKey(priv)
	if err != nil {
		return nil, nil, nil, err
	}
	defer clear(pkcs8)

	cPEM := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	kPEM := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: pkcs8})
	return cPEM, kPEM, der, nil
}

func writePrivateFileAtomic(dir, dst string, content []byte, perm os.FileMode) error {
	f, err := os.CreateTemp(dir, ".tmp-tls-*")
	if err != nil {
		return err
	}
	tmpName := f.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()
	if runtime.GOOS != "windows" {
		if err := f.Chmod(perm); err != nil {
			_ = f.Close()
			return err
		}
	}
	if _, err := f.Write(content); err != nil {
		_ = f.Close()
		return err
	}
	if err := f.Sync(); err != nil {
		_ = f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpName, dst); err != nil {
		return err
	}
	cleanup = false
	return nil
}
