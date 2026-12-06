#!/usr/bin/env python3
"""
Customize a printserv ext4 root file system image offline (no mount, no root),
using debugfs from e2fsprogs. Called by scripts/configure-image.sh inside the
printserv/yocto-builder container; settings come from environment variables:

  PS_IMAGE            path of the ext4 image (modified in place)
  PS_WIFI_SSID        WiFi network name
  PS_WIFI_PASSWORD    WiFi password (WPA/WPA2-PSK); empty = open network
  PS_WIFI_COUNTRY     two-letter country code (regulatory domain)
  PS_HOSTNAME         host name (also the Windows/NetBIOS name)
  PS_ADMIN_PASSWORD   new password for the admin user
  PS_ADMIN_USER       admin user name (default: admin)
  PS_SSH_KEY          contents of an SSH public key for the admin user
  PS_SMB_PASSWORD     password of the Windows printer account "print"
"""
import crypt
import hashlib
import os
import re
import subprocess
import sys
import tempfile

IMG = os.environ["PS_IMAGE"]
TMP = tempfile.mkdtemp()


def debugfs(cmds, write=False):
    script = os.path.join(TMP, "cmds")
    with open(script, "w") as f:
        f.write("\n".join(cmds) + "\n")
    args = ["debugfs"] + (["-w"] if write else []) + ["-f", script, IMG]
    p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    err = p.stderr.decode(errors="replace")
    bad = [l for l in err.splitlines() if l and not l.startswith("debugfs ")
           and "File not found by ext2_lookup" not in l]
    if p.returncode != 0 or bad:
        sys.exit("debugfs failed: %s" % "\n".join(bad))
    return p.stdout


def read(path):
    out = os.path.join(TMP, "dump")
    if os.path.exists(out):
        os.unlink(out)
    debugfs(["dump %s %s" % (path, out)])
    if not os.path.exists(out):
        return None
    with open(out, "rb") as f:
        return f.read().decode()


def stat(path):
    """(mode, uid, gid) of an existing inode."""
    txt = debugfs(["stat %s" % path]).decode(errors="replace")
    mode = int(re.search(r"Mode:\s+(\d+)", txt).group(1), 8)
    uid = int(re.search(r"User:\s+(\d+)", txt).group(1))
    gid = int(re.search(r"Group:\s+(\d+)", txt).group(1))
    return mode, uid, gid


def write(path, text, mode=0o644, uid=0, gid=0):
    src = os.path.join(TMP, "new")
    with open(src, "w") as f:
        f.write(text)
    d, name = os.path.split(path)
    debugfs(["cd %s" % d, "rm %s" % name, "write %s %s" % (src, name),
             "sif %s mode 0%o" % (path, 0o100000 | mode),
             "sif %s uid %d" % (path, uid), "sif %s gid %d" % (path, gid)], write=True)
    print("  wrote %s" % path)


def mkdir(path, mode, uid, gid):
    d, name = os.path.split(path)
    debugfs(["cd %s" % d, "mkdir %s" % name, "sif %s mode 0%o" % (path, 0o040000 | mode),
             "sif %s uid %d" % (path, uid), "sif %s gid %d" % (path, gid)], write=True)


def user_ids(user):
    for line in read("/etc/passwd").splitlines():
        f = line.split(":")
        if f[0] == user:
            return int(f[2]), int(f[3]), f[5]
    sys.exit("user %s not found in the image" % user)


def ssid_line(ssid):
    if all(32 <= ord(c) < 127 for c in ssid) and '"' not in ssid:
        return 'ssid="%s"' % ssid
    return "ssid=%s" % ssid.encode().hex()


def set_wifi(ssid, password, country):
    conf = read("/etc/wpa_supplicant.conf") or ""
    head = []
    for line in conf.splitlines():
        if re.match(r"\s*network=", line):
            break
        head.append(line)
    head = [l for l in head if not l.startswith("country=")]
    head.append("country=%s" % country)
    block = ["network={", "\t" + ssid_line(ssid), "\tscan_ssid=1"]
    if password:
        if not 8 <= len(password) <= 63:
            sys.exit("WPA password must have 8..63 characters")
        psk = hashlib.pbkdf2_hmac("sha1", password.encode(), ssid.encode(), 4096, 32).hex()
        block += ["\tkey_mgmt=WPA-PSK", "\tpsk=%s" % psk]
    else:
        block += ["\tkey_mgmt=NONE"]
    block.append("}")
    write("/etc/wpa_supplicant.conf", "\n".join(head + block) + "\n", 0o600)


def set_hostname(name):
    if not re.match(r"^[A-Za-z0-9][A-Za-z0-9-]{0,14}$", name):
        sys.exit("host name: letters, digits and '-', at most 15 characters (NetBIOS limit)")
    write("/etc/hostname", name + "\n")
    hosts = read("/etc/hosts") or "127.0.0.1\tlocalhost\n"
    lines = [l for l in hosts.splitlines() if not l.startswith("127.0.1.1")]
    lines.append("127.0.1.1 %s" % name)
    write("/etc/hosts", "\n".join(lines) + "\n")


def set_password(user, password):
    shadow = read("/etc/shadow")
    h = crypt.crypt(password, crypt.mksalt(crypt.METHOD_SHA512))
    out, found = [], False
    for line in shadow.splitlines():
        f = line.split(":")
        if f[0] == user:
            f[1] = h
            found = True
        out.append(":".join(f))
    if not found:
        sys.exit("user %s not in /etc/shadow" % user)
    mode, uid, gid = stat("/etc/shadow")
    write("/etc/shadow", "\n".join(out) + "\n", mode & 0o7777, uid, gid)


def exists(path):
    p = subprocess.run(["debugfs", "-R", "stat %s" % path, IMG],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return "not found" not in p.stderr.decode(errors="replace").lower()


def set_ssh_key(user, key):
    if not key.strip().startswith(("ssh-", "ecdsa-", "sk-")):
        sys.exit("this does not look like an SSH public key (*.pub)")
    uid, gid, home = user_ids(user)
    if not exists(home + "/.ssh"):
        mkdir(home + "/.ssh", 0o700, uid, gid)
    old = read(home + "/.ssh/authorized_keys") or ""
    keys = old.rstrip("\n") + ("\n" if old.strip() else "") + key.strip() + "\n"
    write(home + "/.ssh/authorized_keys", keys, 0o600, uid, gid)


def set_conf(key, value):
    conf = read("/etc/printserv/printserv.conf")
    value = '"%s"' % value.replace('"', '')
    if re.search(r"^%s=" % key, conf, re.M):
        conf = re.sub(r"^%s=.*$" % key, "%s=%s" % (key, value), conf, flags=re.M)
    else:
        conf += "%s=%s\n" % (key, value)
    write("/etc/printserv/printserv.conf", conf, 0o600)


def main():
    env = os.environ.get
    admin = env("PS_ADMIN_USER") or "admin"
    print("Configuring %s" % IMG)
    if env("PS_WIFI_SSID"):
        set_wifi(env("PS_WIFI_SSID"), env("PS_WIFI_PASSWORD", ""), env("PS_WIFI_COUNTRY") or "DE")
    if env("PS_HOSTNAME"):
        set_hostname(env("PS_HOSTNAME"))
    if env("PS_ADMIN_PASSWORD"):
        set_password(admin, env("PS_ADMIN_PASSWORD"))
    if env("PS_SSH_KEY"):
        set_ssh_key(admin, env("PS_SSH_KEY"))
    if env("PS_SMB_PASSWORD"):
        set_conf("SMB_PRINT_PASSWORD", env("PS_SMB_PASSWORD"))
    debugfs(["stats"])  # consistency: image still opens
    print("done")


if __name__ == "__main__":
    main()
