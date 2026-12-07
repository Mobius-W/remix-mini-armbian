#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
每日从 best-fan/iptv-sources 拉取 cn_all.m3u8，按频道去重 + 分片实测，
生成干净的 54 台精选列表，供 Kodi PVR IPTV Simple 使用。

输出: /root/media/bf_selected.m3u8
保留: /root/media/bf_selected.m3u8.prev（上一份可用版本，供回退）

注意：本机网络对 GitHub 有 TLS 中间人，raw.githubusercontent.com 直连必失败，
      故默认走 gh.bravetimes.cn 代理。
"""
import os, re, sys, ssl, time, shutil, urllib.request, urllib.parse
from concurrent.futures import ThreadPoolExecutor

URLS = [
    "https://gh.bravetimes.cn/https://raw.githubusercontent.com/best-fan/iptv-sources/main/cn_all.m3u8",
    "https://raw.githubusercontent.com/best-fan/iptv-sources/main/cn_all.m3u8",
]
OUT = "/root/media/bf_selected.m3u8"
UA = {"User-Agent": "Mozilla/5.0 (Linux; Android 9) AppleWebKit/537.36"}
CTX = ssl._create_unverified_context()


def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


def fetch(url, n=None, tmo=30):
    r = urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=tmo, context=CTX)
    return r.read() if n is None else r.read(n)


def norm_name(name):
    n = re.sub(r"\s*\((?:720|1080|480|4K)p?\)\s*", "", name, flags=re.I).strip()
    m = re.match(r"^CCTV-?(\d+)(\+)?$", n, flags=re.I)
    if m:
        return "CCTV-%s%s" % (m.group(1), m.group(2) or "")
    return n


def norm_group(g):
    if g in ("央视频道", "卡通频道", ""):
        return "央视频道"
    if g in ("卫视 频道", "卫视台", "湖南台", "其他频道", "General", "News"):
        return "卫视频道"
    return g


def parse(text):
    lines = [l.rstrip("\r\n") for l in text.splitlines()]
    out, i = [], 0
    while i < len(lines):
        l = lines[i]
        if l.startswith("#EXTINF"):
            mn = re.search(r",([^,]*)$", l)
            g = re.search(r'group-title="([^"]*)"', l)
            rt = re.search(r'response-time="(\d+)ms"', l)
            lg = re.search(r'tvg-logo="([^"]*)"', l)
            j = i + 1
            while j < len(lines) and (not lines[j].strip() or lines[j].startswith("#")):
                j += 1
            if j < len(lines):
                out.append(dict(
                    name=norm_name(mn.group(1).strip() if mn else ""),
                    group=norm_group(g.group(1) if g else ""),
                    rt=int(rt.group(1)) if rt else 9999,
                    logo=lg.group(1) if lg else "",
                    url=lines[j].strip()))
                i = j
        i += 1
    return out


def probe(e):
    try:
        idx = fetch(e["url"], 30000, 10).decode("utf-8", "replace")
        if "#EXTM3U" not in idx:
            return None
        segs = [x.strip() for x in idx.splitlines() if x.strip() and not x.startswith("#")]
        if not segs:
            return None
        d = fetch(urllib.parse.urljoin(e["url"], segs[0]), 4000, 10)
        return e if d[:1] == b"\x47" else None
    except Exception:
        return None


def pick(group_items):
    """组内按 response-time 升序，最多试前 5 条，返回第一条真的能出 TS 的"""
    cands = sorted(group_items, key=lambda x: x["rt"])[:5]
    with ThreadPoolExecutor(max_workers=5) as ex:
        for e, r in zip(cands, ex.map(probe, cands)):
            if r:
                return r
    return None


def main():
    raw = None
    for u in URLS:
        try:
            raw = fetch(u).decode("utf-8", "replace")
            if "#EXTM3U" in raw:
                log("fetched ok <- %s (%d bytes)" % (u.split("/")[2], len(raw)))
                break
            raw = None
        except Exception as ex:
            log("fetch fail %s: %s" % (u.split("/")[2], ex))
    if not raw:
        log("FATAL: no playlist fetched, keep previous file")
        return 2

    entries = parse(raw)
    groups = {}
    for e in entries:
        groups.setdefault(e["name"], []).append(e)
    log("parsed %d entries -> %d unique channels" % (len(entries), len(groups)))

    names = sorted(groups)
    with ThreadPoolExecutor(max_workers=8) as ex:
        res = list(ex.map(lambda n: pick(groups[n]), names))

    ok = [(n, r) for n, r in zip(names, res) if r]
    bad = [n for n, r in zip(names, res) if not r]
    log("verified ok=%d fail=%d" % (len(ok), len(bad)))
    if bad:
        log("unplayable: " + ", ".join(bad))
    if len(ok) < 10:
        log("FATAL: too few playable channels (%d), keep previous file" % len(ok))
        return 3

    ok.sort(key=lambda x: (x[1]["group"] != "央视频道", x[1]["name"]))
    tmp = OUT + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write("#EXTM3U\n")
        for _, r in ok:
            f.write('#EXTINF:-1 tvg-name="%s" tvg-logo="%s" group-title="%s",%s\n%s\n'
                    % (r["name"], r["logo"], r["group"], r["name"], r["url"]))
    if os.path.exists(OUT):
        shutil.copyfile(OUT, OUT + ".prev")
    os.replace(tmp, OUT)
    log("wrote %s with %d channels" % (OUT, len(ok)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
