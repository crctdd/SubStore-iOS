<p align="center">
  <img src="SubStore/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="180" alt="SubStore iOS Icon">
</p>


# SubStore iOS

Bundle ID: `com.crctdd.substore`  
App name: `SubStore`

A native SwiftUI client for a self-hosted Sub-Store backend reachable through Tailscale. Every screen (subscriptions, collections, files, shares, sync, archive, logs, icons, settings, rule editors) is native Swift; no web UI is bundled.

## Architecture

- App: Swift + SwiftUI (iOS 15+), native requests via `URLSession`
- Code editor tools: `native-editor-tools.js` (format / detect language), built from the pinned official `sub-store-org/Sub-Store-Front-End` sources and run in JavaScriptCore, no WebView
- Backend: your Ubuntu/Docker Sub-Store server
- Tailscale mode: stores the user's Tailnet address and backend port in `UserDefaults`

The app does **not** create or control a Tailscale VPN tunnel. iOS must already be connected to the tailnet using the Tailscale app or another compatible Tailscale implementation. This app only uses the resulting xx.xx.xx.xx address to reach Sub-Store.

## Backend configuration

The backend URL, Tail IP, and port are empty on first launch. The values shown in the connection screen are placeholders only. After the user saves a configuration, it is persisted in `UserDefaults`; no user address is compiled into the app.

Starting with iOS 1.0.9, **Backend URL Manager** keeps multiple Tailnet, LAN, HTTPS, or public VPS backend addresses. Tap an address to activate it immediately, swipe left to remove it, or long-press and drag to reorder it. 

## GitHub Actions build

1. Create a GitHub repository.
2. Upload this entire folder.
3. Open **Actions → Build SubStore IPA → Run workflow**.
4. Download the `SubStore-IPA` artifact.
5. `SubStore.ipa` is unsigned and intended for TrollStore / compatible signing workflows.

The workflow clones the pinned official Sub-Store frontend only to build `native-editor-tools.js`, generates the Xcode project with XcodeGen, builds the app unsigned, and packages `Payload/SubStore.app` into an IPA.

## Local macOS build

```bash
brew install xcodegen
bash ./scripts/build_frontend.sh
xcodegen generate
bash ./scripts/verify_info_plist.sh SubStore/Info.plist "post-XcodeGen source plist"
xcodebuild -project SubStore.xcodeproj -scheme SubStore -configuration Release -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
bash ./scripts/verify_info_plist.sh build/Build/Products/Release-iphoneos/SubStore.app/Info.plist "built app plist"
bash ./scripts/package_ipa.sh
bash ./scripts/verify_info_plist.sh output/SubStore.ipa "packaged IPA plist"
```

## Upstream / licenses

- Sub-Store backend: AGPL-3.0
- Sub-Store-Front-End: GPL-3.0
- This wrapper project is provided under GPL-3.0-or-later to remain compatible with the bundled frontend.

Upstream project: `sub-store-org/Sub-Store-Front-End`.

### GitHub Web 上传注意
如果通过 GitHub 网页上传源码，Shell 脚本的可执行位可能不会被保留。本项目工作流已使用 `bash ./scripts/*.sh` 调用，因此不依赖 executable bit。
