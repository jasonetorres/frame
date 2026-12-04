#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p Frame.app/Contents/MacOS Frame.app/Contents/Frameworks
SDK="${LINK_SDK:-$HOME/Downloads/Link-SDK/UVCCamera_mac}"
if [ -f "$SDK/bin/libUVCCamera.dylib" ]; then
  cp "$SDK/bin/libUVCCamera.dylib" Frame.app/Contents/Frameworks/
  clang++ -std=c++17 -I"$SDK/include" LinkControl.cpp -L"$SDK/bin" -lUVCCamera -Wl,-rpath,@executable_path/../Frameworks -o Frame.app/Contents/MacOS/LinkControl
  codesign --force --sign - Frame.app/Contents/Frameworks/libUVCCamera.dylib
  codesign --force --sign - Frame.app/Contents/MacOS/LinkControl
else
  echo "Link SDK not found; building without camera controls"
  rm -f Frame.app/Contents/MacOS/LinkControl Frame.app/Contents/Frameworks/libUVCCamera.dylib
fi
swiftc -target "$(uname -m)-apple-macos14.0" -parse-as-library Frame.swift LinkInspector.swift BokehProcessor.swift -o Frame.app/Contents/MacOS/Frame
mkdir -p Frame.app/Contents/Resources
test -s Resources/FrameIcon.icns || { echo "ERROR: Resources/FrameIcon.icns missing"; exit 1; }
cp Resources/FrameIcon.icns Frame.app/Contents/Resources/
cp Info.plist Frame.app/Contents/Info.plist
codesign --force --sign - Frame.app
touch Frame.app
if [ "${FRAME_NO_OPEN:-0}" != 1 ]; then open Frame.app; fi
