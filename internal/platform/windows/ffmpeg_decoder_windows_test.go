//go:build windows

package windows

import (
	"testing"

	"github.com/LetsAssistProject/letsassist/internal/media"
)

func TestDecodeFFmpegPacketRetriesAndDrains(t *testing.T) {
	sends, reads, released := 0, 0, 0
	frame, err := decodeFFmpegPacket(func() int32 {
		sends++
		if sends == 1 {
			return 1
		}
		return 0
	}, func() (*media.DecodedFrame, error) {
		reads++
		switch reads {
		case 2, 5:
			return nil, nil
		default:
			return &media.DecodedFrame{TimestampMs: uint64(reads), ReleaseFn: func() { released++ }}, nil
		}
	})
	if err != nil || frame == nil || frame.TimestampMs != 4 || sends != 2 || reads != 5 || released != 2 {
		t.Fatalf("unexpected decode result: frame=%v sends=%d reads=%d released=%d err=%v", frame, sends, reads, released, err)
	}
	frame.Release()
}

func TestDecodeFFmpegPacketFailsAfterUnacceptedRetry(t *testing.T) {
	sends, reads, released := 0, 0, 0
	frame, err := decodeFFmpegPacket(func() int32 { sends++; return 1 }, func() (*media.DecodedFrame, error) {
		reads++
		if reads == 1 {
			return &media.DecodedFrame{ReleaseFn: func() { released++ }}, nil
		}
		return nil, nil
	})
	if err == nil || frame != nil || sends != 2 || released != 1 {
		t.Fatalf("unexpected stalled decode result: frame=%v sends=%d released=%d err=%v", frame, sends, released, err)
	}
}
