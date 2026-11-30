#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p Frame.app/Contents/MacOS
swiftc -parse-as-library Frame.swift -o Frame.app/Contents/MacOS/Frame
cp Info.plist Frame.app/Contents/Info.plist
codesign --force --sign - Frame.app
open Frame.app
