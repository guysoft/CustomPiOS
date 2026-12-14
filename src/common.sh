#!/usr/bin/env bash

function die () {
    echo_red "$@" >&2
    exit 1
}

function fixLd(){
    if [ -f etc/ld.so.preload ]; then
        sed -i 's@/usr/lib/arm-linux-gnueabihf/libcofi_rpi.so@\#/usr/lib/arm-linux-gnueabihf/libcofi_rpi.so@' etc/ld.so.preload
        sed -i 's@/usr/lib/arm-linux-gnueabihf/libarmmem.so@\#/usr/lib/arm-linux-gnueabihf/libarmmem.so@' etc/ld.so.preload
  
        # Debian Buster/ Raspbian 2019-06-20
        sed -i 's@/usr/lib/arm-linux-gnueabihf/libarmmem-${PLATFORM}.so@#/usr/lib/arm-linux-gnueabihf/libarmmem-${PLATFORM}.so@' etc/ld.so.preload
   fi
}

function restoreLd(){
    if [ -f etc/ld.so.preload ]; then
        sed -i 's@\#/usr/lib/arm-linux-gnueabihf/libcofi_rpi.so@/usr/lib/arm-linux-gnueabihf/libcofi_rpi.so@' etc/ld.so.preload
        sed -i 's@\#/usr/lib/arm-linux-gnueabihf/libarmmem.so@/usr/lib/arm-linux-gnueabihf/libarmmem.so@' etc/ld.so.preload
  
        # Debian Buster/ Raspbian 2019-06-20
        sed -i 's@#/usr/lib/arm-linux-gnueabihf/libarmmem-${PLATFORM}.so@/usr/lib/arm-linux-gnueabihf/libarmmem-${PLATFORM}.so@' etc/ld.so.preload
    fi
}

function pause() {
  # little debug helper, will pause until enter is pressed and display provided
  # message
  read -p "$*"
}

function echo_red() {
  echo -e -n "\e[91m"
  echo $@
  echo -e -n "\e[0m"
}

function echo_green() {
  echo -e -n "\e[92m"
  echo $@
  echo -e -n "\e[0m"
}

function gitclone(){
  # call like this: gitclone OCTOPI_OCTOPRINT_REPO someDirectory -- this will do:
  #
  #   sudo -u "${BASE_USER}" git clone -b $OCTOPI_OCTOPRINT_REPO_BRANCH --depth $OCTOPI_OCTOPRINT_REPO_DEPTH $OCTOPI_OCTOPRINT_REPO_BUILD someDirectory
  # 
  # and if $OCTOPI_OCTOPRINT_REPO_BUILD != $OCTOPI_OCTOPRINT_REPO_SHIP also:
  #
  #   pushd someDirectory
  #     sudo -u "${BASE_USER}" git remote set-url origin $OCTOPI_OCTOPRINT_REPO_SHIP
  #   popd
  # 
  # if second parameter is not provided last URL segment of the BUILD repo URL
  # minus the optional .git postfix will be used

  repo_build_var=$1_BUILD
  repo_ship_var=$1_SHIP
  repo_branch_var=$1_BRANCH
  repo_depth_var=$1_DEPTH
  repo_recursive_var=$1_RECURSIVE

  repo_depth=${!repo_depth_var}
  if [ -n "$repo_depth" ]
  then
    depth=$repo_depth
  else
    if [ "$#" -gt 2 ]
    then
      depth=$3
    fi
  fi

  build_repo=${!repo_build_var}
  ship_repo=${!repo_ship_var}
  branch=${!repo_branch_var}

  if [ ! -n "$build_repo" ]
  then
    build_repo=$ship_repo
  fi

  clone_params=
  
  repo_recursive=${!repo_depth_var}
  if [ -n "$repo_recursive" ]
  then
    clone_params="--recursive"
  fi
  
  if [ -n "$branch" ]
  then
    clone_params="-b $branch"
  fi

  if [ -n "$depth" ]
  then
    clone_params="$clone_params --depth $depth"
  fi
  
  repo_dir=$2
  if [ ! -n "$repo_dir" ]
  then
    repo_dir=$(echo ${repo_dir} | sed 's%^.*/\([^/]*\)\(\.git\)?$%\1%g')
  fi
  
  if [ "$repo_dir" == "" ]; then
      sudo -u "${BASE_USER}" git clone $clone_params "$build_repo"
  else
      sudo -u "${BASE_USER}" git clone $clone_params "$build_repo" "$repo_dir"
  fi

  if [ "$build_repo" != "$ship_repo" ]
  then
    pushd "$repo_dir"
      sudo -u "${BASE_USER}" git remote set-url origin "$ship_repo"
    popd
  fi
}

function unpack() {
  # call like this: unpack /path/to/source /target user -- this will copy
  # all files & folders from source to target, preserving mode and timestamps
  # and chown to user. If user is not provided, no chown will be performed

  from=$1
  to=$2
  owner=
  if [ "$#" -gt 2 ]
  then
    owner=$3
  fi
  mkdir -p /tmp/unpack/
  # $from/. may look funny, but does exactly what we want, copy _contents_
  # from $from to $to, but not $from itself, without the need to glob -- see 
  # http://stackoverflow.com/a/4645159/2028598
  cp -v -r --preserve=mode,timestamps $from/. /tmp/unpack/
  
  if [ -n "$owner" ]
  then
    chown -hR $owner:$owner /tmp/unpack/
  fi

  cp -v -r --preserve=mode,ownership,timestamps /tmp/unpack/. $to
  rm -r /tmp/unpack

}

function detach_all_loopback(){
  image_name=$1
  # Cleans up mounted loopback devices from the image name
  # NOTE: it might need a better way to grep for the image name, its might clash with other builds
  for img in $(losetup  | grep $1 | awk '{ print $1 }' );  do
    # test if the image name is a substring
    if [ "${img}" != "$(printf '%s' "${img}" | sed 's/'"${image_name}"'//g')" ] && ([ -f "${img}" ] || [ -b "${img}" ]); then
      echo "freeing up $img"
    	losetup -d $img
    fi
  done
}

function test_for_image(){
  if [ ! -f "$1" ]; then
    echo_red "Warning, can't see image file: $image"
  fi
}

function mount_image() {
  image_path=$1
  root_partition=$2
  mount_path=$3
  
  boot_mount_path=boot

  if [ "$#" -gt 3 ]
  then
    boot_mount_path=$4
  fi

  if [ "$#" -gt 4 ] && [ "$5" != "" ]
  then
    boot_partition=$5
  else
    boot_partition=1
  fi

  # dump the partition table, locate boot partition and root partition
  fdisk_output=$(sfdisk --json "${image_path}" )
  boot_offset=$(($(jq ".partitiontable.partitions[] | select(.node == \"$image_path$boot_partition\").start" <<< ${fdisk_output}) * 512))
  root_offset=$(($(jq ".partitiontable.partitions[] | select(.node == \"$image_path$root_partition\").start" <<< ${fdisk_output}) * 512))

  echo_green "Mounting image $image_path on $mount_path, offset for boot partition is $boot_offset, offset for root partition is $root_offset"

  # mount root and boot partition
  
  detach_all_loopback $image_path
  echo_green "Mounting root partition"
  sudo losetup -f
  sudo mount -o loop,offset=$root_offset $image_path $mount_path/
  if [[ "$boot_partition" != "$root_partition" ]]; then
	  echo_green "Mounting boot partition"
	  sudo losetup -f
	  sudo mount -o loop,offset=$boot_offset,sizelimit=$( expr $root_offset - $boot_offset ) "${image_path}" "${mount_path}"/"${boot_mount_path}"
  fi
  sudo mkdir -p $mount_path/dev/pts
  sudo mkdir -p $mount_path/proc
  sudo mkdir -p $mount_path/sys
  sudo mount -o bind /dev $mount_path/dev
  sudo mount -o bind /dev/pts $mount_path/dev/pts
  sudo mount -o bind,ro /proc $mount_path/proc
  sudo mount -o bind,ro /sys $mount_path/sys
}

function mount_lepotato_home() {
  local image_root=$1
  local home_options root_device

  # Newer Libre Computer Debian images mount @home separately at boot.
  # Mount it before creating users, or their files will be hidden on first boot.
  [ -f "$image_root/etc/fstab" ] || return 0
  home_options=$(findmnt --fstab --tab-file "$image_root/etc/fstab" --mountpoint /home \
    --types btrfs --noheadings --raw --output OPTIONS) || return 0
  case ",$home_options," in
    *,subvol=@home,*|*,subvol=/@home,*) ;;
    *) return 0 ;;
  esac
  root_device=$(findmnt --mountpoint "$image_root" --noheadings --nofsroot --output SOURCE) || return 1
  mount -t btrfs -o subvol=@home "$root_device" "$image_root/home"
}

function unmount_image() {
  mount_path=$1
  force=
  if [ "$#" -gt 1 ]
  then
    force=$2
  fi

  sync
  if [ -n "$force" ]
  then
    for pid in $(sudo lsof -t $mount_path)
    do
      echo_green "Killing process $(ps -p $pid -o comm=) with pid $pid..."
      sudo kill -9 $pid
    done
  fi

  # Unmount everything that is mounted
  # 
  # We might have "broken" mounts in the mix that point at a deleted image (in case of some odd
  # build errors). So our "sudo mount" output can look like this:
  #
  #     /path/to/our/image.img (deleted) on /path/to/our/mount type ext4 (rw)
  #     /path/to/our/image.img on /path/to/our/mount type ext4 (rw)
  #     /path/to/our/image.img on /path/to/our/mount/boot type vfat (rw)
  #
  # so we split on "on" first, then do a whitespace split to get the actual mounted directory.
  # Also we sort in reverse to get the deepest mounts first.
  for m in $(sudo mount | grep $mount_path | awk -F " on " '{print $2}' | awk '{print $1}' | sort -r)
  do
    echo_green "Unmounting $m..."
    sudo umount $m
  done
}

function cleanup() {
    # make sure that all child processed die when we die
    local pids=$(jobs -pr)
    [ -n "$pids" ] && kill $pids && sleep 5 && kill -9 $pids
}

function install_fail_on_error_trap() {
  # unmounts image, logs PRINT FAILED to log & console on error
  set -e
  trap 'echo_red "build failed, unmounting image..." && cd $DIST_PATH && ( unmount_image $BASE_MOUNT_PATH force || true ) && echo_red -e "\nBUILD FAILED!\n"' ERR
}

function install_chroot_fail_on_error_trap() {
  # logs PRINT FAILED to log & console on error
  set -e
  trap 'echo_red -e "\nBUILD FAILED!\n"' ERR
}

function install_cleanup_trap() {
  # kills all child processes of the current process on SIGINT or SIGTERM
  set -e
  trap 'cleanup' SIGINT SIGTERM
 }

function enlarge_ext() {
  # call like this: enlarge_ext /path/to/image partition size
  #
  # will enlarge partition number <partition> on /path/to/image by <size> MB
  image=$1
  partition=$2
  size=$3

  echo_green "Adding $size MB to partition $partition of $image"
  start=$(sfdisk --json "${image}" | jq ".partitiontable.partitions[] | select(.node ==  \"$image$partition\").start")
  offset=$(($start*512))
  dd if=/dev/zero bs=1M count=$size >> $image
  fdisk $image <<FDISK
p
d
$partition
n
p
$partition
$start

p
w
FDISK
  detach_all_loopback $image
  test_for_image $image
  LODEV=$(losetup -f --show -o $offset $image)
  trap 'losetup -d $LODEV' EXIT
  if ( file -Ls $LODEV | grep -qi ext ); then
      e2fsck -fy $LODEV
      resize2fs -p $LODEV
  elif ( file -Ls $LODEV | grep -qi f2fs ); then
    fsck.f2fs -f $LODEV
      resize.f2fs $LODEV
  elif ( file -Ls $LODEV | grep -qi btrfs ); then
    btrfs check --repair $LODEV
    if ( mount | grep $LODEV ); then
      TDIR=$(mount | grep $LODEV)
      btrfs filesystem resize max "$TDIR"
    else
      # btrfs needs to be mounted in order to resize
      TDIR=$(mktemp -d /tmp/CPiOS_XXXX)
      # the following two lines should be pointless, but I had many iterations
      # where the mount below fails, but adding these two lines (which were
      # intended for debugging, really) seemed to add enough delay (??) to
      # make it work
      umount $LODEV || true
      ls -l "$TDIR" > /dev/null
      if mount $LODEV "$TDIR" ; then
        btrfs filesystem resize max "$TDIR"
        umount $LODEV
      fi
      rmdir "$TDIR"
    fi
  else
    echo_red "Could not determine the filesystem of the volume, output is: $(file -Ls $LODEV)"
  fi
  losetup -d $LODEV

  trap - EXIT
  echo_green "Resized partition $partition of $image to +$size MB"
}

function shrink_ext() {
  # call like this: shrink_ext /path/to/image partition size
  #
  # will shrink partition number <partition> on /path/to/image to <size> MB
  image=$1
  partition=$2
  size=$3
  
  echo_green "Resizing file system to $size MB..."
  start=$(sfdisk --json "${image}" | jq ".partitiontable.partitions[] | select(.node ==  \"$image$partition\").start")
  offset=$(($start*512))

  detach_all_loopback $image
  test_for_image $image
  LODEV=$(losetup -f --show -o $offset $image)
  trap 'losetup -d $LODEV' EXIT

  e2fsck -fy $LODEV
  
  e2ftarget_bytes=$(($size * 1024 * 1024))
  e2ftarget_blocks=$(($e2ftarget_bytes / 512 + 1))

  echo_green "Resizing file system to $e2ftarget_blocks blocks..."
  resize2fs $LODEV ${e2ftarget_blocks}s
  losetup -d $LODEV
  trap - EXIT

  new_end=$(($start + $e2ftarget_blocks))

  echo_green "Resizing partition to end at $start + $e2ftarget_blocks = $new_end blocks..."
  fdisk $image <<FDISK
p
d
$partition
n
p
$partition
$start
$new_end
p
w
FDISK

  new_size=$((($new_end + 1) * 512))
  echo_green "Truncating image to $new_size bytes..."
  truncate --size=$new_size $image
  fdisk -l $image

  echo_green "Resizing filesystem ..."
  detach_all_loopback $image
  test_for_image $image
  LODEV=$(losetup -f --show -o $offset $image)
  trap 'losetup -d $LODEV' EXIT

  e2fsck -fy $LODEV
  resize2fs -p $LODEV
  losetup -d $LODEV
  trap - EXIT
}

function minimize_ext() {
  image=$1
  partition=$2
  buffer=$3

  echo_green "Resizing partition $partition on $image to minimal size + $buffer MB"
  fdisk_output=$(sfdisk --json "${image_path}" )
  
  start=$(jq ".partitiontable.partitions[] | select(.node == \"$image_path$partition\").start" <<< ${fdisk_output})
  e2fsize_blocks=$(jq ".partitiontable.partitions[] | select(.node == \"$image_path$partition\").size" <<< ${fdisk_output})
  offset=$(($start*512))

  detach_all_loopback $image
  test_for_image $image
  LODEV=$(losetup -f --show -o $offset $image)
  trap 'losetup -d $LODEV' EXIT

  if ( file -Ls $LODEV | grep -qi ext ); then
    e2fsck -fy $LODEV
    resize2fs -p $LODEV
      
    e2fblocksize=$(tune2fs -l $LODEV | grep -i "block size" | awk -F: '{print $2-0}')
    e2fminsize=$(resize2fs -P $LODEV 2>/dev/null | grep -i "minimum size" | awk -F: '{print $2-0}')

    e2fminsize_bytes=$(($e2fminsize * $e2fblocksize))
    e2ftarget_bytes=$(($buffer * 1024 * 1024 + $e2fminsize_bytes))
    e2fsize_bytes=$((($e2fsize_blocks - 1) * 512))

    e2fminsize_mb=$(($e2fminsize_bytes / 1024 / 1024))
    e2fminsize_blocks=$(($e2fminsize_bytes / 512 + 1))
    e2ftarget_mb=$(($e2ftarget_bytes / 1024 / 1024))
    e2ftarget_blocks=$(($e2ftarget_bytes / 512 + 1))
    e2fsize_mb=$(($e2fsize_bytes / 1024 / 1024))
    
    size_offset_mb=$(($e2fsize_mb - $e2ftarget_mb))
    
    
    echo_green "Actual size is $e2fsize_mb MB ($e2fsize_blocks blocks), Minimum size is $e2fminsize_mb MB ($e2fminsize file system blocks, $e2fminsize_blocks blocks)"
    echo_green "Resizing to $e2ftarget_mb MB ($e2ftarget_blocks blocks)"
    
    if [ $size_offset_mb -gt 0 ]; then
          echo_green "Partition size is bigger then the desired size, shrinking"
          shrink_ext $image $partition $(($e2ftarget_mb - 1)) # -1 to compensat rounding mistakes
    elif [ $size_offset_mb -lt 0 ]; then
      echo_green "Partition size is lower then the desired size, enlarging"
          enlarge_ext $image $partition $((-$size_offset_mb + 1)) # +1 to compensat rounding mistakes
    fi

  elif ( file -Ls $LODEV | grep -qi btrfs ); then
    echo_red "WARNING: minimize_ext not implemented for btrfs"
    btrfs check --repair $LODEV
  fi

}

# Skip apt update if Cache not older than 1 Hour.
function apt_update_skip() {
  if [ -f "/var/cache/apt/pkgcache.bin" ] && \
  [ "$(($(date +%s)-$(stat -c %Y /var/cache/apt/pkgcache.bin)))" -lt "3600" ];
  then
      echo_green "APT Cache needs no update! [SKIPPED]"
  else
      # force update
      echo_red "APT Cache needs to be updated!"
      echo_green "Running 'apt update' ..."
      apt update
  fi
}

function is_installed(){
  # checks if a package is installed, returns 1 if installed and 0 if not.
  # usage: is_installed <package_name>
  dpkg-query -W -f='${Status}' $1 2>/dev/null | grep -c "ok installed"
}

function is_in_apt(){
  #checks if a package is in the apt repo, returns 1 if exists and 0 if not
  #usage is_in_apt <package_name>
  if [ $(apt-cache policy $1 |  wc  | awk '{print $1}') -gt 0 ]; then
    echo 1
  else
    echo 0
  fi
}

### Only install Packages if not installed.
##  check_install_pkgs $MODULNAME_PKGS_VAR (Replace with your Variable set in config file)
function check_install_pkgs() {
  ## Build Array from Var
  local missing_pkgs
  for dep in "$@"; do
    # if in apt cache and not installed add to array
    if [ $(is_in_apt ${dep}) -eq 1 ] && [ $(is_installed ${dep}) -ne 1 ]; then
      missing_pkgs+=("${dep}")
    #if in apt cache and installed
    elif [ $(is_in_apt ${dep}) -eq 1 ] && [ $(is_installed ${dep}) -eq 1 ]; then
      echo_green "Package ${dep} already installed. [SKIPPED]"
    # if not in apt cache and not installed
    else
      echo_red "Missing Package ${dep} not found in Apt Repository. [SKIPPED]"
    fi 
  done
  # if missing pkgs install missing else skip that.
  if [ "${#missing_pkgs[@]}" -ne 0 ]; then
      echo_red "${#missing_pkgs[@]} missing Packages..."
      echo_green "Installing ${missing_pkgs[@]}"
      apt-get install --yes "${missing_pkgs[@]}"
  else
      echo_green "No Dependencies missing... [SKIPPED]"
  fi
}

function remove_if_installed(){
  remove_extra_list=""
  for package in "$1"
  do
    if [ $( is_installed package ) -eq 1 ];
    then
        remove_extra_list="$remove_extra_list $package"
    fi
  done
  echo $remove_extra_list
}

function systemctl_if_exists() {
    if hash systemctl 2>/dev/null; then
        systemctl "$@"
    else
        echo_red "no systemctl, not running"
    fi
}


function custompios_export(){
  # Export files in the image to an archive in the workspace folder
  # Usage: custompios_export [archive name] [files]
  mkdir -p /custompios_export
  for i in "${@:2}"; do
        echo "${i#?}" >> /custompios_export/"${1}"
  done
}

function copy_and_export(){
  # Will copy like cp, and then save it for export
  # Usage: copy_and_export tar_file_name source(s) destination
  export -f custompios_export
  OUTPUT=$1
  shift
  cp -v $@ | awk -F  "' -> '"  '{print substr($2, 1, length($2)-1)}' | xargs -d"\n" -t bash -x -c 'custompios_export '${OUTPUT}' "$@"' _
}

function copy_and_export_folder(){
  # Will copy a folder, and then save it for export, similar to copy_and_export
  # Usage: copy_and_export_folder tar_file_name source destination
  export -f custompios_export
  OUTPUT=$1
  shift
  cp -va $@ | awk -F  "' -> '"  '{print substr($2, 1, length($2)-1)}' | xargs -d"\n" -t bash -x -c 'custompios_export '${OUTPUT}' "$@"' _
}

function set_config_var() {
  # Set a value for a specific variable in /boot/config.txt
  # See https://github.com/RPi-Distro/raspi-config/blob/master/raspi-config#L231
  raspi-config nonint set_config_var $1 $2 /boot/config.txt
}


function load_module_config() {
  # Takes a comma seprated modules list, and exports the environment variables for it
  MODULES_AFTER=$1
  for module in $(echo "${MODULES_AFTER}" | tr "," "\n")
  do
      if [ -d "${DIST_PATH}/modules/${module}" ]; then
          export MODULE_PATH="${DIST_PATH}/modules/${module}"
      elif   [ -d "${CUSTOM_PI_OS_PATH}/modules/${module}" ]; then
          export MODULE_PATH="${CUSTOM_PI_OS_PATH}/modules/${module}"
      fi
      
      echo "loading $module config at ${MODULE_PATH}/config"
      if [ -f "${MODULE_PATH}/config" ]; then
          source "${MODULE_PATH}/config"
      else
          echo "WARNING: module ${module} has no config file"
      fi
      
      ###############################################################################
      # Print and export the final configuration.

      echo "================================================================"
      echo "Using the following config:"
      module_up=${module^^} module_up=${module_up//-/_}_
      
      # Export variables that satisfy the $module_up prefix
      while IFS= read -r var; do export "$var"; echo "$var"; done < <(compgen -A variable "$module_up")

      echo "================================================================"
  done
}

function copy_qemu_static() {
    local arch="$1"
    local binary

    if ! binary="$(which "qemu-${arch}-static")"; then
        # New Debian/Ubuntu qemu-user packages omit the -static suffix.
        if ! binary="$(which "qemu-${arch}")"; then
            echo "Error: install a static qemu-${arch} emulator" >&2
            return 1
        fi
        if ! file -L "$binary" | grep -Eq 'statically linked|static-pie linked'; then
            echo "Error: $binary is not a static QEMU binary" >&2
            return 1
        fi
    fi
    cp "$binary" "usr/bin/qemu-${arch}-static"
}

function setup_qemu_static() {
    # Copy the correct qemu-*-static binary into the chroot, if needed.
    # Usage: setup_qemu_static host_arch target_arch [force_qemu]
    # force_qemu=1 copies the emulator even when host and target match, which
    # is needed when a specific CPU model is requested with BASE_QEMU_CPU.
    local host_arch="$1"
    local target_arch="$2"
    local force_qemu="${3:-0}"

    if [[ -z "$host_arch" ]] || [[ -z "$target_arch" ]]; then
        echo "Error: setup_qemu_static requires host_arch and target_arch"
        return 1
    fi

    # Host is not ARM at all (e.g. x86_64) -- need full QEMU emulation
    if [[ "$host_arch" != "armv7l" ]] && [[ "$host_arch" != "aarch64" ]]; then
        if [[ "$target_arch" == "armv7l" ]] || [[ "$target_arch" == "armhf" ]]; then
            if grep -q gentoo /etc/os-release; then
                ROOT="$(realpath .)" emerge --usepkgonly --oneshot --nodeps qemu
            else
                if [[ "$target_arch" != "$host_arch" ]] || [[ "$force_qemu" == "1" ]]; then
                    copy_qemu_static arm
                fi
            fi
        elif [[ "$target_arch" == "aarch64" ]] || [[ "$target_arch" == "arm64" ]]; then
            if grep -q gentoo /etc/os-release; then
                ROOT="$(realpath .)" emerge --usepkgonly --oneshot --nodeps qemu
            else
                if [[ "$target_arch" != "$host_arch" ]]; then
                    copy_qemu_static aarch64
                fi
            fi
        fi
    elif [[ ( "$target_arch" == "armv7l" || "$target_arch" == "armhf" ) && ( "$host_arch" != "armv7l" || "$force_qemu" == "1" ) ]]; then
        # aarch64 host building armv7l/armhf, or an ARM host that explicitly
        # targets a CPU model: need 32-bit ARM emulation
        copy_qemu_static arm
    fi
    # Otherwise: same arch or armv7l host -- no QEMU needed
}

function qemu_cpu_requested() {
    # True when the image targets an explicit ARM CPU model via BASE_QEMU_CPU.
    # Usage: qemu_cpu_requested target_arch
    local target_arch="$1"
    [[ -n "${BASE_QEMU_CPU:-}" ]] && { [[ "$target_arch" == "armv7l" ]] || [[ "$target_arch" == "armhf" ]]; }
}

function chroot_with_qemu() {
    # Run a chroot through a QEMU binary, pinning the emulated CPU when the
    # image requests one (e.g. arm1176 for the Raspberry Pi 1 / Zero).
    # Usage: chroot_with_qemu qemu_binary command [args...]
    local qemu_binary="$1"
    shift
    if [[ -n "${BASE_QEMU_CPU:-}" ]]; then
        echo "Emulating ${BASE_QEMU_CPU} CPU with ${qemu_binary}"
        QEMU_CPU="${BASE_QEMU_CPU}" chroot . "$qemu_binary" "$@"
    else
        chroot . "$qemu_binary" "$@"
    fi
}

function chroot_correct_qemu() {
    local host_arch="$1"
    local target_arch="$2"
    local chroot_script="$3"
    local custom_pi_os_path="$4"

    # Validate inputs
    if [[ -z "$host_arch" ]] || [[ -z "$target_arch" ]]; then
        echo "Error: Missing required arguments"
        echo "Usage: setup_qemu_chroot host_arch target_arch chroot_script custom_pi_os_path"
        return 1
    fi 

    # Copy required scripts
    cp "$chroot_script" chroot_script
    chmod 755 chroot_script
    cp "${custom_pi_os_path}/common.sh" common.sh
    chmod 755 common.sh

    # A requested CPU model can only be honoured through QEMU, also on ARM hosts
    local force_qemu=0
    if qemu_cpu_requested "$target_arch"; then
        force_qemu=1
    fi

    # Set up QEMU if needed
    setup_qemu_static "$host_arch" "$target_arch" "$force_qemu" || return

    # Execute chroot with appropriate QEMU setup
    if [[ "$host_arch" != "armv7l" ]] && [[ "$host_arch" != "aarch64" ]] && [[ "$host_arch" != "arm64" ]]; then
        echo "Detected we are on a non-arm device"
        if [[ "$target_arch" == "armv7l" ]] || [[ "$target_arch" == "armhf" ]]; then
            echo "Building on non-ARM device a armv7l system, using qemu-arm-static"
            if grep -q gentoo /etc/os-release; then
                echo "Building on gentoo non-ARM device a armv7l system, using qemu-arm"
                chroot_with_qemu usr/bin/qemu-arm /bin/bash /chroot_script
            else
                echo "Using normal non-arm qemu for armv7l"
                chroot_with_qemu usr/bin/qemu-arm-static /bin/bash /chroot_script
            fi
        elif [[ "$target_arch" == "aarch64" ]] || [[ "$target_arch" == "arm64" ]]; then
            echo "Building on non-ARM device a aarch64/arm64 system, using qemu-aarch64-static"
            if grep -q gentoo /etc/os-release; then
                chroot_with_qemu usr/bin/qemu-aarch64 /bin/bash /chroot_script
            else
                chroot_with_qemu usr/bin/qemu-aarch64-static /bin/bash /chroot_script
            fi
        else
            echo "Unknown arch, building on: $host_arch image: $target_arch"
            return 1
        fi
    elif [[ ( "$target_arch" == "armv7l" || "$target_arch" == "armhf" ) && "$host_arch" != "armv7l" ]]; then
        echo "Building on aarch64/arm64 device a armv7l system, using qemu-arm-static"
        chroot_with_qemu usr/bin/qemu-arm-static /bin/bash /chroot_script
    else
        if [[ "$force_qemu" == "1" ]]; then
            echo "Building on ARM device, emulating ${BASE_QEMU_CPU} with qemu-arm-static"
            chroot_with_qemu usr/bin/qemu-arm-static /bin/bash /chroot_script
        else
            echo "Building on ARM device a armv7l/aarch64/arm64 system, not using qemu"
            chroot . /bin/bash /chroot_script
        fi
    fi
}
