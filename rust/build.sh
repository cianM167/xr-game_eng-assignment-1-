#!/bin/sh
# Build on the buildbox (via rb) and copy the library into the Godot project.
# usage: ./build.sh [debug|release]
set -e
cd "$(dirname "$0")"
profile=${1:-debug}
flag=
[ "$profile" = release ] && flag=--release
rb cargo build $flag
mkdir -p ../guitar-learning/bin
rsync -az "buildbox:builds/rust/target/$profile/libguitar_audio.so" ../guitar-learning/bin/
echo "copied -> guitar-learning/bin/libguitar_audio.so"
