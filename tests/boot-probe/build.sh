#!/bin/sh
# build.sh <out dir>: assembles the probe and the CD Swap test (nasm) and
# writes probe.img and cdswap.img, 360 KB floppies that boot them.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
command -v nasm >/dev/null 2>&1 || { echo "no nasm: install nasm"; exit 1; }
nasm -f bin -o "$out/cdswap.bin" "$here/cdswap.asm"
python3 "$here/make-floppy.py" "$out/cdswap.bin" "$out/cdswap.img"
echo "cdswap.img: sha1 $(sha1sum "$out/cdswap.img" | cut -c1-40)"
nasm -f bin -o "$out/probe.bin" "$here/probe.asm"
python3 "$here/make-floppy.py" "$out/probe.bin" "$out/probe.img"
echo "probe.img: sha1 $(sha1sum "$out/probe.img" | cut -c1-40)"
