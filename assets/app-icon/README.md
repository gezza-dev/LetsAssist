# LetsAssist application icon

`letsassist.svg` is the editable vector master for the approved LA ribbon monogram and pointer
(proposal 3, revision 5). It contains only vector shapes and gradients,
with transparent space outside the rounded azure tile. There are no embedded
images, fonts, external references or dependencies on the generated mockup.

Regenerate using Node.js with Sharp installed:

```sh
node scripts/generate-app-icons.cjs
# Optional explicit output folder:
node scripts/generate-app-icons.cjs /path/to/LetsAssist-Icons
```

Use `NODE_PATH` when Sharp is installed outside the repository. On macOS the
script uses the system `iconutil` to create `macOS/LetsAssist.icns`. Elsewhere,
the PNG iconset is generated and can be assembled with `iconutil` on a Mac.
These are development tools, not application runtime dependencies.
On macOS Swift/AppKit also assigns the PNG files a high-resolution Finder
file icon. This is metadata only: the PNG dimensions and pixels stay intact.
Finder enlarges small PNGs to its thumbnail size otherwise, causing blur.
These browsing previews must not be used to judge 16/32-pixel legibility;
use the native-size contact sheet or view the actual PNG at its pixel size.
Package with macOS metadata preservation (for example `ditto -c -k
--sequesterRsrc --keepParent LetsAssist-Icons LetsAssist-Icons.zip`). Copies
through tools/filesystems that discard resource forks or FinderInfo lose
only the custom file previews; the icon image contents remain valid.

Exports: independent rasterizations from the SVG at 16, 20, 24, 32, 40, 48,
64, 72, 80, 96, 128, 160, 192, 256, 512 and 1024 pixels; ten macOS 1x/2x
iconset slots; fourteen Windows ICO entries. All preserve alpha transparency.
PNG exports are tagged sRGB with consistent 96-DPI metadata; the pixel sizes
and the macOS iconset slot names determine their actual display dimensions.
Small ICO entries are 32-bit DIB with an AND mask; the 256-pixel entry is PNG.

`Preview.png` places the smaller exports at their native pixel dimensions on
light and dark backgrounds. `Preview.html` also shows CSS-pixel sizes at 100%
browser zoom; CSS and physical pixels differ on Retina displays. The manifest
records the master hash, renderer versions, sizes and file hashes.

Visual legibility tests on physical ARM64/Intel Macs and Windows computers,
including Retina and different DPI scaling, are pending. Check the LA monogram,
pointer outline and transparency in Finder/Dock, Explorer/taskbar and small
list views. If a small version needs optical adjustment, modify or extend the
vector master and regenerate; do not edit the bitmap independently.

Approved native resources are checked in: `LetsAssist.icns` in this folder,
and `src/gui/LetsAssist.ico` beside the Windows Lazarus project. Lazarus's
`General/Icon Value="False"` means that the project icon is not empty: the
IDE reads the adjacent ICO and generates `MAINICON` in the application RES.
LCL loads this resource during `Application.Initialize`; no parallel form
icons or external image loads are required. The generated RES stays ignored.
The Windows portable launcher embeds the same ICO in its own resources.

After an approved SVG change, regenerate and update the project resources:

```sh
node scripts/generate-app-icons.cjs --update-project-assets
```

This explicit option also writes `native-icons.json` with source/resource
hashes. Ordinary export generation does not overwrite project resources.
Review and commit the SVG, both native resources and the hash manifest
together. Windows builds use the checked-in ICO without Node/Sharp/Swift.

Both macOS build paths (Lazarus development and signed application bundle)
call `scripts/install-macos-app-icon.py` before signing/auditing. It copies
only the ICNS bytes into `Contents/Resources` and declares `CFBundleIconFile`.
Finder-specific PNG file icons are not part of the bundle. The audit checks
the icon against the approved resource; Universal packaging checks that all
non-executable resources agree between ARM64 and Intel. Changing resources
requires signing the complete bundle again, preserving its bundle identifier
and existing signing identity. App icon changes do not require a version bump.

Linux uses the same approved multi-resolution ICO for the LCL application and
Qt window icon. `linux/*.png` contains lossless RGBA exports of every existing
ICO entry (Pillow `ico.getimage(size)`), without resizing or redesign. The user
menu installer registers these in hicolor and installs the approved SVG in the
scalable slot. No image conversion tool is needed to build or run the app.
`prepare-linux-runtime.sh` prepares both the window icon and a development
launcher/menu installer; distribution packaging includes the same resources.
