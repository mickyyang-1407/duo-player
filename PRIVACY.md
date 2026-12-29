# Privacy Policy — DuoPlayer

Last updated: 2026-12-29

DuoPlayer is a local and network media player designed with privacy by default.

## Data Collection

- **No tracking or analytics**: DuoPlayer does not include third-party analytics, advertising, or crash-reporting SDKs.
- **No developer servers**: DuoPlayer does not send your files, watch history, server addresses, or credentials to UTUVO or any third party.

## Credentials & Local Storage

- **iOS Keychain**: Passwords for SMB, WebDAV, FTP, and SFTP servers—as well as custom HTTP authorization cookies—are stored strictly in the device's encrypted iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **On-device playback state**: Playlists, bookmarks, playback progress, and server hostnames (without passwords) remain inside the app's local sandbox container.

## Permissions Used

- **Local Network / Bonjour**: Used solely to discover and stream from your own LAN devices (SMB, WebDAV, FTP, SFTP, HTTP) and to run the optional, PIN-protected Wi-Fi file transfer server while enabled.
- **Photo Library**: Used only when you choose to import media from Photos or save a video snapshot to Photos.
- **Files / Document Sharing**: Used only for media files and external subtitles you place in or import into DuoPlayer.

## Network Connections

Network connections are made only to servers, streams, or IPTV playlists that you explicitly open or configure.

## Contact

For privacy questions or issues, please open an issue at:
https://github.com/mickyyang-1407/duo-player/issues
