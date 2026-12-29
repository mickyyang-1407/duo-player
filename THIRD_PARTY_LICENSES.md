# Third-Party Licenses

DuoPlayer's own Swift source code is licensed under the **MIT License** (see [`LICENSE`](LICENSE)).

DuoPlayer optionally links against the following open-source library as a **dynamic framework**:

## VLCKit 4.0 (libvlc / libsmb2 / libdsm)

- **Copyright**: © VideoLAN team and contributors
- **License**: GNU Lesser General Public License v2.1 or later (**LGPL-2.1-or-later**)
- **Official source & downloads**:
  - https://code.videolan.org/videolan/VLCKit
  - https://code.videolan.org/videolan/vlc
  - https://download.videolan.org/cocoapods/unstable/
- **How DuoPlayer links VLCKit**:
  - `VLCKit.xcframework` is **not** committed to this repository (download locally with `./scripts/fetch-vlckit.sh`).
  - It is embedded as a dynamic framework (`Embed & Sign`), allowing users and distributors to replace or relink it with a compatible LGPL-2.1+ build of `VLCKit.xcframework`.
  - A copy of the LGPL-2.1 license text is available at https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html.

## Sub-libraries bundled inside upstream VLCKit 4.0

Upstream `VLCKit.xcframework` builds include open-source codecs and network libraries (such as FFmpeg, libsmb2, libdsm, libssh2, dav1d, opus, and gcrypt). Please refer to the upstream VideoLAN VLCKit repository for complete per-library copyright and license notices.
