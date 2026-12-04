# frame.

### Your camera. Your studio.

**A free, native macOS recording studio for creators. Built for creators. Ready for agents.**

Record talking heads, tutorials and product demos without juggling a camera app, teleprompter and shot list. Frame keeps your production local, with no account, subscription or watermark.

[![Download Frame](https://img.shields.io/badge/Download%20Frame-macOS-8957e5?style=for-the-badge&logo=apple)](https://github.com/jasonetorres/frame/releases) [![Public beta](https://img.shields.io/badge/status-public%20beta-ec4899?style=for-the-badge)](https://github.com/jasonetorres/frame/releases)

## Get Frame

1. Open the [Releases page](https://github.com/jasonetorres/frame/releases).
2. Select the newest beta and expand **Assets**. Download the `.dmg` file, not the source code archive.
3. Open the DMG and drag Frame into Applications.
4. Launch Frame and grant camera and microphone permissions.

Requires macOS 14 or later. Check the release notes for processor compatibility. Beta builds are ad-hoc signed, not Apple-notarized. If macOS blocks a trusted build, see System Settings → Privacy & Security after attempting to open it.

## Everything you need for your next take

| Feature | What it does |
| --- | --- |
| Native recording | Capture supported camera formats up to 4K, with external microphone audio. |
| Teleprompter | Keep your lines in view with adjustable speed, size and mirroring. |
| Framing guides | Compose your shot for different aspect ratios. |
| Cinematic bokeh | Adjustable background blur; processed copy rendered after recording, original retained. |
| Production workflow | Import Markdown scripts, navigate scenes and automatically name takes. |
| Review | Play back footage and export trimmed copies. |
| MCP | Let compatible AI clients prepare scripts, manage scenes and organize takes. |

## From script to shoot

Import a Markdown script, choose a scene, record your take and move on to the next shot. Frame can also connect to an MCP-compatible assistant for production planning and take selection.

See the [MCP setup guide](mcp/README.md). AI integration is optional; recording does not require an AI account.

## Build from source

Install Xcode Command Line Tools, clone this repository and run:

```bash
git clone https://github.com/jasonetorres/frame.git
cd frame
bash build.sh
```

Optional Insta360 Link 2C controls require the [vendor SDK](https://github.com/Insta360Develop/Link-SDK). Clone it into ~/Downloads/Link-SDK or set LINK_SDK to its UVCCamera_mac directory. The public DMG excludes that SDK.

## Public beta

Frame is still evolving. Camera compatibility varies; test your camera and microphone before an important shoot. Bokeh rendering can take time. Native audio channels are retained; stereo downmix is not yet implemented.

Found a bug or have an idea? [Open an issue](https://github.com/jasonetorres/frame/issues).

**Make something worth recording.**
