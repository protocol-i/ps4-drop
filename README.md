# PS4 Drop

PS4 Drop is a Flutter client for browsing and uploading files to a PlayStation 4 running GoldHEN FTP. The project targets Android, iOS, macOS, Windows and Linux.

## Connect and transfer

Use a trusted private network. FTP is unencrypted. Turn on GoldHEN FTP on port 2121, enter the console IPv4 address and connect. Find PS4 uses a local broadcast and may be unavailable on iOS or isolated Wi-Fi. Enter the IP directly in that case. Confirm the address before sending.

## Upload queue

Select **Upload files** and choose one or more files. Review each destination and the combined size, then confirm. Transfers run one at a time. Progress shows the active file’s average speed and estimated remaining time. Search the console list by filename within any tab.

**Stop after this file** leaves the remaining uploads in the queue. **Retry unfinished files** restarts failed and waiting files from the beginning and skips verified files. Reconnect to the same address after a network failure. The queue stays in memory until you close the app, change consoles, clear it or confirm a new batch. Existing names are reported as failures to prevent overwrites.

Packages go to /data/pkg and other files to /data/PS4Drop. Move corrects packages in /data/Pkg. The app checks the directory listing before publishing the temporary file and checks its size again after reconnecting. Size verification cannot detect same-size corruption. Installation is separate on the console.

Keep both devices awake and the app in front. The phone picker may first cache a copy. Check free space on both devices, including room for installation. No resume. A failed transfer may leave a hidden .drop-*.part in the destination. Check its name and size in an FTP client before removing it. Do not run parallel transfers with the same name.

## Local settings

Set the optional environment variable `PS4_DROP_HOST` to prefill a console IP. On macOS, `PS4_DROP_CONNECT=1` connects on startup or uses discovery if the address is blank. If a firewall blocks FTP, check the app rule for the console address and passive data ports.

## Building
Install Flutter with Dart 3.14 or compatible and the target OS toolchain. Run flutter pub get and flutter test from this directory.

* Android — flutter build apk --release (development signing key for personal tests)
* macOS — flutter build macos --release
* iOS — open ios/Runner.xcworkspace in Xcode, select a unique bundle identifier and signing team, connect an iPhone and Run. Allow Local Network access.
* Windows — flutter build windows --release on Windows with Visual Studio Desktop development with C++. Keep the entire Release folder.
* Linux — flutter build linux --release on Linux with GTK 3 development files, clang, cmake, ninja and pkg-config. Keep the entire bundle.

Optional desktop builds use .github/workflows/desktop.yml with this directory as repository root. Start manually from GitHub Actions. No files are published by this app.
