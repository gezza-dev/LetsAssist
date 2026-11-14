// Development exports only. Finder artwork is file metadata, never PNG pixels.
import AppKit
import Foundation

guard CommandLine.arguments.count >= 3,
      let artwork = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fputs("Usage: swift set-app-icon-file-previews.swift high-resolution.png export.png [...]\n", stderr)
    exit(1)
}
for filename in CommandLine.arguments.dropFirst(2) {
    guard FileManager.default.fileExists(atPath: filename),
          NSWorkspace.shared.setIcon(artwork, forFile: filename, options: []) else {
        fputs("Could not set Finder preview: \(filename)\n", stderr)
        exit(1)
    }
}
print("Finder previews updated for \(CommandLine.arguments.count - 2) PNG files; image pixels unchanged.")
