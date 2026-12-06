# Yocto Project 5.0 "scarthgap" build host.
# Runs natively on arm64 (Apple Silicon) – aarch64 is a supported Yocto build host.
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      gawk wget git diffstat unzip texinfo gcc g++ build-essential chrpath socat cpio \
      python3 python3-pip python3-pexpect python3-git python3-jinja2 python3-subunit \
      xz-utils debianutils iputils-ping zstd liblz4-tool lz4 file locales libacl1 \
      ca-certificates sudo vim-tiny less rsync bc e2fsprogs dosfstools \
 && sed -i 's/# en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen \
 && rm -rf /var/lib/apt/lists/*

ENV LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# bitbake refuses to run as root
RUN useradd -m -u 1000 -s /bin/bash builder \
 && echo 'builder ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/builder
USER builder
WORKDIR /yocto
