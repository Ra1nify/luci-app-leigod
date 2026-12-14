#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
build_apk.py - Zero-SDK APK v2 and IPK (opkg) builder for luci-app-leigod.

Supports:
  - OpenWrt 25.12+ APK v2 (--format apk)
  - OpenWrt 22.03-24.10 opkg IPK with fw4 (--format ipk / --format both)
  - Pure Python 3 standard library; no OpenWrt SDK required.
  - Normalizes CRLF -> LF for all text scripts/configs when built on Windows.
  - Optional --build-core-apk builds a local-only companion package for the
    proprietary Leigod core binary into gitignored dist/private/ with SHA-256 lock.
"""

import argparse
import gzip
import hashlib
import io
import os
import sys
import tarfile
import time
import urllib.request

TEXT_EXTENSIONS = {".sh", ".js", ".json", ".po", ".ini", ".sha256", ".txt", ".md"}
TEXT_BASENAMES = {"leigod", "99-leigod", "luci.leigod"}
DEFAULT_CDN_BASE = "http://119.3.40.126/router_plugin_new"


def parse_makefile(path: str) -> dict:
    meta = {}
    if not os.path.isfile(path):
        return meta
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if ":=" in line:
                k, v = line.split(":=", 1)
                meta[k.strip()] = v.strip()
            elif "=" in line:
                k, v = line.split("=", 1)
                meta[k.strip()] = v.strip()
    return meta


def parse_manifest(path: str) -> dict:
    hashes = {}
    if not os.path.isfile(path):
        return hashes
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) >= 2:
                hashes[parts[1]] = parts[0]
    return hashes


def read_normalized(disk_path: str) -> bytes:
    with open(disk_path, "rb") as fh:
        data = fh.read()
    ext = os.path.splitext(disk_path)[1].lower()
    base = os.path.basename(disk_path)
    if ext in TEXT_EXTENSIONS or base in TEXT_BASENAMES:
        data = data.replace(b"\r\n", b"\n")
    return data


def add_bytes_to_tar(
    tf: tarfile.TarFile,
    arcname: str,
    content: bytes,
    mode: int = 0o644,
    mtime: int = 0,
    with_apk_sha1: bool = False,
) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.size = len(content)
    info.mode = mode
    info.mtime = mtime
    info.type = tarfile.REGTYPE
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    if with_apk_sha1:
        sha1_hex = hashlib.sha1(content).hexdigest()
        info.pax_headers = {
            "APK-TOOLS.checksum.SHA1": sha1_hex,
            "xattr.APK-TOOLS.checksum.SHA1": sha1_hex,
        }
    tf.addfile(info, io.BytesIO(content))


def make_data_gz(entries: list, mtime: int = 0) -> bytes:
    """entries: list of (arcname, bytes_content, mode)"""
    raw_buf = io.BytesIO()
    with tarfile.open(fileobj=raw_buf, mode="w", format=tarfile.PAX_FORMAT) as tf:
        seen_dirs = set()

        def ensure_dir(arc_dir: str):
            parts = arc_dir.strip("/.").split("/")
            for i in range(len(parts)):
                d = "/".join(parts[: i + 1])
                if d and d not in seen_dirs:
                    di = tarfile.TarInfo(name=d)
                    di.type = tarfile.DIRTYPE
                    di.mode = 0o755
                    di.mtime = mtime
                    di.uid = di.gid = 0
                    di.uname = di.gname = "root"
                    tf.addfile(di)
                    seen_dirs.add(d)

        for arcname, content, mode in entries:
            ensure_dir(os.path.dirname(arcname))
            add_bytes_to_tar(tf, arcname, content, mode=mode, mtime=mtime, with_apk_sha1=True)

    gz_buf = io.BytesIO()
    with gzip.GzipFile(fileobj=gz_buf, mode="wb", mtime=0, compresslevel=9) as gz:
        gz.write(raw_buf.getvalue())
    return gz_buf.getvalue()


def make_control_gz(control_files: list, mtime: int = 0) -> bytes:
    """Build APK v2 control gzip stream with all trailing 512-byte null blocks stripped."""
    raw_buf = io.BytesIO()
    with tarfile.open(fileobj=raw_buf, mode="w") as tf:
        for arcname, content, mode in control_files:
            add_bytes_to_tar(tf, arcname, content, mode=mode, mtime=mtime, with_apk_sha1=False)

    raw_bytes = raw_buf.getvalue()
    end = len(raw_bytes)
    while end >= 512 and raw_bytes[end - 512 : end] == b"\x00" * 512:
        end -= 512
    raw_bytes = raw_bytes[:end]

    gz_buf = io.BytesIO()
    with gzip.GzipFile(fileobj=gz_buf, mode="wb", mtime=0, compresslevel=9) as gz:
        gz.write(raw_bytes)
    return gz_buf.getvalue()


def collect_luci_package_inputs(src_root: str) -> tuple:
    meta = parse_makefile(os.path.join(src_root, "Makefile"))
    pkg_name = meta.get("PKG_NAME", "luci-app-leigod")
    pkg_desc = meta.get("LUCI_TITLE", "LuCI support for Leigod Accelerator (OpenWrt 25.12 / fw4)")
    pkg_license = meta.get("PKG_LICENSE", "Apache-2.0")

    raw_deps = meta.get("LUCI_DEPENDS", "+luci-base +rpcd +curl +libpcap1 +ip-full +conntrack")
    deps = []
    for d in raw_deps.split():
        d = d.lstrip("+").strip()
        if d and d not in deps:
            deps.append(d)

    file_map = [
        ("www/luci-static/resources/leigod/icons.js", "htdocs/luci-static/resources/leigod/icons.js", 0o644),
        ("www/luci-static/resources/view/leigod/overview.js", "htdocs/luci-static/resources/view/leigod/overview.js", 0o644),
        ("www/luci-static/resources/view/leigod/settings.js", "htdocs/luci-static/resources/view/leigod/settings.js", 0o644),
        ("www/luci-static/resources/view/leigod/deps.js", "htdocs/luci-static/resources/view/leigod/deps.js", 0o644),
        ("www/luci-static/resources/view/leigod/logs.js", "htdocs/luci-static/resources/view/leigod/logs.js", 0o644),
        ("usr/share/luci/menu.d/luci-app-leigod.json", "root/usr/share/luci/menu.d/luci-app-leigod.json", 0o644),
        ("usr/share/rpcd/acl.d/luci-app-leigod.json", "root/usr/share/rpcd/acl.d/luci-app-leigod.json", 0o644),
        ("usr/share/leigod/manifest.sha256", "root/usr/share/leigod/manifest.sha256", 0o644),
        ("usr/libexec/rpcd/luci.leigod", "root/usr/libexec/rpcd/luci.leigod", 0o755),
        ("usr/lib/leigod/common.sh", "root/usr/lib/leigod/common.sh", 0o644),
        ("usr/lib/leigod/deps-check.sh", "root/usr/lib/leigod/deps-check.sh", 0o644),
        ("usr/lib/leigod/watchdog.sh", "root/usr/lib/leigod/watchdog.sh", 0o755),
        ("usr/lib/leigod/core-installer.sh", "root/usr/lib/leigod/core-installer.sh", 0o755),
        ("etc/init.d/leigod", "root/etc/init.d/leigod", 0o755),
        ("etc/hotplug.d/firewall/99-leigod", "root/etc/hotplug.d/firewall/99-leigod", 0o644),
        ("etc/config/leigod", "root/etc/config/leigod", 0o644),
        ("usr/share/luci/i18n/luci-app-leigod.en.po", "po/en/luci-app-leigod.po", 0o644),
        ("usr/share/luci/i18n/luci-app-leigod.zh_Hans.po", "po/zh_Hans/luci-app-leigod.po", 0o644),
    ]

    entries = []
    for arcname, rel_path, mode in file_map:
        disk_path = os.path.join(src_root, rel_path)
        if not os.path.isfile(disk_path):
            raise FileNotFoundError(f"Required package file missing: {disk_path}")
        entries.append((arcname, read_normalized(disk_path), mode))

    post_install = (
        "#!/bin/sh\n"
        "[ -n \"${IPKG_INSTROOT}\" ] && exit 0\n"
        "chmod 0755 /etc/init.d/leigod /usr/libexec/rpcd/luci.leigod "
        "/usr/lib/leigod/watchdog.sh /usr/lib/leigod/core-installer.sh 2>/dev/null || true\n"
        "if [ -f /usr/lib/leigod/common.sh ]; then\n"
        "    . /usr/lib/leigod/common.sh\n"
        "    leigod_disable_legacy_procd_acc\n"
        "    leigod_ensure_accelerator_uci\n"
        "    leigod_ensure_firewall_ports\n"
        "fi\n"
        "/etc/init.d/leigod enable 2>/dev/null || true\n"
        "rm -f /tmp/luci-indexcache.* 2>/dev/null || true\n"
        "rm -rf /tmp/luci-modulecache/ 2>/dev/null || true\n"
        "if [ -x /etc/init.d/rpcd ]; then\n"
        "    /etc/init.d/rpcd reload 2>/dev/null || killall -HUP rpcd 2>/dev/null || true\n"
        "else\n"
        "    killall -HUP rpcd 2>/dev/null || true\n"
        "fi\n"
        "exit 0\n"
    ).encode("utf-8")

    pre_deinstall = (
        "#!/bin/sh\n"
        "[ -n \"${IPKG_INSTROOT}\" ] && exit 0\n"
        "if [ -x /etc/init.d/leigod ]; then\n"
        "    /etc/init.d/leigod stop 2>/dev/null || true\n"
        "    /etc/init.d/leigod disable 2>/dev/null || true\n"
        "fi\n"
        "exit 0\n"
    ).encode("utf-8")

    return pkg_name, pkg_desc, pkg_license, deps, entries, post_install, pre_deinstall


def build_luci_apk(src_root: str, version: str, release: str, out_dir: str, build_date: int) -> str:
    pkg_name, pkg_desc, pkg_license, deps, entries, post_install, pre_deinstall = collect_luci_package_inputs(src_root)
    rel_num = int(release) - 1 if release.isdigit() and int(release) > 0 else 0
    pkg_ver = f"{version}-r{rel_num}" if "-r" not in version else version

    installed_size = sum(len(c) for _, c, _ in entries)
    data_gz = make_data_gz(entries, mtime=0)
    data_sha256 = hashlib.sha256(data_gz).hexdigest()

    pkginfo_lines = [
        "# Generated by build_apk.py",
        f"pkgname = {pkg_name}",
        f"pkgver = {pkg_ver}",
        "arch = noarch",
        f"size = {installed_size}",
        f"pkgdesc = {pkg_desc}",
        f"license = {pkg_license}",
        f"builddate = {build_date}",
        f"datahash = {data_sha256}",
    ] + [f"depend = {d}" for d in deps]
    pkginfo = ("\n".join(pkginfo_lines) + "\n").encode("utf-8")

    ctrl_gz = make_control_gz(
        [
            (".PKGINFO", pkginfo, 0o644),
            (".post-install", post_install, 0o755),
            (".pre-deinstall", pre_deinstall, 0o755),
        ],
        mtime=0,
    )

    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, f"{pkg_name}_{version}_noarch.apk")
    with open(out_path, "wb") as fh:
        fh.write(ctrl_gz)
        fh.write(data_gz)

    gzip.decompress(ctrl_gz)
    gzip.decompress(data_gz)
    apk_sha256 = hashlib.sha256(ctrl_gz + data_gz).hexdigest()

    print(f"[OK] Built {out_path}")
    print(f"     Files   : {len(entries)} (installed {installed_size} bytes)")
    print(f"     DataSHA : {data_sha256}")
    print(f"     APK SHA : {apk_sha256}")
    return out_path


def _make_standard_tar_gz(files: list, mtime: int = 0) -> bytes:
    raw_buf = io.BytesIO()
    with tarfile.open(fileobj=raw_buf, mode="w", format=tarfile.GNU_FORMAT) as tf:
        for arcname, content, mode in files:
            add_bytes_to_tar(tf, arcname, content, mode=mode, mtime=mtime, with_apk_sha1=False)
    gz_buf = io.BytesIO()
    with gzip.GzipFile(fileobj=gz_buf, mode="wb", mtime=0, compresslevel=9) as gz:
        gz.write(raw_buf.getvalue())
    return gz_buf.getvalue()


def build_luci_ipk(src_root: str, version: str, release: str, out_dir: str) -> str:
    """Build an OpenWrt opkg-compatible .ipk (OpenWrt 22.03-24.10 fw4)."""
    pkg_name, pkg_desc, pkg_license, deps, entries, post_install, pre_deinstall = collect_luci_package_inputs(src_root)
    pkg_ver = f"{version}-{release}" if "-" not in version else version
    installed_size = sum(len(c) for _, c, _ in entries)

    data_entries = [(f"./{arc}", content, mode) for arc, content, mode in entries]
    data_gz = _make_standard_tar_gz(data_entries, mtime=0)

    control_text = (
        f"Package: {pkg_name}\n"
        f"Version: {pkg_ver}\n"
        f"Depends: {', '.join(deps)}\n"
        "Section: luci\n"
        "Category: LuCI\n"
        "Architecture: all\n"
        f"Installed-Size: {installed_size}\n"
        f"License: {pkg_license}\n"
        f"Description: {pkg_desc}\n"
    ).encode("utf-8")

    conffiles = b"/etc/config/leigod\n"
    ctrl_gz = _make_standard_tar_gz(
        [
            ("./control", control_text, 0o644),
            ("./conffiles", conffiles, 0o644),
            ("./postinst", post_install, 0o755),
            ("./prerm", pre_deinstall, 0o755),
        ],
        mtime=0,
    )

    ipk_bytes = _make_standard_tar_gz(
        [
            ("./debian-binary", b"2.0\n", 0o644),
            ("./data.tar.gz", data_gz, 0o644),
            ("./control.tar.gz", ctrl_gz, 0o644),
        ],
        mtime=0,
    )

    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, f"{pkg_name}_{pkg_ver}_all.ipk")
    with open(out_path, "wb") as fh:
        fh.write(ipk_bytes)

    ipk_sha256 = hashlib.sha256(ipk_bytes).hexdigest()
    print(f"[OK] Built {out_path}")
    print(f"     Files   : {len(entries)} (installed {installed_size} bytes)")
    print(f"     IPK SHA : {ipk_sha256}")
    return out_path


def build_private_core_apk(
    src_root: str,
    arch: str,
    offline_bundle: str,
    out_dir: str,
    build_date: int,
) -> str:
    """Build a local-only proprietary core APK into dist/private/ (do not redistribute)."""
    manifest = parse_manifest(os.path.join(src_root, "root/usr/share/leigod/manifest.sha256"))
    bundle_name = f"acc-bundle-{arch}.tar.gz"
    expected = manifest.get(bundle_name, "")

    if offline_bundle and os.path.isfile(offline_bundle):
        print(f"[INFO] Reading offline bundle: {offline_bundle}")
        with open(offline_bundle, "rb") as fh:
            bundle_bytes = fh.read()
    else:
        url = f"{DEFAULT_CDN_BASE}/{bundle_name}"
        print(f"[INFO] Downloading {url}")
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        bundle_bytes = opener.open(url, timeout=60).read()

    actual = hashlib.sha256(bundle_bytes).hexdigest()
    if expected and actual != expected:
        raise ValueError(f"Bundle SHA-256 mismatch: expected={expected}, actual={actual}")

    bin_name = f"acc-gw.router.{arch}"
    bin_bytes = None
    xdb_bytes = None
    with tarfile.open(fileobj=io.BytesIO(bundle_bytes), mode="r:gz") as tf:
        for m in tf.getmembers():
            base = os.path.basename(m.name)
            if base == bin_name:
                bin_bytes = tf.extractfile(m).read()
            elif base == "ipdatacloud_country.xdb":
                xdb_bytes = tf.extractfile(m).read()

    if not bin_bytes or not xdb_bytes:
        raise RuntimeError("Bundle missing core binary or ipdatacloud_country.xdb")

    apk_arch = {"arm64": "aarch64_cortex-a53", "amd64": "x86_64", "arm": "arm_cortex-a7", "mipsel": "mipsel_24kc"}.get(
        arch, arch
    )
    entries = [
        (f"usr/sbin/leigod/{bin_name}", bin_bytes, 0o755),
        ("etc/config/ipdatacloud_country.xdb", xdb_bytes, 0o644),
    ]
    installed_size = sum(len(c) for _, c, _ in entries)
    data_gz = make_data_gz(entries, mtime=0)
    data_sha256 = hashlib.sha256(data_gz).hexdigest()

    post_install = (
        "#!/bin/sh\n"
        f"ln -sf /usr/sbin/leigod/{bin_name} /usr/sbin/leigod/acc_upgrade_monitor\n"
        "exit 0\n"
    ).encode("utf-8")

    pkginfo = (
        "\n".join(
            [
                "# Local private provisioning package - DO NOT REDISTRIBUTE",
                "pkgname = leigod-acc-core",
                "pkgver = 1.2.2.70-r0",
                f"arch = {apk_arch}",
                f"size = {installed_size}",
                "pkgdesc = Proprietary Leigod router core binary (local provisioning only)",
                "license = Proprietary",
                f"builddate = {build_date}",
                f"datahash = {data_sha256}",
                "depend = libpcap1",
            ]
        )
        + "\n"
    ).encode("utf-8")

    ctrl_gz = make_control_gz(
        [
            (".PKGINFO", pkginfo, 0o644),
            (".post-install", post_install, 0o755),
        ],
        mtime=0,
    )

    priv_dir = os.path.join(out_dir, "private")
    os.makedirs(priv_dir, exist_ok=True)
    out_path = os.path.join(priv_dir, f"leigod-acc-core_1.2.2.70_{apk_arch}.apk")
    with open(out_path, "wb") as fh:
        fh.write(ctrl_gz)
        fh.write(data_gz)

    apk_sha256 = hashlib.sha256(ctrl_gz + data_gz).hexdigest()
    print(f"[OK] Built private core package (DO NOT REDISTRIBUTE): {out_path}")
    print(f"     APK SHA : {apk_sha256}")
    return out_path


def main():
    src_root = os.path.dirname(os.path.abspath(__file__))
    meta = parse_makefile(os.path.join(src_root, "Makefile"))

    parser = argparse.ArgumentParser(description="Build OpenWrt APK v2 / IPK package for luci-app-leigod")
    parser.add_argument("--version", default=meta.get("PKG_VERSION", "1.0.0"))
    parser.add_argument("--release", default=meta.get("PKG_RELEASE", "1"))
    parser.add_argument("--format", default="apk", choices=["apk", "ipk", "both"], help="Package format (default: apk)")
    parser.add_argument("--output", default="dist")
    parser.add_argument("--build-core-apk", action="store_true", help="Also build local-only proprietary core APK")
    parser.add_argument("--core-arch", default="arm64", choices=["arm64", "amd64", "arm", "mipsel"])
    parser.add_argument("--offline-bundle", default="", help="Path to local acc-bundle-<arch>.tar.gz")
    args = parser.parse_args()

    build_date = int(os.environ.get("SOURCE_DATE_EPOCH", str(int(time.time()))))
    out_dir = os.path.join(src_root, args.output)

    if args.format in ("apk", "both"):
        build_luci_apk(src_root, args.version, args.release, out_dir, build_date)
    if args.format in ("ipk", "both"):
        build_luci_ipk(src_root, args.version, args.release, out_dir)
    if args.build_core_apk:
        build_private_core_apk(src_root, args.core_arch, args.offline_bundle, out_dir, build_date)


if __name__ == "__main__":
    main()
