# LibreELEC module hooks

Select `libreelec_rpi4` or `libreelec_rpi5` with `BASE_BOARD`. Download
through `base_image_downloader.py` and run `build_custom_os default` with
`DIST_PATH` and `CUSTOM_PI_OS_PATH` set. The builder needs mtools and fdisk,
but no loop device, privilege or emulated chroot.

`start_libreelec` and optional `end_libreelec` run **on the build host**
in normal module order. Write boot files under `$flash` and persistent files
under `$storage`. Use `enable_unit name.service` after staging a service
in `$units`. `base` must wrap the other modules: its end hook packs storage.

LibreELEC reformats partition 2 when `.please_resize_me` exists. Its initramfs
sources `/flash/mount-storage.sh` instead of the stock mount call. The hook
performs that call, then installs the archive only after resize. Deleting the
installation marker will reapply defaults, including credentials.

`auto-mount-removable` replaces LibreELEC's udevil automount rule with
selection of one USB filesystem. `MEDIA_UUID=auto` remembers the first
unambiguous match. Set `AUTO_MOUNT_REMOVABLE_CONFIG` to name the boot file.
`removable-ready.target` controls consumers of `/var/media/downloads`.
The qBittorrent module requires this target, `NETWORK_HOSTNAME` and
`QBITTORRENT_PASSWORD`; expose its loopback port through a distro route
under `$storage/.config/traefik/routes`. `kodi` needs `KODI_PASSWORD`.
