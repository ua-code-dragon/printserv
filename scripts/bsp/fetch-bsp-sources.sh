#!/bin/bash
# Clone the Orange Pi 3G-IoT BSP repositories at the revisions printserv was built with.
# Runs in any container/host with git; target directory = current directory (/work).
set -euo pipefail

repo() { # dir name revision
    local dir=$1 name=$2 rev=$3
    if [ ! -d "$dir/.git" ]; then
        git clone -q --depth 1 "https://github.com/orangepi-xunlong/$name.git" "$dir"
    fi
    if [ "$(git -C "$dir" rev-parse HEAD)" != "$rev" ]; then
        git -C "$dir" fetch -q --depth 1 origin "$rev"
        git -C "$dir" checkout -q "$rev"
    fi
    echo "$dir: $name @ $(git -C "$dir" rev-parse --short HEAD)"
}

repo scripts   OrangePi3G-iot_scripts    66617ee33450e166b18c575fd1d6623523d3ce56
repo uboot     OrangePi3G-iot_bootloader 21e1ac591e08f87d0652dc644eb5481ef387f40d
repo toolchain OrangePi3G-iot_toolchain  58dbb9408e099a273c218e2724553c104588c002
repo kernel    OrangePi3G-iot_kernel     071a5f021455b403a00afa93dfe385909dab0481
repo external  OrangePi3G-iot_external   b8a66e9bde91d75a8535dc6342d668efb6ab14ee
