package media

import (
	"errors"
	"fmt"
)

// SubmitFFmpegFrame follows the bridge's send/receive contract. Status 1 means
// the input was not accepted. Drain the available output and retry the same
// frame, including its timestamp and keyframe flag, once.
func SubmitFFmpegFrame(send func() int32, drain func() error) error {
	if err := drain(); err != nil {
		return err
	}
	status := send()
	if status == 1 {
		if err := drain(); err != nil {
			return err
		}
		status = send()
	}
	switch status {
	case 0:
		return drain()
	case 1:
		return errors.New("FFmpeg made no input progress after draining output")
	default:
		return fmt.Errorf("FFmpeg send failed (status %d)", status)
	}
}
