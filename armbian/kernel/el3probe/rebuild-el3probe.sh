#!/bin/bash
# Rebuild + reinstall the DMA_SEC unlocker module for the CURRENT kernel.
#
# Needed after a kernel upgrade: the module carries a vermagic string that
# must match the running kernel, otherwise modprobe refuses to load it and
# audio silently goes back to -EIO.
#
# Usage:  bash /root/dmasec/rebuild.sh
set -e

SRC=/root/dmasec
KREL=$(uname -r)

echo "== running kernel : $KREL"

# Prefer the exact headers; otherwise fall back to the closest installed
# header tree (a patch-level difference is fine, the vermagic is fixed up).
HDR=/lib/modules/$KREL/build
if [ ! -d "$HDR" ]; then
	HDR=$(ls -d /lib/modules/*/build 2>/dev/null | head -1)
	echo "!! exact headers for $KREL missing, falling back to: $HDR"
fi
if [ -z "$HDR" ] || [ ! -d "$HDR" ]; then
	echo "!! no kernel headers found. install:  apt-get install -y linux-headers-$KREL"
	exit 1
fi

cd "$SRC"
make -C "$HDR" M="$SRC" modules

# Force the vermagic string to the running kernel version.
python3 - "$SRC/el3probe.ko" "$KREL" <<'PY'
import sys, re
ko, krel = sys.argv[1], sys.argv[2]
data = open(ko, 'rb').read()
m = re.search(rb'vermagic=([^\x00]+)\x00', data)
if not m:
    print('!! no vermagic field found'); sys.exit(1)
cur = m.group(1).decode()
new = re.sub(r'\d+\.\d+\.\d+[^\s]*', krel, cur, count=1)
if cur == new:
    print('vermagic already ok:', cur)
else:
    data = data.replace(m.group(1), new.encode())
    open(ko, 'wb').write(data)
    print('vermagic:', cur, '->', new)
PY

mkdir -p /lib/modules/$KREL/extra
cp el3probe.ko /lib/modules/$KREL/extra/el3probe.ko
depmod "$KREL"
echo "== installed for $KREL:"
modinfo /lib/modules/$KREL/extra/el3probe.ko | grep -E '^(filename|vermagic|parm)'
echo
echo "== reload it:"
rmmod el3probe 2>/dev/null || true
modprobe el3probe && echo "modprobe ok"
python3 -c "
import os,mmap,struct
fd=os.open('/dev/mem',os.O_RDONLY|os.O_SYNC)
m=mmap.mmap(fd,4096,mmap.MAP_SHARED,mmap.PROT_READ,offset=0x1c02000)
print('DMA_SEC = 0x%08x' % struct.unpack_from('<I',m,0x20)[0]); m.close()"
