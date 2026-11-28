#!/usr/bin/env python3
"""
生成 AC200 以太网驱动的 backport patch（主线 6.18 尚未合入）。

来源（主线 commit，2026-09/10）：
  - MFD:  1d53aa3f574b  "mfd: ac200: Add X-Powers AC200 support"
  - PHY:  6cc2fbceb49b  "net: phy: add X-Powers AC200/AC300 EPHY driver"

目标内核：6.18 LTS（Armbian sunxi-6.18）。
兼容性处理：主线后续 commit 4dd10fb 把 devm_kzalloc() 改成 devm_kzalloc_obj()，
但 6.18 的 include/linux/device.h 没有这套 obj API ⇒ 用初版 commit 的源码，
它用的正是 devm_kzalloc()，无需改。

产出（userpatches/kernel/archive/sunxi-6.18/）：
  0001-mfd-add-ac200.patch
  0002-net-phy-add-xpowers-acx00.patch

每个 patch 用标准 git diff 格式（a/ b/ 前缀），可直接被 Armbian 的 patch 流程应用。
"""
import os, subprocess, sys, hashlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'userpatches', 'kernel', 'archive', 'sunxi-6.18')
RAW = 'https://raw.githubusercontent.com/torvalds/linux'

MFD_COMMIT = '1d53aa3f574b'
PHY_COMMIT = '6cc2fbceb49b'


STABLE_RAW = 'https://raw.githubusercontent.com/gregkh/linux'
STABLE_REF = 'v6.18.64'


def fetch(ref, path):
    # 用 curl --noproxy '*'（本机有 HTTP_PROXY，Python SSL 证书链也不全）
    # 6.18.x 的补丁版本 tag 只在 stable 树（gregkh/linux），主线 torvalds 没有。
    base = STABLE_RAW if ref == STABLE_REF else RAW
    url = f'{base}/{ref}/{path}'
    r = subprocess.run(['curl', '-fsSL', '--max-time', '30', '--noproxy', '*', url],
                       capture_output=True)
    if r.returncode != 0:
        sys.exit(f'ERROR fetch {url}: {r.stderr.decode(errors="replace")[:200]}')
    return r.stdout.decode('utf-8')


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'w').write(text)
    print(f'  write {os.path.relpath(path, ROOT)}  {len(text)}B  md5={hashlib.md5(text.encode()).hexdigest()[:12]}')


def make_patch(title, commit, files, extra):
    """files: list of (path, 'new'|'mod') ; extra: list of (path, line, anchor) Kconfig/Makefile insert.
    返回标准 diff 文本。"""
    chunks = [f'From {commit} Mon Sep 17 00:00:00 2001',
              f'Subject: [PATCH] {title}', '']
    # diff 正文由调用方拼装
    return chunks


def diff_new(path, content):
    lines = content.splitlines()
    out = [f'diff --git a/{path} b/{path}',
           'new file mode 100644',
           f'--- /dev/null',
           f'+++ b/{path}',
           f'@@ -0,0 +1,{len(lines)} @@']
    out += ['+' + ln for ln in lines]
    return '\n'.join(out) + '\n'


def diff_mod(path, old, new):
    """用 difflib 生成 unified diff（Armbian git apply 可识别）。"""
    import difflib
    d = difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                            fromfile='a/' + path, tofile='b/' + path, n=3)
    return ''.join(d)


def main():
    print('== 拉取主线初版驱动源码 ==')
    mfd_c = fetch(MFD_COMMIT, 'drivers/mfd/ac200.c')
    phy_files = {
        'drivers/net/phy/xpowers/acx00.c': fetch(PHY_COMMIT, 'drivers/net/phy/xpowers/acx00.c'),
        'drivers/net/phy/xpowers/ac200.c': fetch(PHY_COMMIT, 'drivers/net/phy/xpowers/ac200.c'),
        'drivers/net/phy/xpowers/ac300.c': fetch(PHY_COMMIT, 'drivers/net/phy/xpowers/ac300.c'),
        'drivers/net/phy/xpowers/acx00.h': fetch(PHY_COMMIT, 'drivers/net/phy/xpowers/acx00.h'),
        'drivers/net/phy/xpowers/Makefile': fetch(PHY_COMMIT, 'drivers/net/phy/xpowers/Makefile'),
    }
    # 安全检查：初版必须是 devm_kzalloc（6.18 兼容），不能是 _obj
    if 'devm_kzalloc_obj' in phy_files['drivers/net/phy/xpowers/acx00.c']:
        sys.exit('ERROR: 拉到的 PHY 源码含 devm_kzalloc_obj，6.18 不兼容')
    print('  OK: 初版用 devm_kzalloc，6.18 兼容')

    # ---- 0001: MFD ----
    mfd_kc_old = fetch(STABLE_REF, 'drivers/mfd/Kconfig')
    mfd_mk_old = fetch(STABLE_REF, 'drivers/mfd/Makefile')
    mfd_kc_new = mfd_kc_old.replace(
        'config MFD_AXP20X\n',
        'config MFD_AC200\n'
        '\ttristate "X-Powers AC200"\n'
        '\tdepends on COMMON_CLK && I2C && OF\n'
        '\tselect MFD_CORE\n'
        '\tselect REGMAP_I2C\n'
        '\thelp\n'
        '\t  Support for the X-Powers AC200 mixed-signal companion IC,\n'
        '\t  including its Ethernet PHY control registers.\n\n'
        'config MFD_AXP20X\n', 1)
    assert mfd_kc_new != mfd_kc_old, 'MFD Kconfig anchor not found'
    mfd_mk_new = mfd_mk_old.replace('obj-$(CONFIG_MFD_AXP20X)',
                                    'obj-$(CONFIG_MFD_AC200)\t+= ac200.o\nobj-$(CONFIG_MFD_AXP20X)', 1)
    if mfd_mk_new == mfd_mk_old:
        # 退而求其次：追加到文件尾
        mfd_mk_new = mfd_mk_old.rstrip() + '\nobj-$(CONFIG_MFD_AC200)\t+= ac200.o\n'

    p1 = 'From 1d53aa3f574b Mon Sep 17 00:00:00 2001\n' \
         'Subject: [PATCH] mfd: ac200: Add X-Powers AC200 support (backport to 6.18)\n\n' \
         'Backport of mainline commit 1d53aa3f574b to 6.18 LTS.\n' \
         'Provides regmap access to the AC200 companion IC so the new EPHY\n' \
         'driver can read calibration eFuse and deassert chip reset.\n\n'
    p1 += diff_new('drivers/mfd/ac200.c', mfd_c)
    p1 += diff_mod('drivers/mfd/Kconfig', mfd_kc_old, mfd_kc_new)
    p1 += diff_mod('drivers/mfd/Makefile', mfd_mk_old, mfd_mk_new)
    p1 += '-- \n2.49.0\n'
    write(os.path.join(OUT, '0001-mfd-add-ac200.patch'), p1)

    # ---- 0002: PHY ----
    phy_kc_old = fetch(STABLE_REF, 'drivers/net/phy/Kconfig')
    phy_mk_old = fetch(STABLE_REF, 'drivers/net/phy/Makefile')
    phy_kc_new = phy_kc_old.replace(
        'config XILINX_GMII2RGMII\n',
        'config XPOWERS_ACX00_PHY\n'
        '\ttristate "X-Powers AC200/AC300 Ethernet PHY"\n'
        '\tdepends on COMMON_CLK && NVMEM && OF_MDIO && REGULATOR\n'
        '\tselect PHY_PACKAGE\n'
        '\thelp\n'
        '\t  Enable the Fast Ethernet PHY driver for X-Powers AC200/AC300\n'
        '\t  companion ICs (e.g. Jide Remix Mini).\n\n'
        'config XILINX_GMII2RGMII\n', 1)
    if phy_kc_new == phy_kc_old:
        phy_kc_new = phy_kc_old.rstrip() + '\n\n' \
            'config XPOWERS_ACX00_PHY\n' \
            '\ttristate "X-Powers AC200/AC300 Ethernet PHY"\n' \
            '\tdepends on COMMON_CLK && NVMEM && OF_MDIO && REGULATOR\n' \
            '\tselect PHY_PACKAGE\n' \
            '\thelp\n' \
            '\t  Enable the Fast Ethernet PHY driver for X-Powers AC200/AC300.\n'
    phy_mk_new = phy_mk_old.rstrip() + '\nobj-$(CONFIG_XPOWERS_ACX00_PHY) += xpowers/\n'

    p2 = 'From 6cc2fbceb49b Mon Sep 17 00:00:00 2001\n' \
         'Subject: [PATCH] net: phy: add X-Powers AC200/AC300 EPHY driver (backport to 6.18)\n\n' \
         'Backport of mainline commit 6cc2fbceb49b to 6.18 LTS.\n' \
         'Uses devm_kzalloc() (pre devm_kzalloc_obj conversion) for 6.18 compat.\n' \
         'Requires the PHY to be described inside an ethernet-phy-package with\n' \
         'an x-powers,ac200 phandle pointing at the MFD device.\n\n'
    for path, content in phy_files.items():
        p2 += diff_new(path, content)
    p2 += diff_mod('drivers/net/phy/Kconfig', phy_kc_old, phy_kc_new)
    p2 += diff_mod('drivers/net/phy/Makefile', phy_mk_old, phy_mk_new)
    p2 += '-- \n2.49.0\n'
    write(os.path.join(OUT, '0002-net-phy-add-xpowers-acx00.patch'), p2)

    print('\n完成：两个 patch 已生成')


if __name__ == '__main__':
    main()
