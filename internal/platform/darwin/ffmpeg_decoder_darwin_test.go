//go:build darwin && cgo

package darwin

import (
	"context"
	"encoding/base64"
	"os"
	"testing"
	"time"

	"github.com/LetsAssistProject/letsassist/internal/crypto"
	"github.com/LetsAssistProject/letsassist/internal/media"
	"github.com/LetsAssistProject/letsassist/internal/protocol"
	"github.com/LetsAssistProject/letsassist/internal/session"
	"github.com/LetsAssistProject/letsassist/internal/transport/quic"
)

type fallbackTestPresenter chan *media.DecodedFrame

func (p fallbackTestPresenter) Present(frame *media.DecodedFrame) { p <- frame }
func (p fallbackTestPresenter) Close()                            {}
func (p fallbackTestPresenter) Stats() media.PresenterStats       { return media.PresenterStats{} }

func openFallbackTestStream(t *testing.T, decoder media.VideoDecoder, presenter media.VideoPresenter,
	requests chan<- struct{}, streamErrors chan<- error) *quic.Session {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
	t.Cleanup(cancel)
	cert, pin, err := crypto.EphemeralTLSCertificate()
	if err != nil {
		t.Fatal(err)
	}
	listener, err := quic.Listen(quic.ListenOptions{ListenAddr: "127.0.0.1:0", Certificate: cert})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	accepted := make(chan *quic.Session, 1)
	acceptError := make(chan error, 1)
	go func() {
		peer, err := listener.Accept(ctx, quic.SessionCallbacks{})
		if err != nil {
			acceptError <- err
			return
		}
		accepted <- peer
	}()
	client, err := quic.Dial(ctx, listener.Addr(), quic.DialOptions{ExpectedCertPin: &pin})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = client.Close() })

	const password = "test9qt4"
	ready := make(chan struct{}, 1)
	assistant, err := session.NewController(session.NewQUICTransportAdapter(ctx, client), session.Config{
		Role: protocol.AuthRoleAssistant, TemporaryPassword: password, HasVideo: true, HevcDecode: true,
		Observer: session.Observer{
			OnStateChanged: func(state session.State, _ string) {
				if state == session.StateReady {
					ready <- struct{}{}
				}
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	pipeline := media.NewAsyncVideoDecoder(decoder, presenter, func() {
		if err := assistant.RequestVideoKeyFrame(); err != nil {
			streamErrors <- err
		}
	})
	t.Cleanup(func() { _ = pipeline.Close() })
	if err := assistant.Start(); err != nil {
		t.Fatal(err)
	}
	client.BindCallbacks(quic.SessionCallbacks{
		OnControlData: assistant.OnControlData,
		OnClosed:      assistant.OnTransportClosed,
		OnVideoData: func(data []byte) {
			if err := pipeline.FeedStreamBytes(data); err != nil {
				streamErrors <- err
			}
		},
	})
	var peer *quic.Session
	select {
	case peer = <-accepted:
	case err := <-acceptError:
		t.Fatal(err)
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	t.Cleanup(func() { _ = peer.Close() })

	videoReady := make(chan struct{}, 1)
	receiver, err := session.NewController(session.NewQUICTransportAdapter(ctx, peer), session.Config{
		Role: protocol.AuthRoleReceiver, TemporaryPassword: password, HasVideo: true, HevcEncode: true,
		AutoGrantConsent: true,
		Observer: session.Observer{
			OnVideoReceiveReady:    func() { videoReady <- struct{}{} },
			OnVideoKeyFrameRequest: func() { requests <- struct{}{} },
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := receiver.Start(); err != nil {
		t.Fatal(err)
	}
	peer.BindCallbacks(quic.SessionCallbacks{OnControlData: receiver.OnControlData, OnClosed: receiver.OnTransportClosed})
	select {
	case <-ready:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if err := assistant.AnnounceVideoReceiveReady(); err != nil {
		t.Fatal(err)
	}
	select {
	case <-videoReady:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if err := peer.OpenVideoSend(ctx); err != nil {
		t.Fatal(err)
	}
	return peer
}

func TestDarwinFFmpegFallbackResumesSameStream(t *testing.T) {
	if os.Getenv("LETSASSIST_TEST_MAC_FFMPEG") != "1" {
		t.Skip("compile with go test -c, then run the test binary from an app's Contents/MacOS beside its bundled Frameworks with LETSASSIST_TEST_MAC_FFMPEG=1")
	}
	// Synthetic Annex-B keyframes with repeated parameter sets. FFmpeg encoded
	// a red 64x48 image and a blue 96x64 image with libx264 Baseline and libx265 Main.
	cases := []struct {
		name          string
		codec         protocol.VideoCodec
		before, after string
	}{
		{
			name: "H264", codec: protocol.VideoCodecH264,
			before: "AAAAAWdCwArcR7ARAAADAAEAAAMAMo8SJ4AAAAABaM4PLIAAAAFliIQEvEYoAAqLxwABKNjgAC+tJycnXXXXXXXXgA==",
			after:  "AAAAAWdCwArcYmwEQAAAAwBAAAAMo8SJ4AAAAAFozg8sgAAAAWWIhAS8RigADMTHAAF9aOAAIkMnJycnJ1111111111111111114",
		},
		{
			name: "HEVC", codec: protocol.VideoCodecHEVC,
			before: "AAAAAUABDAH//wFgAAADAJAAAAMAAAMAHpKAkAAAAAFCAQEBYAAAAwCQAAADAAADAB6gIIMWWSrkyvAWgIAAAAMAgAAADIQAAAABRAHBc9CJAAABKAGvHYDwDgj/45g/lLwuaj04u0p4",
			after:  "AAAAAUABDAH//wFgAAADAJAAAAMAAAMAHpKAkAAAAAFCAQEBYAAAAwCQAAADAAADAB6gMIEFlkqSTK8BaAgAAAMACAAAAwDIQAAAAAFEAcFytCJAAAABKAGvHYD3z4D/+JD6O3eHlpa6/zOA",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			fixture := func(encoded string) []byte {
				t.Helper()
				packet, err := base64.StdEncoding.DecodeString(encoded)
				if err != nil {
					t.Fatal(err)
				}
				return packet
			}
			before, after := fixture(tc.before), fixture(tc.after)

			// Check runtime loading separately so a missing dylib cannot be
			// mistaken for a decoder policy that selects VideoToolbox again.
			software := &darwinFFmpegDecoder{}
			err := software.Configure(protocol.VideoEncoderConfiguration{Codec: tc.codec, Width: 64, Height: 48})
			if err != nil {
				t.Fatalf("load bundled FFmpeg decoder: %v", err)
			}
			_ = software.Close()

			decoder, err := NewProvider().NewDecoder(protocol.CodecProfileH264Hardware)
			if err != nil {
				t.Fatal(err)
			}
			pictures := make(fallbackTestPresenter, 8)
			requestKeyFrame := make(chan struct{}, 8)
			streamErrors := make(chan error, 8)
			peer := openFallbackTestStream(t, decoder, pictures, requestKeyFrame, streamErrors)

			var sequence uint64
			feed := func(wire []byte, err error) {
				t.Helper()
				if err != nil {
					t.Fatal(err)
				}
				if err := peer.SendVideo(wire); err != nil {
					t.Fatal(err)
				}
			}
			configure := func(width, height uint32) {
				t.Helper()
				sequence++
				feed(protocol.EncodeVideoConfiguration(protocol.VideoEncoderConfiguration{
					Codec: tc.codec, Width: width, Height: height, FPSNum: 25, FPSDen: 1, BitrateBps: 500_000,
				}, sequence))
			}
			send := func(key bool, data []byte) uint64 {
				t.Helper()
				sequence++
				pts := sequence * 40
				feed(protocol.EncodeVideoWireMessage(protocol.VideoWireMessage{
					MessageType: protocol.VideoMsgFrame, Codec: tc.codec, Sequence: sequence,
					KeyFrame: key, TimestampMs: pts, DurationMs: 40, Payload: data,
				}))
				return pts
			}
			receive := func(width, height int, pts uint64) *media.DecodedFrame {
				t.Helper()
				select {
				case frame := <-pictures:
					if frame.Width != width || frame.Height != height || frame.Codec != tc.codec || frame.TimestampMs != pts {
						frame.Release()
						t.Fatalf("expected %dx%d frame at %d, received %dx%d at %d",
							width, height, pts, frame.Width, frame.Height, frame.TimestampMs)
					}
					return frame
				case err := <-streamErrors:
					t.Fatal(err)
					return nil
				case <-time.After(5 * time.Second):
					t.Fatal("frame did not reach the presenter")
					return nil
				}
			}
			checkSoftware := func(frame *media.DecodedFrame, channel int) {
				t.Helper()
				defer frame.Release()
				i := (frame.Height/2)*frame.RGBAStride + (frame.Width/2)*4
				if frame.Hardware || frame.GPUHandle != 0 || frame.Format != media.FormatBGRA ||
					len(frame.RGBA) < i+4 || frame.RGBA[i+channel] < 180 || frame.RGBA[i+2-channel] > 60 {
					t.Fatal("expected the FFmpeg software picture in BGRA with the fixture's color")
				}
			}

			configure(64, 48)
			first := receive(64, 48, send(true, before))
			if first.GPUHandle == 0 {
				first.Release()
				t.Fatal("the initial frame did not come from VideoToolbox")
			}
			t.Logf("initial VideoToolbox frame hardware=%t", first.Hardware)
			first.Release()

			// A missing Annex-B start code reliably fails the VideoToolbox adapter.
			send(false, []byte{1, 2, 3})
			select {
			case <-requestKeyFrame:
			case err := <-streamErrors:
				t.Fatal(err)
			case <-time.After(5 * time.Second):
				t.Fatal("sender did not receive a recovery keyframe request over QUIC")
			}
			send(false, before)
			checkSoftware(receive(64, 48, send(true, before)), 2)

			configure(96, 64)
			send(false, after)
			checkSoftware(receive(96, 64, send(true, after)), 0)
			t.Log("FFmpeg BGRA recovered from the requested keyframe and stayed active after resize on the same stream")
		})
	}
}
