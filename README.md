# frame.
**Your camera. Your studio.**

A local-first macOS recording studio for creators. No accounts, subscriptions or watermarks.

## Public beta 0.4.0
- Native camera and microphone recording, including supported 4K formats.
- Continuity Camera and compatible USB cameras.
- Framing guides, teleprompter, audio meters and take review.
- Experimental cinematic bokeh with adjustable strength and edge softness. The processed MOV is rendered after recording; the original is retained.
- Optional Insta360 Link 2C hardware controls when built with the vendor SDK.

## Installation
macOS 14 or later recommended. Download the DMG from Releases when available, drag Frame into Applications, and grant camera and microphone access. Beta builds are ad-hoc signed, not Apple notarized; macOS may require approval in Privacy & Security after attempting to open the app. Only approve builds you trust.

## Build from source
Install Xcode Command Line Tools and run `/bin/bash ./build.sh`. For optional Link 2C controls, clone https://github.com/Insta360Develop/Link-SDK into ~/Downloads/Link-SDK or set LINK_SDK to its UVCCamera_mac directory. The public package does not redistribute the vendor SDK.

## Beta limitations
Camera formats and controls depend on hardware. Bokeh preview uses reduced resolution and cached masks; export uses full-resolution processing and may take time. Test a short recording and check audio before important shoots. Native microphone channels are retained by the capture engine; stereo downmix is not yet implemented. No guarantee of support for every camera or macOS system effect.

Report issues at https://github.com/jasonetorres/frame/issues.
