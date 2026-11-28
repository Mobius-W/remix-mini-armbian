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


def diff_prepend(path, lines):
    """在文件首行(SPDX)之前插入新行的标准上下文 hunk。

    格式 `@@ -1,1 +1,1+N @@` + 首行作上下文 —— git apply 和 GNU patch 都接受。
    只依赖 SPDX 第一行（Linux 6.x 全树统一，极稳定），不依赖中间那些会被
    Armbian 官方 patch 改动的行。

    2026-11-28 CI 教训：
      - n=3 上下文 diff_mod -> Makefile hunk 在 Armbian 树失配，Build 失败；
      - `@@ -1,0 +1,N @@` 纯插入 -> GNU patch 接受但 git apply 拒绝，preflight 失败；
      - 最终方案：SPDX 首行作上下文的标准 hunk，两者都过。
    """
    first = fetch(STABLE_REF, path).splitlines()[0]
    out = [f'diff --git a/{path} b/{path}',
           f'--- a/{path}',
           f'+++ b/{path}',
           f'@@ -1,1 +1,{1 + len(lines)} @@']
    out += ['+' + ln for ln in lines]
    out += [' ' + first]
    return '\n'.join(out) + '\n'


def diff_mod(path, old, new):
    """保留兼容：n=3 unified diff（新驱动文件仍在用不到，历史留用）。"""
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
    # ---- 6.18 兼容性清洗 ----
    # 初版源码（6cc2fbce）已用 devm_kzalloc（无 _obj），但后续主线给
    # struct phy_driver 加了 disable_autonomous_eee 成员（6.19+ 才有），
    # 初版里已引用。6.18 的 phy.h 没有该成员 => 编译报
    # "'struct phy_driver' has no member named 'disable_autonomous_eee'"。
    # 该函数只服务这个成员（关闭 EEE），6.18 下不启用 EEE，删掉函数+赋值即可。
    acx = phy_files['drivers/net/phy/xpowers/acx00.c']
    if 'devm_kzalloc_obj' in acx:
        sys.exit('ERROR: 拉到的 PHY 源码含 devm_kzalloc_obj，6.18 不兼容')
    eee_fn = '''static int acx00_ephy_disable_autonomous_eee(struct phy_device *phydev)
{
	struct acx00_ephy_priv *priv = phydev->priv;
	int ret;

	mutex_lock(&priv->state_lock);
	ret = phy_modify_paged(phydev, ACX00_PAGE_1,
			       ACX00_PAGE1_INTELLIGENT_EEE_CONTROL_REG,
			       ACX00_PAGE1_INTELLIGENT_EEE_ENABLE, 0);
	mutex_unlock(&priv->state_lock);

	return ret;
}

'''
    if eee_fn in acx:
        acx = acx.replace(eee_fn, '')
        acx = acx.replace('\t\t.disable_autonomous_eee = acx00_ephy_disable_autonomous_eee,\n', '')
        phy_files['drivers/net/phy/xpowers/acx00.c'] = acx
        print('  OK: 移除 disable_autonomous_eee（6.18 phy_driver 无此成员）')
    elif 'disable_autonomous_eee' in acx:
        sys.exit('ERROR: acx00.c 含 disable_autonomous_eee 但函数体未匹配，需人工检查')
    print('  OK: 初版用 devm_kzalloc，6.18 兼容')

    # ---- 0001: MFD ----
    # Kconfig/Makefile 修改一律用「纯插入文件头部」hunk，不依赖邻近行
    # （Armbian 内核树经过官方 patch 处理后行号/顺序与裸 gregkh 树不同）。
    mfd_kc_lines = [
        'config MFD_AC200',
        '\ttristate "X-Powers AC200"',
        '\tdepends on COMMON_CLK && I2C && OF',
        '\tselect MFD_CORE',
        '\tselect REGMAP_I2C',
        '\thelp',
        '\t  Support for the X-Powers AC200 mixed-signal companion IC,',
        '\t  including its Ethernet PHY control registers.',
        '',
    ]
    mfd_mk_lines = ['obj-$(CONFIG_MFD_AC200)\t+= ac200.o']

    p1 = 'From 1d53aa3f574b Mon Sep 17 00:00:00 2001\n' \
         'Subject: [PATCH] mfd: ac200: Add X-Powers AC200 support (backport to 6.18)\n\n' \
         'Backport of mainline commit 1d53aa3f574b to 6.18 LTS.\n' \
         'Provides regmap access to the AC200 companion IC so the new EPHY\n' \
         'driver can read calibration eFuse and deassert chip reset.\n\n'
    p1 += diff_new('drivers/mfd/ac200.c', mfd_c)
    p1 += diff_prepend('drivers/mfd/Kconfig', mfd_kc_lines)
    p1 += diff_prepend('drivers/mfd/Makefile', mfd_mk_lines)
    p1 += '-- \n2.49.0\n'
    write(os.path.join(OUT, '0001-mfd-add-ac200.patch'), p1)

    # ---- 0002: PHY ----
    # 同样用纯插入文件头部 hunk，避免 Armbian 内核树上下文失配。
    phy_kc_lines = [
        'config XPOWERS_ACX00_PHY',
        '\ttristate "X-Powers AC200/AC300 Ethernet PHY"',
        '\tdepends on COMMON_CLK && NVMEM && OF_MDIO && REGULATOR',
        '\tselect PHY_PACKAGE',
        '\thelp',
        '\t  Enable the Fast Ethernet PHY driver for X-Powers AC200/AC300',
        '\t  companion ICs (e.g. Jide Remix Mini).',
        '',
    ]
    phy_mk_lines = ['obj-$(CONFIG_XPOWERS_ACX00_PHY) += xpowers/']

    p2 = 'From 6cc2fbceb49b Mon Sep 17 00:00:00 2001\n' \
         'Subject: [PATCH] net: phy: add X-Powers AC200/AC300 EPHY driver (backport to 6.18)\n\n' \
         'Backport of mainline commit 6cc2fbceb49b to 6.18 LTS.\n' \
         'Uses devm_kzalloc() (pre devm_kzalloc_obj conversion) for 6.18 compat.\n' \
         'Requires the PHY to be described inside an ethernet-phy-package with\n' \
         'an x-powers,ac200 phandle pointing at the MFD device.\n\n'
    for path, content in phy_files.items():
        p2 += diff_new(path, content)
    p2 += diff_prepend('drivers/net/phy/Kconfig', phy_kc_lines)
    p2 += diff_prepend('drivers/net/phy/Makefile', phy_mk_lines)
    p2 += '-- \n2.49.0\n'
    write(os.path.join(OUT, '0002-net-phy-add-xpowers-acx00.patch'), p2)

    print('\n完成：两个 patch 已生成')


if __name__ == '__main__':
    main()
