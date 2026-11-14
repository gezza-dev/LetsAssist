package proxy

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"strconv"
)

// ErrProxyAuthentication indicates HTTP 407 or SOCKS5 credential rejection.
var ErrProxyAuthentication = errors.New("proxy authentication failed (407 or SOCKS5 credentials rejected); check username and password")

// RFC1928 CONNECT, RFC1929 authentication; target names are resolved by the proxy.
// The caller owns the connection deadline and cancellation throughout this handshake.
func socksConnect(c net.Conn, address, user, password string) error {
	method := byte(0)
	if user != "" {
		if len(user) > 255 || len(password) == 0 || len(password) > 255 {
			return fmt.Errorf("invalid SOCKS5 credential length")
		}
		method = 2
	}
	if _, err := c.Write([]byte{5, 1, method}); err != nil {
		return err
	}
	answer := make([]byte, 2)
	if _, err := io.ReadFull(c, answer); err != nil {
		return fmt.Errorf("SOCKS5 greeting: %w", err)
	}
	if answer[0] != 5 || answer[1] != method {
		return ErrProxyAuthentication
	}
	if method == 2 {
		auth := append([]byte{1, byte(len(user))}, []byte(user)...)
		auth = append(auth, byte(len(password)))
		auth = append(auth, []byte(password)...)
		_, err := c.Write(auth)
		for i := range auth {
			auth[i] = 0
		}
		if err != nil {
			return err
		}
		if _, err = io.ReadFull(c, answer); err != nil {
			return err
		}
		if answer[0] != 1 || answer[1] != 0 {
			return ErrProxyAuthentication
		}
	}
	host, portText, err := net.SplitHostPort(address)
	if err != nil {
		return fmt.Errorf("invalid SOCKS5 destination")
	}
	port, err := strconv.Atoi(portText)
	if err != nil || port < 1 || port > 65535 {
		return fmt.Errorf("invalid SOCKS5 destination port")
	}
	request := []byte{5, 1, 0}
	if ip := net.ParseIP(host); ip != nil {
		if v4 := ip.To4(); v4 != nil {
			request = append(request, 1)
			request = append(request, v4...)
		} else {
			request = append(request, 4)
			request = append(request, ip.To16()...)
		}
	} else {
		if len(host) == 0 || len(host) > 255 {
			return fmt.Errorf("invalid SOCKS5 destination hostname")
		}
		request = append(request, 3, byte(len(host)))
		request = append(request, []byte(host)...)
	}
	request = binary.BigEndian.AppendUint16(request, uint16(port))
	if _, err = c.Write(request); err != nil {
		return err
	}
	reply := make([]byte, 4)
	if _, err = io.ReadFull(c, reply); err != nil {
		return err
	}
	if reply[0] != 5 || reply[2] != 0 {
		return fmt.Errorf("invalid SOCKS5 reply")
	}
	if reply[1] != 0 {
		return fmt.Errorf("SOCKS5 connection rejected (reply %d)", reply[1])
	}
	count := 0
	switch reply[3] {
	case 1:
		count = 4
	case 4:
		count = 16
	case 3:
		if _, err = io.ReadFull(c, answer[:1]); err != nil {
			return err
		}
		count = int(answer[0])
	default:
		return fmt.Errorf("invalid SOCKS5 reply address")
	}
	_, err = io.CopyN(io.Discard, c, int64(count+2))
	return err
}
