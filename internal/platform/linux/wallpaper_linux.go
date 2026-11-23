//go:build linux

package linux

import (
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/png"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"golang.org/x/sys/unix"
)

const plasmaWallpaperPrelude = `
function group(d) {
	const root = ConfigFile("plasma-org.kde.plasma.desktop-appletsrc", "Containments");
	return ConfigFile(ConfigFile(ConfigFile(ConfigFile(root, String(d.id)), "Wallpaper"), "org.kde.image"), "General");
}
function desktop(p) {
	return desktopsForActivity(p.activity).find(d => d.id === p.desktopId);
}
`

var plasmaWallpaperScripts = map[string]string{
	"probe": `print(JSON.stringify({available: typeof ConfigFile === "function" && typeof desktopsForActivity === "function"}));`,
	"snapshot": `
const matches = desktopsForActivity(currentActivity()).filter(d => {
	if (d.screen < 0) return false;
	const r = screenGeometry(d.screen);
	return Math.round(r.x) === p.X && Math.round(r.y) === p.Y && Math.round(r.width) === p.Width && Math.round(r.height) === p.Height;
});
if (matches.length !== 1) throw new Error("The shared desktop is ambiguous");
const d = matches[0], g = group(d), keys = g.keyList;
print(JSON.stringify({activity: currentActivity(), desktopId: d.id, plugin: d.wallpaperPlugin,
	hadImage: keys.indexOf("Image") >= 0, image: String(g.readEntry("Image") || ""),
	hadFill: keys.indexOf("FillMode") >= 0, fill: String(g.readEntry("FillMode") || "")}));`,
	"hide": `
const d = desktop(p);
if (!d || d.wallpaperPlugin !== p.plugin) throw new Error("Desktop changed before wallpaper override");
const g = group(d), keys = g.keyList;
if ((keys.indexOf("Image") >= 0) !== p.hadImage || String(g.readEntry("Image") || "") !== p.image ||
	(keys.indexOf("FillMode") >= 0) !== p.hadFill || String(g.readEntry("FillMode") || "") !== p.fill)
	throw new Error("Wallpaper settings changed before override");
d.wallpaperPlugin = "org.kde.image";
d.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
d.writeConfig("Image", p.assetURI);
d.writeConfig("FillMode", 2);
d.reloadConfig();
print(JSON.stringify({status: "hidden"}));`,
	"restore": `
const d = desktop(p);
if (!d || String(group(d).readEntry("Image") || "") !== p.assetURI) {
	print(JSON.stringify({status: "preserved"}));
} else {
	const g = group(d), active = d.wallpaperPlugin === "org.kde.image";
	const live = active && p.plugin === "org.kde.image";
	function restoreEntry(key, had, value, defaultValue) {
		// Applet.writeConfig updates the live wallpaper's QML properties.
		// ConfigFile alone only changes the saved settings.
		if (live) d.writeConfig(key, had ? value : defaultValue);
		else if (had) g.writeEntry(key, value);
		if (!had) g.deleteEntry(key);
	}
	d.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
	restoreEntry("Image", p.hadImage, p.image, "");
	if (String(g.readEntry("FillMode")) === "2") {
		restoreEntry("FillMode", p.hadFill, Number(p.fill), 2);
	}
	if (active && !live) d.wallpaperPlugin = p.plugin;
	d.reloadConfig();
	print(JSON.stringify({status: "restored"}));
}`,
}

type linuxWallpaper struct {
	provider *Provider
	mu       sync.Mutex
	lease    *os.File
}

func (w *linuxWallpaper) evaluate(operation string, payload any, reply any) error {
	data, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	var out []byte
	switch {
	case desktopNamed("KDE"):
		script := plasmaWallpaperPrelude + "const p = " + string(data) + ";\n" + plasmaWallpaperScripts[operation]
		out, err = desktopCommand("qdbus6", "org.kde.plasmashell", "/PlasmaShell", "org.kde.PlasmaShell.evaluateScript", script)
	case desktopNamed("GNOME") && desktopHelper("letsassist-gnome.py") != "":
		out, err = desktopCommand("/usr/bin/python3", "-I", desktopHelper("letsassist-gnome.py"), "wallpaper", operation, string(data))
	default:
		return errors.New("desktop wallpaper control is unavailable")
	}
	if err != nil {
		return err
	}
	if err = json.Unmarshal(out, reply); err != nil {
		return fmt.Errorf("desktop rejected wallpaper %s", operation)
	}
	return nil
}

func (w *linuxWallpaper) Supported() bool {
	var reply struct{ Available bool }
	return w.evaluate("probe", nil, &reply) == nil && reply.Available
}

type wallpaperRecovery struct {
	Asset    string
	Snapshot json.RawMessage
}

func wallpaperRecoveryDir() (string, error) {
	cache, err := os.UserCacheDir()
	if err != nil {
		return "", err
	}
	dir := filepath.Join(cache, "LetsAssist", "wallpaper")
	if desktopNamed("GNOME") {
		dir = filepath.Join(dir, "gnome")
	} else {
		dir = filepath.Join(dir, "plasma")
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return "", err
	}
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() || info.Mode().Perm()&0077 != 0 {
		return "", errors.New("wallpaper recovery directory is not private")
	}
	return dir, nil
}

func openWallpaperLease(dir string) (*os.File, error) {
	path := filepath.Join(dir, "lock")
	fd, err := unix.Open(path, unix.O_CREAT|unix.O_RDWR|unix.O_CLOEXEC|unix.O_NOFOLLOW, 0600)
	if err != nil {
		return nil, err
	}
	if err := unix.Flock(fd, unix.LOCK_EX|unix.LOCK_NB); err != nil {
		_ = unix.Close(fd)
		return nil, err
	}
	return os.NewFile(uintptr(fd), path), nil
}

func (w *linuxWallpaper) Hide() error {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.lease != nil {
		return nil
	}
	dir, err := wallpaperRecoveryDir()
	if err != nil {
		return err
	}
	lease, err := openWallpaperLease(dir)
	if err != nil {
		return err
	}
	if err := w.hide(dir); err != nil {
		_ = lease.Close()
		return err
	}
	w.lease = lease
	return nil
}

func (w *linuxWallpaper) hide(dir string) error {
	if _, err := os.Stat(filepath.Join(dir, "recovery.json")); err == nil {
		// Restore the previous snapshot first. This also recovers an interrupted session.
		if err := w.restore(dir); err != nil {
			return err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	var region screenRegion
	if desktopNamed("KDE") {
		s, err := w.provider.ensureSession()
		if err != nil {
			return err
		}
		region, err = s.captureRegion()
		if err != nil {
			return err
		}
	}
	var snapshot map[string]json.RawMessage
	if err := w.evaluate("snapshot", region, &snapshot); err != nil {
		return err
	}
	if len(snapshot) == 0 {
		return errors.New("desktop returned an empty wallpaper snapshot")
	}
	asset, err := os.CreateTemp(dir, "session-*.png")
	if err != nil {
		return err
	}
	if err := errors.Join(png.Encode(asset, image.NewGray(image.Rect(0, 0, 1, 1))), asset.Sync(), asset.Close()); err != nil {
		_ = os.Remove(asset.Name())
		return err
	}
	snapshot["assetURI"], _ = json.Marshal((&url.URL{Scheme: "file", Path: asset.Name()}).String())
	saved, _ := json.Marshal(snapshot)
	recovery, _ := json.Marshal(wallpaperRecovery{Asset: filepath.Base(asset.Name()), Snapshot: saved})
	journal := filepath.Join(dir, "recovery.json")
	if err := saveWallpaperRecovery(journal, recovery); err != nil {
		_ = os.Remove(asset.Name())
		return err
	}
	var reply struct{ Status string }
	err = w.evaluate("hide", snapshot, &reply)
	if err == nil && reply.Status == "hidden" {
		return nil
	}
	return errors.Join(fmt.Errorf("wallpaper override failed (status %q)", reply.Status), err, w.restore(dir))
}

func saveWallpaperRecovery(path string, data []byte) error {
	file, err := os.CreateTemp(filepath.Dir(path), "recovery-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, err = file.Write(data)
	if err := errors.Join(err, file.Sync(), file.Close()); err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}

func (w *linuxWallpaper) Restore() error {
	if !desktopNamed("KDE") && !desktopNamed("GNOME") {
		return nil
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	dir, err := wallpaperRecoveryDir()
	if err != nil {
		return err
	}
	if w.lease == nil {
		if _, err := os.Stat(filepath.Join(dir, "recovery.json")); errors.Is(err, os.ErrNotExist) {
			return nil
		}
		lease, err := openWallpaperLease(dir)
		if err != nil {
			return err
		}
		defer lease.Close()
		return w.restore(dir)
	}
	if err := w.restore(dir); err != nil {
		return err
	}
	err = w.lease.Close()
	w.lease = nil
	return err
}

func (w *linuxWallpaper) restore(dir string) error {
	journal := filepath.Join(dir, "recovery.json")
	raw, err := os.ReadFile(journal)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	var saved wallpaperRecovery
	if err := json.Unmarshal(raw, &saved); err != nil {
		return err
	}
	if filepath.Base(saved.Asset) != saved.Asset || !strings.HasPrefix(saved.Asset, "session-") || !strings.HasSuffix(saved.Asset, ".png") {
		return errors.New("invalid wallpaper recovery image")
	}
	var snapshot map[string]json.RawMessage
	if err := json.Unmarshal(saved.Snapshot, &snapshot); err != nil || len(snapshot) == 0 {
		return errors.New("invalid wallpaper recovery snapshot")
	}
	asset := filepath.Join(dir, saved.Asset)
	snapshot["assetURI"], _ = json.Marshal((&url.URL{Scheme: "file", Path: asset}).String())
	var reply struct{ Status string }
	if err := w.evaluate("restore", snapshot, &reply); err != nil {
		return err
	}
	if reply.Status != "restored" && reply.Status != "preserved" {
		return fmt.Errorf("wallpaper restore failed (status %q)", reply.Status)
	}
	if err := os.Remove(journal); err != nil {
		return err
	}
	_ = os.Remove(asset)
	return nil
}
