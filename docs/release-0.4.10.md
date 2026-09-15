# LetsAssist 0.4.10

User-validated reference release, succeeding 0.4.9.

- General sections are ordered as Connection approval, Screen sharing, Theme, and Connection.
- Network authentication now uses Personal Access Token and Setup key radio buttons, matching the Theme controls. Personal Access Token remains the default.
- Clicking either label selects its radio button. Switching methods preserves the entered credentials, and token verification remains available only for Personal Access Token. Saved authentication preferences retain their existing behavior.
- Layouts use standard Lazarus controls and updated .lfm resources, including theme-aware labels and DPI-aware spacing below the authentication choices.

Validation covers section order, radio selection and clickable labels, credential preservation and persistence, theme colors, and layout at 100%, 150%, and 300% scaling. Release checks include application tests, protocol/version consistency, settings tests, package hashes, and portable extraction.

Use 0.4.10 on both peers: ALPN is version-specific. Standard packages are LetsAssist-0.4.10.zip and LetsAssist-0.4.10-portable.exe; the local runtime remains in artifacts/bin.
