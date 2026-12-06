# Build environment for the vendor MT6572 BSP (preloader, lk, Linux 3.4.67).
#
# The BSP only builds with the 2013-era Android toolchain (gcc 4.7, x86 Linux
# binaries) and 2014-era host tools (perl < 5.22 for kernel/timeconst.pl,
# make 3.81, python 2), so we use Ubuntu 14.04 on linux/amd64.
# On Apple Silicon Docker Desktop runs this image through Rosetta/QEMU.
FROM --platform=linux/amd64 ubuntu:14.04

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

RUN dpkg --add-architecture i386 \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential bc bison flex gawk perl python python-minimal \
      libncurses5-dev zlib1g-dev libssl-dev u-boot-tools \
      git ca-certificates xz-utils lzop file cpio unzip wget rsync \
      libc6:i386 libstdc++6:i386 zlib1g:i386 \
      e2fsprogs dosfstools \
 && rm -rf /var/lib/apt/lists/*

# Non-root build user with a fixed uid (files land in a Docker volume).
RUN useradd -m -u 1000 -s /bin/bash builder
USER builder
WORKDIR /work
