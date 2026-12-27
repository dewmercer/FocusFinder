# libusb

ZWO's camera SDK (`Vendor/ZWO`) needs libusb. Copied unchanged from the author's Collimation Buddy project on 2026-12-27.

- Version: 1.0.30
- Source: https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2 (SHA-256 `fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf`), from https://libusb.info
- License: GNU Lesser General Public License 2.1 (see `COPYING`)
- The source is unmodified. `libusb-1.0.0.dylib` is universal (arm64 and x86_64), built for macOS 15.0 with install name `@rpath/libusb-1.0.0.dylib` and the configure override `ac_cv_func_pipe2=no`, because `pipe2` only exists from macOS 27. SHA-256: `2f916e9760a7ba078362cb481e3755302dce9faa98f520d929f5eb75c21de458`
- The app links it dynamically and embeds it as a separate, replaceable library in Contents/Frameworks.
