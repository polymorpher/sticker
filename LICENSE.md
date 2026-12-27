# Stickerize software license

Copyright © 2026 the Stickerize copyright holders

SPDX-License-Identifier: GPL-3.0-only

The first-party iOS software described below is free software. You can redistribute it and/or
modify it under the terms of the GNU General Public License, version 3 only, as published by the
Free Software Foundation. A copy of the license is in [COPYING](COPYING).

This software is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY,
without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
See the GNU General Public License for more details.

## Scope

The grant covers first-party software in `stickerize/`, including the app, extensions, shared
Swift libraries, build configuration, project generation scripts and associated tests.
The following are outside this grant.

- The macOS command-line tool and Signal Desktop export code. Paths relative to
  `stickerize/StickerizeKit/` are `Sources/stickerize/`,
  `Sources/StickerizeKit/SignalAPNG.swift`, `Sources/StickerExport/PaletteAPNG.swift`,
  `Sources/StickerExport/SignalAnimatedEncoder.swift`, `Sources/StickerExport/SignalPackExport.swift`,
  `Tests/StickerExportTests/CLISignalTests.swift` and `Tests/StickerExportTests/SignalPackExportTests.swift`.
  These paths include or support work from [contribution 1](https://github.com/polymorpher/sticker/pull/1).
  No new license for that work is granted here.
- The Stickerize name and marks, icons, illustrations, sample media, documentation and user content.
  No trademark rights are granted.
- Third-party software and its notices retain their own terms. The app includes the
  [libwebp license](stickerize/App/libwebp-LICENSE.txt).

## Distribution

You may sell copies under GPLv3 subject to its conditions, including the applicable source
and redistribution requirements. The copyright holders may also offer their own work under
separate terms. This notice grants no exception to GPLv3 for a store or any other distributor.
A separate distribution agreement must cover all relevant rights, including those of contributors.
