# Sourced by LibreELEC initramfs in place of its default mount_part call.
mount_part "$disk" /storage rw,noatime
if [ ! -e /storage/.please_resize_me ] && [ ! -e /storage/.custompios-installed ]; then
    if tar -xzf /flash/custompios.tgz -C /storage; then
        echo installed > /storage/.custompios-installed
        sync
    else
        error custompios "Unable to install storage payload"
    fi
fi
