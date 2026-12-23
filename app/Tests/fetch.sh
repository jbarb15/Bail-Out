#!/bin/bash
# The two libraries that make the natural voice speak, exactly these versions.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d Voice/onnxruntime.xcframework ] && [ -d Voice/sherpa-onnx.xcframework ] && exit 0
mkdir -p Voice build
get() {
  curl -fsSL --retry 4 -o "build/$1.zip" "$2"
  echo "$3  build/$1.zip" | shasum -a 256 -c -
  unzip -q -o "build/$1.zip" -d Voice
}
get sherpa https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/sherpa-onnx-v2.0.4-ios-static.xcframework.zip 4a4e58ea56acfb240003cb2fcf15c88117b3afbc75e779ab7fa12c7a005c8979
get onnxruntime https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip 2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599
