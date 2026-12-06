#!/bin/bash
# Install mtkclient (open-source MediaTek flashing tool) for printserv on macOS.
# This installs software on the Mac (Homebrew packages + a Python venv): run it yourself.
#
#   scripts/tools/install-mtkclient-macos.sh
#
# Result: tools/mtkclient/ (pinned revision) with its own Python environment in
#         tools/mtkclient/mtk_venv. Nothing else on the system is changed except the
#         Homebrew packages python@3.11, libusb and cmake.
# macFUSE (mentioned in the mtkclient README) is NOT needed: it is only used by
# mtkclient's "fs" (mount) feature.
set -euo pipefail
cd "$(dirname "$0")/../.."

MTK_REPO=https://github.com/bkerler/mtkclient.git
MTK_REV=f591dcffa90684ea6e6973c373dd06a8a0a5c640   # main, 2026-11-25 (after v2.1.4.1)

command -v brew >/dev/null || { echo "Homebrew is missing: see https://brew.sh"; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "Xcode Command Line Tools missing: run  xcode-select --install"; exit 1; }

echo "== Homebrew packages: python@3.11 libusb cmake"
brew install python@3.11 libusb cmake
PY="$(brew --prefix python@3.11)/bin/python3.11"

echo "== mtkclient ($MTK_REV) -> tools/mtkclient"
mkdir -p tools
if [ ! -d tools/mtkclient/.git ]; then
    git clone "$MTK_REPO" tools/mtkclient
fi
git -C tools/mtkclient fetch -q origin
git -C tools/mtkclient -c advice.detachedHead=false checkout -q "$MTK_REV"

echo "== Python environment tools/mtkclient/mtk_venv"
"$PY" -m venv tools/mtkclient/mtk_venv
V=tools/mtkclient/mtk_venv/bin
"$V/pip" install -q --upgrade pip wheel setuptools
"$V/pip" install -r tools/mtkclient/requirements.txt

echo "== check"
export DYLD_LIBRARY_PATH="$(brew --prefix libusb)/lib:${DYLD_LIBRARY_PATH:-}"
(cd tools/mtkclient && mtk_venv/bin/python mtk.py --help | head -n 5)
echo
echo "mtkclient installed. Next: scripts/tools/mtk-flash-sdboot.sh --backup-only"
