# Remote toolbar icons

These vector sources preserve the five original symbols, their image-list index
order and the original icon colour `#183757`. The shared `RemoteSessionForm.lfm`
contains transparent, antialiased raster versions at 24, 36, 48, 72, 96, 144 and
192 physical pixels. The icon footprint remains 24 logical pixels. Lazarus's
existing `TImageList` selects the appropriate resolution for DPI and Cocoa's
backing scale; the form remains editable in its designer.

To regenerate the embedded images, use Node.js with Sharp available:

```sh
node scripts/update-remote-toolbar-icons.cjs
```

Use `NODE_PATH` if Sharp is installed outside the repository. Neither Sharp nor
these SVG files are needed at application runtime. The generated `Bitmap` and
`BitmapAdv` properties use Lazarus's standard image-list serialization.
