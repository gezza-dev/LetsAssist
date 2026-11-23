package session

import (
	"context"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"hash"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
)

const (
	FileBlockSize       = 32768
	FileIOBatchSize     = 1048576
	FileWindowBytes     = 8388608
	MaxTransferFileSize = int64(1) << 40 // 1 TiB
	maxFilePathBytes    = 1400
	tempPartSuffix      = ".letsassist-part"
	maxDeleteBatch      = 256
	listPageTargetBytes = 1600
)

// FileListItem represents one remote or local filesystem entry in FileTransferForm.pas.
type FileListItem struct {
	Name    string `json:"name"`
	Dir     bool   `json:"dir"`
	Home    bool   `json:"home,omitempty"`
	Drive   bool   `json:"drive,omitempty"`
	Size    int64  `json:"size"`
	Hidden  bool   `json:"hidden,omitempty"`
	Display string `json:"display,omitempty"`
}

// TransferProgress reports live upload or download progress.
type TransferProgress struct {
	ID          string
	Name        string
	Upload      bool
	Transferred int64
	Total       int64
	Done        bool
	FinalName   string
	Err         error
}

// FileSender abstracts outbound file stream transmission and priority toggling.
type FileSender interface {
	SendFileMessage(ctx context.Context, msg string, chunk bool) bool
	SetFileForeground(foreground bool)
}

// FileTransferObserver notifies UI components about remote browser events and transfer progress.
type FileTransferObserver struct {
	OnOpenBrowserRequested func()
	OnProgress             func(p TransferProgress)
}

type fileWirePacket struct {
	Op          string         `json:"op"`
	ID          string         `json:"id,omitempty"`
	Path        string         `json:"path,omitempty"`
	Destination string         `json:"destination,omitempty"`
	Name        string         `json:"name,omitempty"`
	Text        string         `json:"text,omitempty"`
	Data        string         `json:"data,omitempty"`
	Hash        string         `json:"hash,omitempty"`
	SHA256      string         `json:"sha256,omitempty"`
	Offset      int64          `json:"offset,omitempty"`
	Size        int64          `json:"size,omitempty"`
	Next        int            `json:"next,omitempty"`
	ShowHidden  bool           `json:"showHidden,omitempty"`
	Foreground  bool           `json:"foreground,omitempty"`
	Items       []FileListItem `json:"items,omitempty"`
}

// NewTransferGUID generates a 38-char Pascal-compatible GUID token `{XXXXXXXX-XXXX-4XXX-YXXX-XXXXXXXXXXXX}`.
func NewTransferGUID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("{%08X-%04X-%04X-%04X-%012X}",
		uint32(b[0])<<24|uint32(b[1])<<16|uint32(b[2])<<8|uint32(b[3]),
		uint16(b[4])<<8|uint16(b[5]),
		uint16(b[6])<<8|uint16(b[7]),
		uint16(b[8])<<8|uint16(b[9]),
		b[10:16],
	)
}

// ValidTransferToken enforces the exact 38-character `{GUID}` format required by Pascal's ValidToken.
func ValidTransferToken(id string) bool {
	if len(id) != 38 || id[0] != '{' || id[37] != '}' {
		return false
	}
	for i := 1; i < 37; i++ {
		ch := id[i]
		if i == 9 || i == 14 || i == 19 || i == 24 {
			if ch != '-' {
				return false
			}
			continue
		}
		if !((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F')) {
			return false
		}
	}
	return true
}

// FilePathAllowed reports whether p is a safe, non-symlink, local filesystem path.
func FilePathAllowed(p string) bool {
	return platformFilePathAllowed(strings.TrimSpace(p))
}

// CreateLocalDirectory creates a folder using the same path rules as peer requests.
func CreateLocalDirectory(parent, name string) error {
	return platformSafeMkdir(parent, name)
}

// DeleteLocalEntries removes entries using the same path rules as peer requests.
func DeleteLocalEntries(parent string, names []string) error {
	if len(names) == 0 || len(names) > maxDeleteBatch {
		return errors.New("invalid delete entry list")
	}
	for _, name := range names {
		if err := platformSafeDeleteEntry(parent, name); err != nil {
			return err
		}
	}
	return nil
}

// ListLocalDirectory lists local roots (when path == "") or directory contents starting at offset.
func ListLocalDirectory(path string, offset int, showHidden bool) (items []FileListItem, next int, err error) {
	trimmed := strings.TrimSpace(path)
	var all []FileListItem
	if trimmed == "" {
		all = platformListRootItems()
	} else {
		if !FilePathAllowed(trimmed) {
			return nil, -1, errors.New("directory path is not allowed")
		}
		entries, rerr := os.ReadDir(trimmed)
		if rerr != nil {
			return nil, -1, rerr
		}
		for _, ent := range entries {
			name := ent.Name()
			if strings.HasSuffix(name, tempPartSuffix) {
				continue
			}
			if (ent.Type() & os.ModeSymlink) != 0 {
				continue
			}
			full := filepath.Join(trimmed, name)
			info, ierr := os.Lstat(full)
			if ierr != nil {
				continue
			}
			mode := info.Mode()
			if !mode.IsDir() && !mode.IsRegular() {
				continue
			}
			if !platformLocalFilesystemPath(full) {
				continue
			}
			hidden := platformIsHidden(full, name, info)
			if hidden && !showHidden {
				continue
			}
			var sz int64
			isDir := info.IsDir()
			if !isDir {
				sz = info.Size()
			}
			all = append(all, FileListItem{
				Name:   name,
				Dir:    isDir,
				Size:   sz,
				Hidden: hidden,
			})
		}
		sort.Slice(all, func(i, j int) bool {
			if all[i].Dir != all[j].Dir {
				return all[i].Dir
			}
			li := strings.ToLower(all[i].Name)
			lj := strings.ToLower(all[j].Name)
			if li != lj {
				return li < lj
			}
			return all[i].Name < all[j].Name
		})
	}

	if offset < 0 {
		offset = 0
	}
	if offset >= len(all) {
		return []FileListItem{}, -1, nil
	}
	approxBytes := 64
	for idx := offset; idx < len(all); idx++ {
		enc, _ := json.Marshal(all[idx])
		if len(items) > 0 && approxBytes+len(enc)+2 > listPageTargetBytes {
			return items, idx, nil
		}
		items = append(items, all[idx])
		approxBytes += len(enc) + 2
	}
	return items, -1, nil
}

type pendingRPC struct {
	ch chan fileWirePacket
}

type outboundUpload struct {
	id         string
	name       string
	total      int64
	acceptedCh chan struct{}
	ackCond    *sync.Cond
	mu         sync.Mutex
	ackedBytes int64
	doneName   string
	finished   bool
	err        error
	doneCh     chan struct{}
}

type inboundReceive struct {
	mu          sync.Mutex
	id          string
	name        string
	destDir     string
	tempPath    string
	file        *os.File
	sha1Hash    hash.Hash
	sha256Hash  hash.Hash
	expectedSz  int64
	written     int64
	lastAckSent int64
	doneCh      chan struct{}
	finalName   string
	err         error
}

type expectedDownload struct {
	destDir string
	recvCh  chan *inboundReceive
	errCh   chan error
}

// FileTransferManager implements the bidirectional asynchronous JSON file transfer protocol
// carried inside LAS1 MsgFileTransfer frames on the dedicated QUIC unidirectional stream.
type FileTransferManager struct {
	sender          FileSender
	observer        FileTransferObserver
	AuthorizeUpload func(destDir, name string, size int64) bool

	mu        sync.Mutex
	closed    bool
	rpcs      map[string]*pendingRPC
	uploads   map[string]*outboundUpload
	receives  map[string]*inboundReceive
	downloads map[string]*expectedDownload

	rxQueue chan fileWirePacket
	doneCh  chan struct{}
	ctx     context.Context
	cancel  context.CancelFunc
}

const maxConcurrentFileTransfers = 16

func NewFileTransferManager(sender FileSender, obs FileTransferObserver) *FileTransferManager {
	ctx, cancel := context.WithCancel(context.Background())
	m := &FileTransferManager{
		sender:    sender,
		observer:  obs,
		rpcs:      make(map[string]*pendingRPC),
		uploads:   make(map[string]*outboundUpload),
		receives:  make(map[string]*inboundReceive),
		downloads: make(map[string]*expectedDownload),
		rxQueue:   make(chan fileWirePacket, 512),
		doneCh:    make(chan struct{}),
		ctx:       ctx,
		cancel:    cancel,
	}
	go m.rxWorker()
	return m
}

// Close aborts all active transfers and deletes any partial `.letsassist-part` temporary files.
func (m *FileTransferManager) Close() {
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return
	}
	m.closed = true
	m.cancel()
	close(m.doneCh)

	for id, rpc := range m.rpcs {
		delete(m.rpcs, id)
		select {
		case rpc.ch <- fileWirePacket{Op: "error", ID: id, Text: "file transfer closed"}:
		default:
		}
	}
	for id, up := range m.uploads {
		delete(m.uploads, id)
		up.abort(errors.New("file transfer closed"))
	}
	var toCleanup []*inboundReceive
	for id, rx := range m.receives {
		delete(m.receives, id)
		toCleanup = append(toCleanup, rx)
	}
	for id, dl := range m.downloads {
		delete(m.downloads, id)
		select {
		case dl.errCh <- errors.New("file transfer closed"):
		default:
		}
	}
	m.mu.Unlock()

	for _, rx := range toCleanup {
		rx.cleanupWithError(errors.New("file transfer closed"))
	}
}

func (u *outboundUpload) abort(err error) {
	u.mu.Lock()
	if !u.finished {
		u.finished = true
		u.err = err
		close(u.doneCh)
	}
	u.ackCond.Broadcast()
	u.mu.Unlock()
}

func (rx *inboundReceive) cleanupWithError(err error) {
	rx.mu.Lock()
	defer rx.mu.Unlock()
	if rx.file != nil {
		_ = rx.file.Close()
		rx.file = nil
	}
	if rx.tempPath != "" {
		_ = os.Remove(rx.tempPath)
		rx.tempPath = ""
	}
	if rx.err == nil {
		rx.err = err
	}
	select {
	case <-rx.doneCh:
	default:
		close(rx.doneCh)
	}
}

func marshalOutboundFilePacket(pkt fileWirePacket) ([]byte, error) {
	switch pkt.Op {
	case "error":
		return json.Marshal(struct {
			Op   string `json:"op"`
			ID   string `json:"id"`
			Text string `json:"text"`
		}{Op: pkt.Op, ID: pkt.ID, Text: pkt.Text})
	case "open-browser":
		return json.Marshal(struct {
			Op string `json:"op"`
		}{Op: pkt.Op})
	case "priority":
		return json.Marshal(struct {
			Op         string `json:"op"`
			Foreground bool   `json:"foreground"`
		}{Op: pkt.Op, Foreground: pkt.Foreground})
	case "list":
		return json.Marshal(struct {
			Op         string `json:"op"`
			ID         string `json:"id"`
			Path       string `json:"path"`
			Offset     int64  `json:"offset"`
			ShowHidden bool   `json:"showHidden"`
		}{Op: pkt.Op, ID: pkt.ID, Path: pkt.Path, Offset: pkt.Offset, ShowHidden: pkt.ShowHidden})
	case "listed":
		items := pkt.Items
		if items == nil {
			items = []FileListItem{}
		}
		return json.Marshal(struct {
			Op    string         `json:"op"`
			ID    string         `json:"id"`
			Items []FileListItem `json:"items"`
			Next  int            `json:"next"`
		}{Op: pkt.Op, ID: pkt.ID, Items: items, Next: pkt.Next})
	case "mkdir", "delete":
		return json.Marshal(struct {
			Op   string `json:"op"`
			ID   string `json:"id"`
			Path string `json:"path"`
			Data string `json:"data"`
		}{Op: pkt.Op, ID: pkt.ID, Path: pkt.Path, Data: pkt.Data})
	case "changed", "cancel", "accept":
		return json.Marshal(struct {
			Op string `json:"op"`
			ID string `json:"id"`
		}{Op: pkt.Op, ID: pkt.ID})
	case "get":
		return json.Marshal(struct {
			Op   string `json:"op"`
			ID   string `json:"id"`
			Path string `json:"path"`
		}{Op: pkt.Op, ID: pkt.ID, Path: pkt.Path})
	case "offer":
		return json.Marshal(struct {
			Op          string `json:"op"`
			ID          string `json:"id"`
			Name        string `json:"name"`
			Size        int64  `json:"size"`
			Destination string `json:"destination"`
		}{Op: pkt.Op, ID: pkt.ID, Name: pkt.Name, Size: pkt.Size, Destination: pkt.Destination})
	case "chunk":
		return json.Marshal(struct {
			Op     string `json:"op"`
			ID     string `json:"id"`
			Offset int64  `json:"offset"`
			Data   string `json:"data"`
		}{Op: pkt.Op, ID: pkt.ID, Offset: pkt.Offset, Data: pkt.Data})
	case "ack":
		return json.Marshal(struct {
			Op     string `json:"op"`
			ID     string `json:"id"`
			Offset int64  `json:"offset"`
		}{Op: pkt.Op, ID: pkt.ID, Offset: pkt.Offset})
	case "end":
		return json.Marshal(struct {
			Op     string `json:"op"`
			ID     string `json:"id"`
			Hash   string `json:"hash"`
			SHA256 string `json:"sha256"`
		}{Op: pkt.Op, ID: pkt.ID, Hash: pkt.Hash, SHA256: pkt.SHA256})
	case "done":
		return json.Marshal(struct {
			Op   string `json:"op"`
			ID   string `json:"id"`
			Name string `json:"name"`
		}{Op: pkt.Op, ID: pkt.ID, Name: pkt.Name})
	default:
		return json.Marshal(pkt)
	}
}

func (m *FileTransferManager) sendPacket(ctx context.Context, pkt fileWirePacket) error {
	raw, err := marshalOutboundFilePacket(pkt)
	if err != nil {
		return err
	}
	if !m.sender.SendFileMessage(ctx, string(raw), pkt.Op == "chunk") {
		return errors.New("failed to send file transfer packet")
	}
	return nil
}

func (m *FileTransferManager) sendError(id, msg string) {
	if !ValidTransferToken(id) {
		return
	}
	_ = m.sendPacket(context.Background(), fileWirePacket{
		Op:   "error",
		ID:   id,
		Text: msg,
	})
}

func (m *FileTransferManager) emitProgress(p TransferProgress) {
	if m.observer.OnProgress != nil {
		m.observer.OnProgress(p)
	}
}

// RequestOpenBrowser asks the Receiver to open its local File Transfer window.
func (m *FileTransferManager) RequestOpenBrowser(ctx context.Context) error {
	return m.sendPacket(ctx, fileWirePacket{Op: "open-browser"})
}

// SetPriorityForeground sets local & remote QUIC file stream priority relative to video.
func (m *FileTransferManager) SetPriorityForeground(ctx context.Context, foreground bool) error {
	m.sender.SetFileForeground(foreground)
	return m.sendPacket(ctx, fileWirePacket{Op: "priority", Foreground: foreground})
}

func (m *FileTransferManager) doRPC(ctx context.Context, req fileWirePacket) (fileWirePacket, error) {
	rpc := &pendingRPC{ch: make(chan fileWirePacket, 1)}
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return fileWirePacket{}, errors.New("file transfer closed")
	}
	m.rpcs[req.ID] = rpc
	m.mu.Unlock()

	defer func() {
		m.mu.Lock()
		delete(m.rpcs, req.ID)
		m.mu.Unlock()
	}()

	if err := m.sendPacket(ctx, req); err != nil {
		return fileWirePacket{}, err
	}
	select {
	case resp := <-rpc.ch:
		if resp.Op == "error" {
			return fileWirePacket{}, errors.New(resp.Text)
		}
		return resp, nil
	case <-ctx.Done():
		return fileWirePacket{}, ctx.Err()
	case <-m.doneCh:
		return fileWirePacket{}, errors.New("file transfer closed")
	}
}

// ListDirectory fetches all pages of a remote directory (or remote roots when remotePath == "").
func (m *FileTransferManager) ListDirectory(ctx context.Context, remotePath string, showHidden bool) ([]FileListItem, error) {
	var all []FileListItem
	offset := 0
	for pages := 0; pages < 4096; pages++ {
		id := NewTransferGUID()
		resp, err := m.doRPC(ctx, fileWirePacket{
			Op:         "list",
			ID:         id,
			Path:       remotePath,
			Offset:     int64(offset),
			ShowHidden: showHidden,
		})
		if err != nil {
			return nil, err
		}
		if resp.Op != "listed" {
			return nil, fmt.Errorf("unexpected list response op %q", resp.Op)
		}
		all = append(all, resp.Items...)
		if resp.Next < 0 || resp.Next <= offset {
			return all, nil
		}
		offset = resp.Next
	}
	return all, nil
}

// CreateDirectory creates a new folder inside remoteParent on the peer.
func (m *FileTransferManager) CreateDirectory(ctx context.Context, remoteParent, folderName string) error {
	resp, err := m.doRPC(ctx, fileWirePacket{
		Op:   "mkdir",
		ID:   NewTransferGUID(),
		Path: remoteParent,
		Data: folderName,
	})
	if err != nil {
		return err
	}
	if resp.Op != "changed" {
		return fmt.Errorf("unexpected mkdir response op %q", resp.Op)
	}
	return nil
}

// DeleteEntries deletes 1..256 entries inside remoteParent on the peer without following symlinks.
func (m *FileTransferManager) DeleteEntries(ctx context.Context, remoteParent string, names []string) error {
	if len(names) == 0 || len(names) > maxDeleteBatch {
		return errors.New("delete requires between 1 and 256 entry names")
	}
	rawNames, err := json.Marshal(names)
	if err != nil {
		return err
	}
	resp, err := m.doRPC(ctx, fileWirePacket{
		Op:   "delete",
		ID:   NewTransferGUID(),
		Path: remoteParent,
		Data: string(rawNames),
	})
	if err != nil {
		return err
	}
	if resp.Op != "changed" {
		return fmt.Errorf("unexpected delete response op %q", resp.Op)
	}
	return nil
}

// CancelTransfer cancels an in-flight upload or download by GUID token.
func (m *FileTransferManager) CancelTransfer(ctx context.Context, id string) {
	if !ValidTransferToken(id) {
		return
	}
	m.mu.Lock()
	up := m.uploads[id]
	delete(m.uploads, id)
	rx := m.receives[id]
	delete(m.receives, id)
	dl := m.downloads[id]
	delete(m.downloads, id)
	m.mu.Unlock()

	if up != nil {
		up.abort(errors.New("transfer cancelled"))
	}
	if rx != nil {
		rx.cleanupWithError(errors.New("transfer cancelled"))
	}
	if dl != nil {
		select {
		case dl.errCh <- errors.New("transfer cancelled"):
		default:
		}
	}
	_ = m.sendPacket(ctx, fileWirePacket{Op: "cancel", ID: id})
}

// UploadFile streams localFilePath to remoteDestDir using 32 KiB chunks, 8 MiB sliding window, and SHA-1 + SHA-256 verification.
func (m *FileTransferManager) UploadFile(ctx context.Context, localFilePath, remoteDestDir string) (string, error) {
	return m.uploadFileWithID(ctx, NewTransferGUID(), localFilePath, remoteDestDir)
}

func (m *FileTransferManager) uploadFileWithID(ctx context.Context, id, localFilePath, remoteDestDir string) (string, error) {
	f, totalSize, err := platformOpenRegularNoFollow(localFilePath)
	if err != nil {
		return "", err
	}
	defer f.Close()

	baseName := filepath.Base(localFilePath)
	if !platformValidEntryName(baseName) {
		return "", errors.New("invalid source file name")
	}

	up := &outboundUpload{
		id:         id,
		name:       baseName,
		total:      totalSize,
		acceptedCh: make(chan struct{}),
		doneCh:     make(chan struct{}),
	}
	up.ackCond = sync.NewCond(&up.mu)

	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return "", errors.New("file transfer closed")
	}
	if _, exists := m.uploads[id]; exists {
		m.mu.Unlock()
		return "", errors.New("duplicate transfer ID")
	}
	if len(m.uploads) >= maxConcurrentFileTransfers {
		m.mu.Unlock()
		return "", errors.New("too many concurrent file transfers")
	}
	m.uploads[id] = up
	m.mu.Unlock()

	defer func() {
		m.mu.Lock()
		delete(m.uploads, id)
		m.mu.Unlock()
	}()

	stopCancelWatch := make(chan struct{})
	defer close(stopCancelWatch)
	chunkCtx, cancelChunkWait := context.WithCancel(ctx)
	defer cancelChunkWait()
	go func() {
		defer cancelChunkWait()
		select {
		case <-ctx.Done():
			up.abort(ctx.Err())
			_ = m.sendPacket(m.ctx, fileWirePacket{Op: "cancel", ID: id})
		case <-m.doneCh:
			up.abort(errors.New("file transfer closed"))
		case <-up.doneCh:
		case <-stopCancelWatch:
		}
	}()

	if err := m.sendPacket(ctx, fileWirePacket{
		Op:          "offer",
		ID:          id,
		Name:        baseName,
		Size:        totalSize,
		Destination: remoteDestDir,
	}); err != nil {
		return "", err
	}

	select {
	case <-up.acceptedCh:
	case <-up.doneCh:
		up.mu.Lock()
		uerr := up.err
		up.mu.Unlock()
		if uerr == nil {
			uerr = errors.New("upload rejected")
		}
		return "", uerr
	}

	h1 := sha1.New()
	h256 := sha256.New()
	buf := make([]byte, FileBlockSize)
	var offset int64

	for offset < totalSize {
		// Enforce 8 MiB sliding window of unacknowledged bytes.
		up.mu.Lock()
		for !up.finished && (offset-up.ackedBytes) >= FileWindowBytes {
			up.ackCond.Wait()
		}
		if up.finished {
			uerr := up.err
			up.mu.Unlock()
			return "", uerr
		}
		up.mu.Unlock()

		toRead := FileBlockSize
		if rem := totalSize - offset; rem < int64(toRead) {
			toRead = int(rem)
		}
		n, rerr := io.ReadFull(f, buf[:toRead])
		if rerr != nil {
			_ = m.sendPacket(context.Background(), fileWirePacket{Op: "cancel", ID: id})
			return "", rerr
		}
		chunk := buf[:n]
		_, _ = h1.Write(chunk)
		_, _ = h256.Write(chunk)

		if err := m.sendPacket(chunkCtx, fileWirePacket{
			Op:     "chunk",
			ID:     id,
			Offset: offset,
			Data:   base64.StdEncoding.EncodeToString(chunk),
		}); err != nil {
			return "", err
		}
		offset += int64(n)
		m.emitProgress(TransferProgress{
			ID:          id,
			Name:        baseName,
			Upload:      true,
			Transferred: offset,
			Total:       totalSize,
		})
	}

	if err := m.sendPacket(ctx, fileWirePacket{
		Op:     "end",
		ID:     id,
		Hash:   hex.EncodeToString(h1.Sum(nil)),
		SHA256: hex.EncodeToString(h256.Sum(nil)),
	}); err != nil {
		return "", err
	}

	<-up.doneCh
	up.mu.Lock()
	finalName := up.doneName
	uerr := up.err
	up.mu.Unlock()
	if uerr != nil {
		return "", uerr
	}
	m.emitProgress(TransferProgress{
		ID:          id,
		Name:        baseName,
		Upload:      true,
		Transferred: totalSize,
		Total:       totalSize,
		Done:        true,
		FinalName:   finalName,
	})
	return finalName, nil
}

// DownloadFile requests remoteFilePath via `get` and saves it safely into localDestDir.
func (m *FileTransferManager) DownloadFile(ctx context.Context, remoteFilePath, localDestDir string) (string, error) {
	if !FilePathAllowed(localDestDir) {
		return "", errors.New("local destination directory is not allowed")
	}
	id := NewTransferGUID()
	dl := &expectedDownload{
		destDir: localDestDir,
		recvCh:  make(chan *inboundReceive, 1),
		errCh:   make(chan error, 1),
	}
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return "", errors.New("file transfer closed")
	}
	m.downloads[id] = dl
	m.mu.Unlock()

	defer func() {
		m.mu.Lock()
		delete(m.downloads, id)
		m.mu.Unlock()
	}()

	if err := m.sendPacket(ctx, fileWirePacket{
		Op:   "get",
		ID:   id,
		Path: remoteFilePath,
	}); err != nil {
		return "", err
	}

	var rx *inboundReceive
	select {
	case rx = <-dl.recvCh:
	case err := <-dl.errCh:
		return "", err
	case <-ctx.Done():
		m.CancelTransfer(m.ctx, id)
		return "", ctx.Err()
	case <-m.doneCh:
		return "", errors.New("file transfer closed")
	}

	select {
	case <-rx.doneCh:
		if rx.err != nil {
			return "", rx.err
		}
		return rx.finalName, nil
	case <-ctx.Done():
		m.CancelTransfer(context.Background(), id)
		return "", ctx.Err()
	case <-m.doneCh:
		return "", errors.New("file transfer closed")
	}
}

// HandlePacket parses and routes a validated MsgFileTransfer JSON string received from the peer.
func (m *FileTransferManager) HandlePacket(rawJSON string) {
	var pkt fileWirePacket
	if err := json.Unmarshal([]byte(rawJSON), &pkt); err != nil {
		return
	}
	switch pkt.Op {
	case "open-browser":
		if m.observer.OnOpenBrowserRequested != nil {
			go m.observer.OnOpenBrowserRequested()
		}
		return
	case "priority":
		m.sender.SetFileForeground(pkt.Foreground)
		return
	}

	if !ValidTransferToken(pkt.ID) {
		return
	}

	// Fast-path responses for pending RPCs or active outbound uploads:
	switch pkt.Op {
	case "listed", "changed":
		m.mu.Lock()
		rpc := m.rpcs[pkt.ID]
		m.mu.Unlock()
		if rpc != nil {
			select {
			case rpc.ch <- pkt:
			default:
			}
		}
		return

	case "accept":
		m.mu.Lock()
		up := m.uploads[pkt.ID]
		m.mu.Unlock()
		if up != nil {
			select {
			case <-up.acceptedCh:
			default:
				close(up.acceptedCh)
			}
		}
		return

	case "ack":
		m.mu.Lock()
		up := m.uploads[pkt.ID]
		m.mu.Unlock()
		if up != nil {
			up.mu.Lock()
			if pkt.Offset > up.ackedBytes {
				up.ackedBytes = pkt.Offset
				up.ackCond.Broadcast()
			}
			up.mu.Unlock()
		}
		return

	case "done":
		m.mu.Lock()
		up := m.uploads[pkt.ID]
		m.mu.Unlock()
		if up != nil {
			up.mu.Lock()
			if !up.finished {
				up.doneName = pkt.Name
				up.finished = true
				close(up.doneCh)
				up.ackCond.Broadcast()
			}
			up.mu.Unlock()
		}
		return

	case "error":
		m.mu.Lock()
		rpc := m.rpcs[pkt.ID]
		up := m.uploads[pkt.ID]
		dl := m.downloads[pkt.ID]
		rx := m.receives[pkt.ID]
		if rx != nil {
			delete(m.receives, pkt.ID)
		}
		m.mu.Unlock()

		errText := pkt.Text
		if errText == "" {
			errText = "remote file transfer error"
		}
		if rpc != nil {
			select {
			case rpc.ch <- pkt:
			default:
			}
		}
		if up != nil {
			up.abort(errors.New(errText))
		}
		if dl != nil {
			select {
			case dl.errCh <- errors.New(errText):
			default:
			}
		}
		if rx != nil {
			m.failReceive(rx, errors.New(errText))
		}
		return

	case "cancel":
		m.mu.Lock()
		up := m.uploads[pkt.ID]
		rx := m.receives[pkt.ID]
		if rx != nil {
			delete(m.receives, pkt.ID)
		}
		dl := m.downloads[pkt.ID]
		if dl != nil {
			delete(m.downloads, pkt.ID)
		}
		m.mu.Unlock()
		if up != nil {
			up.abort(errors.New("cancelled by peer"))
		}
		if rx != nil {
			m.failReceive(rx, errors.New("File transfer canceled by the other computer."))
		}
		if dl != nil {
			select {
			case dl.errCh <- errors.New("File transfer canceled by the other computer."):
			default:
			}
		}
		return
	}

	// Disk-touching inbound commands (`list`, `mkdir`, `delete`, `get`, `offer`, `chunk`, `end`)
	// run sequentially on rxWorker to preserve strict chunk ordering without blocking QUIC reads.
	select {
	case m.rxQueue <- pkt:
	case <-m.doneCh:
	}
}

func (m *FileTransferManager) rxWorker() {
	for {
		select {
		case <-m.doneCh:
			return
		case pkt := <-m.rxQueue:
			m.handleDiskPacket(pkt)
		}
	}
}

func (m *FileTransferManager) handleDiskPacket(pkt fileWirePacket) {
	switch pkt.Op {
	case "list":
		items, next, err := ListLocalDirectory(pkt.Path, int(pkt.Offset), pkt.ShowHidden)
		if err != nil {
			m.sendError(pkt.ID, err.Error())
			return
		}
		_ = m.sendPacket(m.ctx, fileWirePacket{
			Op:    "listed",
			ID:    pkt.ID,
			Items: items,
			Next:  next,
		})

	case "mkdir":
		if err := CreateLocalDirectory(pkt.Path, pkt.Data); err != nil {
			m.sendError(pkt.ID, err.Error())
			return
		}
		_ = m.sendPacket(m.ctx, fileWirePacket{
			Op: "changed",
			ID: pkt.ID,
		})

	case "delete":
		var names []string
		if err := json.Unmarshal([]byte(pkt.Data), &names); err != nil {
			m.sendError(pkt.ID, "invalid delete entry list")
			return
		}
		if err := DeleteLocalEntries(pkt.Path, names); err != nil {
			m.sendError(pkt.ID, err.Error())
			return
		}
		_ = m.sendPacket(m.ctx, fileWirePacket{
			Op: "changed",
			ID: pkt.ID,
		})

	case "get":
		if !FilePathAllowed(pkt.Path) {
			m.sendError(pkt.ID, "requested file path is not allowed")
			return
		}
		go func(id, path string) {
			if _, err := m.uploadFileWithID(m.ctx, id, path, ""); err != nil {
				m.sendError(id, err.Error())
			}
		}(pkt.ID, pkt.Path)

	case "offer":
		m.handleInboundOffer(pkt)

	case "chunk":
		m.handleInboundChunk(pkt)

	case "end":
		m.handleInboundEnd(pkt)
	}
}

func (m *FileTransferManager) handleInboundOffer(pkt fileWirePacket) {
	m.mu.Lock()
	dl := m.downloads[pkt.ID]
	delete(m.downloads, pkt.ID)
	m.mu.Unlock()

	if !platformValidEntryName(pkt.Name) || strings.HasSuffix(pkt.Name, tempPartSuffix) || pkt.Size < 0 || pkt.Size > MaxTransferFileSize {
		err := errors.New("invalid file offer metadata")
		if dl != nil {
			select {
			case dl.errCh <- err:
			default:
			}
		}
		m.sendError(pkt.ID, err.Error())
		return
	}

	destDir := strings.TrimSpace(pkt.Destination)
	if dl != nil {
		destDir = dl.destDir
	}
	if !FilePathAllowed(destDir) {
		err := errors.New("destination directory is not allowed")
		if dl != nil {
			select {
			case dl.errCh <- err:
			default:
			}
		}
		m.sendError(pkt.ID, err.Error())
		return
	}
	if dl == nil && m.AuthorizeUpload != nil && !m.AuthorizeUpload(destDir, pkt.Name, pkt.Size) {
		_ = m.sendPacket(m.ctx, fileWirePacket{Op: "cancel", ID: pkt.ID})
		return
	}

	tmpFile, tmpPath, err := platformCreateExclusiveTemp(destDir)
	if err != nil {
		if dl != nil {
			select {
			case dl.errCh <- err:
			default:
			}
		}
		m.sendError(pkt.ID, err.Error())
		return
	}

	rx := &inboundReceive{
		id:         pkt.ID,
		name:       pkt.Name,
		destDir:    destDir,
		tempPath:   tmpPath,
		file:       tmpFile,
		sha1Hash:   sha1.New(),
		sha256Hash: sha256.New(),
		expectedSz: pkt.Size,
		doneCh:     make(chan struct{}),
	}

	var replaced *inboundReceive
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		rx.cleanupWithError(errors.New("file transfer closed"))
		return
	}
	if existing, exists := m.receives[pkt.ID]; exists {
		replaced = existing
	} else if len(m.receives) >= maxConcurrentFileTransfers {
		m.mu.Unlock()
		err := errors.New("too many concurrent file transfers")
		rx.cleanupWithError(err)
		if dl != nil {
			select {
			case dl.errCh <- err:
			default:
			}
		}
		m.sendError(pkt.ID, err.Error())
		return
	}
	m.receives[pkt.ID] = rx
	m.mu.Unlock()

	if replaced != nil {
		replaced.cleanupWithError(errors.New("transfer superseded"))
	}

	if dl != nil {
		select {
		case dl.recvCh <- rx:
		default:
		}
	}

	_ = m.sendPacket(m.ctx, fileWirePacket{
		Op: "accept",
		ID: pkt.ID,
	})
}

func (m *FileTransferManager) failReceive(rx *inboundReceive, err error) {
	rx.cleanupWithError(err)
	m.emitProgress(TransferProgress{ID: rx.id, Name: rx.name, Err: err})
}

func (m *FileTransferManager) handleInboundChunk(pkt fileWirePacket) {
	m.mu.Lock()
	rx := m.receives[pkt.ID]
	m.mu.Unlock()
	if rx == nil {
		return
	}

	written, acknowledged, err := rx.writeChunk(pkt)
	if err != nil {
		m.mu.Lock()
		if m.receives[pkt.ID] != rx {
			m.mu.Unlock()
			return
		}
		delete(m.receives, pkt.ID)
		m.mu.Unlock()
		m.failReceive(rx, err)
		m.sendError(pkt.ID, err.Error())
		return
	}
	if acknowledged {
		_ = m.sendPacket(context.Background(), fileWirePacket{Op: "ack", ID: pkt.ID, Offset: written})
	}
	m.emitProgress(TransferProgress{
		ID:          pkt.ID,
		Name:        rx.name,
		Transferred: written,
		Total:       rx.expectedSz,
	})
}

func (rx *inboundReceive) writeChunk(pkt fileWirePacket) (int64, bool, error) {
	rx.mu.Lock()
	defer rx.mu.Unlock()
	if rx.file == nil {
		return 0, false, errors.New("transfer cancelled")
	}
	if pkt.Offset != rx.written {
		return 0, false, errors.New("unexpected chunk offset")
	}
	raw, err := base64.StdEncoding.DecodeString(pkt.Data)
	if err != nil || len(raw) == 0 || len(raw) > FileBlockSize {
		return 0, false, errors.New("invalid chunk payload")
	}
	if rx.written+int64(len(raw)) > rx.expectedSz {
		return 0, false, errors.New("chunk exceeds declared file size")
	}
	if _, err := rx.file.Write(raw); err != nil {
		return 0, false, err
	}
	_, _ = rx.sha1Hash.Write(raw)
	_, _ = rx.sha256Hash.Write(raw)
	rx.written += int64(len(raw))

	// Send cumulative ACKs to advance the sender's sliding window.
	acknowledged := rx.written == rx.expectedSz || rx.written-rx.lastAckSent >= int64(FileBlockSize*4)
	if acknowledged {
		rx.lastAckSent = rx.written
	}
	return rx.written, acknowledged, nil
}

func (m *FileTransferManager) handleInboundEnd(pkt fileWirePacket) {
	m.mu.Lock()
	rx := m.receives[pkt.ID]
	delete(m.receives, pkt.ID)
	m.mu.Unlock()
	if rx == nil {
		return
	}

	if rx.written != rx.expectedSz {
		m.failReceive(rx, errors.New("incomplete file transfer"))
		m.sendError(pkt.ID, "incomplete file transfer")
		return
	}

	expectedSHA1 := strings.ToLower(strings.TrimSpace(pkt.Hash))
	actualSHA1 := hex.EncodeToString(rx.sha1Hash.Sum(nil))
	if len(expectedSHA1) != 40 || expectedSHA1 != actualSHA1 {
		m.failReceive(rx, errors.New("file SHA-1 integrity verification failed"))
		m.sendError(pkt.ID, "file integrity verification failed")
		return
	}

	expectedSHA256 := strings.ToLower(strings.TrimSpace(pkt.SHA256))
	if expectedSHA256 != "" {
		actualSHA256 := hex.EncodeToString(rx.sha256Hash.Sum(nil))
		if len(expectedSHA256) != 64 || expectedSHA256 != actualSHA256 {
			m.failReceive(rx, errors.New("file SHA-256 integrity verification failed"))
			m.sendError(pkt.ID, "file integrity verification failed")
			return
		}
	}

	if err := rx.file.Sync(); err != nil {
		m.failReceive(rx, err)
		m.sendError(pkt.ID, err.Error())
		return
	}
	if err := rx.file.Close(); err != nil {
		rx.file = nil
		m.failReceive(rx, err)
		m.sendError(pkt.ID, err.Error())
		return
	}
	rx.file = nil

	finalName, err := platformAtomicClaimFinalPath(rx.tempPath, rx.destDir, rx.name)
	if err != nil {
		m.failReceive(rx, err)
		m.sendError(pkt.ID, err.Error())
		return
	}
	rx.tempPath = ""
	rx.finalName = finalName
	close(rx.doneCh)

	_ = m.sendPacket(m.ctx, fileWirePacket{
		Op:   "done",
		ID:   pkt.ID,
		Name: finalName,
	})
	m.emitProgress(TransferProgress{
		ID:          pkt.ID,
		Name:        rx.name,
		Upload:      false,
		Transferred: rx.expectedSz,
		Total:       rx.expectedSz,
		Done:        true,
		FinalName:   finalName,
	})
}
