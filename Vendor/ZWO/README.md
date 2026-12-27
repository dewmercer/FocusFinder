# ZWO ASI Camera SDK

Copied unchanged from the author's Collimation Buddy project on 2026-12-27.

- Version: 1.42 (`ASI_linux_mac_SDK_V1.42.tar.bz2`, inside `ASI_Camera_SDK.zip`)
- Source: ZWO's developer downloads, https://www.zwoastro.com/layouts/download-others/ ("ASI Camera SDK"); SHA-256 of the zip as downloaded on 2026-12-12: `2293e356266d3d65e53af220080dc38e0c0c200d8697109c8460361f3fb111e7`
- License: MIT-style, "Copyright (c) 2015, ZWO Company" (see `LICENSE.txt`)
- `include/ASICamera2.h`: the SDK's header, unchanged
- `lib/libASICamera2.dylib`: the SDK's arm64 and x86_64 libraries merged into one. Its install name is `@rpath/libASICamera2.dylib`, and it loads `@rpath/libusb-1.0.0.dylib` from `Vendor/libusb`. SHA-256: `49d26ab3e275393cc721918bae85889dd14899b89ab4db0c69bd745460383c5a`
