#!/usr/bin/env bash
# Makes a game for every system with the finished Linux package, as someone who downloaded it does. The other checks look
# at the parts, and passed packages without Android's shaders and with a web player that did not start.
#
#   check-exports.sh <Tallow-Linux.zip> [<Tallow-Platform-Android.zip>]
#
# Needs .NET, and for Android its SDK (ANDROID_HOME) and Java (JAVA_HOME). Installs .NET's web tools when they are missing.
set -euo pipefail
package="$(realpath "$1")"
android="$([ ! -f "${2:-}" ] || realpath "$2")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
unzip -q "$package"
build() { dotnet run --project Tallow-Linux/Managed/Tallow.Build -- "$@"; }
Tallow-Linux/Tallow --create "$work/Game"
# The editor writes a project's first scene when it opens it.
mkdir -p Game/src/Scenes && echo 'scene "Main"' > Game/src/Scenes/Main.tscene
for platform in linux windows macos; do
	build export Game --platform "$platform" --csharp-runtime jit --output "out/$platform"
done
build web-setup
build export Game --platform web --output out/web
if [ -n "$android" ]; then
	build platform-install android --engine-root Tallow-Linux --from "$android"
	build export Game --platform android --output out/android
fi
du -sh out/*
