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

## Source and independent builds

The GPLv3 grant above covers the listed software. You may build, modify, share and sell
copies under GPLv3, subject to its conditions, including the applicable source and
redistribution requirements. The existence of an official App Store edition does not
limit these rights.

## Official Apple App Store edition

For the official Stickerize app and its extensions delivered through the Apple App Store,
the application provider licenses its own code to end users separately under the
[Apple Standard EULA](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/).
The provider distributes this edition using its own rights and permissions from other
rights holders. Third-party components retain their applicable licenses and notices.

This arrangement is specific to the official distribution. It grants no GPLv3 exception
to other distributors. Selecting Release in Xcode does not change the
license of a copy obtained under GPLv3.

## Contributions

Before including outside work in the official edition, the provider must have permission
to distribute it on the terms above. If the existing license is insufficient, obtain a
separate grant from the rights holder or leave the work out of that edition. A GPL-only
contribution by itself provides no such separate grant.
