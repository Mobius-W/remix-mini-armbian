# Build on the box (aarch64) after extracting libavutil-dev headers:
#   mkdir -p /root/avinc && dpkg-deb -x libavutil-dev_*_v4l2request1_arm64.deb /root/avinc
#   make LIBAVINC=/root/avinc/usr/include/aarch64-linux-gnu
LIBAVINC ?= /root/avinc/usr/include/aarch64-linux-gnu
CFLAGS   += -O2 -Wall -I$(LIBAVINC)

all: kodi-v4l2shim.so kodi_repro

kodi-v4l2shim.so: kodi-v4l2shim.c
	$(CC) -shared -fPIC $(CFLAGS) -o $@ $< -ldl

kodi_repro: kodi_repro.c
	$(CC) $(CFLAGS) -o $@ $< -lavformat -lavcodec -lavutil

clean:
	rm -f kodi-v4l2shim.so kodi_repro
