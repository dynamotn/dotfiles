#!/usr/bin/env bash
# @file package_manager.sh
# @brief Library `pkg` to manage package via package manager of distros
# @description Library `pkg` to manage package via package manager of distros,
# include repositories, packages.
#
# The `pkg` module of dybatpho already knows how to detect, query, update and
# install with `apt`, `apk`, `brew`, `dnf`, `pacman` and `emerge`, so those
# managers are driven through it instead of hand-written commands. Managers it
# doesn't support (Termux's `pkg`, `fdroidcl`, `flatpak`, `mas`, `.dmg` files)
# and Arch's AUR helper `paru` keep their own implementation here.
dybatpho::load network pkg privilege

#######################################
# @description Run a dybatpho `pkg` command against an explicit package manager
# instead of the one detected on this machine. The override lives in a subshell,
# so it never leaks into the caller.
# @arg $1 string Package manager name, one of `dybatpho::pkg_supported`
# @arg $@ string Command and its arguments
# @exitcode The exit code of the command
#######################################
function __package_manager_with_manager {
  # Prefixed, as the command it runs would otherwise see this local.
  local __package_manager_with_name
  dybatpho::expect_args __package_manager_with_name -- "$@"
  shift
  (
    export DYBATPHO_PKG_MANAGER="${__package_manager_with_name}"
    # Homebrew 7 asks before installing, which stalls an unattended run.
    [[ "${__package_manager_with_name}" != "brew" ]] || export HOMEBREW_NO_ASK=1
    "$@"
  )
}

#######################################
# @description Turn manager flags into the `--arg` options of
# `package_manager::install`
# @arg $1 string Name of the array variable to fill
# @arg $@ string Flags handed to the manager itself
# @set The named array: `--arg <flag>` for each flag
#######################################
function __package_manager_arg_options_into {
  local __package_manager_options_var
  dybatpho::expect_args __package_manager_options_var -- "$@"
  shift
  local -n __package_manager_options_ref="${__package_manager_options_var}"
  __package_manager_options_ref=()
  local __package_manager_options_flag
  for __package_manager_options_flag in "$@"; do
    __package_manager_options_ref+=(--arg "${__package_manager_options_flag}")
  done
}

#######################################
# @description Sync repositories of a package manager supported by dybatpho
# @arg $1 string Package manager name, one of `dybatpho::pkg_supported`
#######################################
function package_manager::sync_repo {
  local manager
  dybatpho::expect_args manager -- "$@"
  dybatpho::progress "Syncing package repositories"
  __package_manager_with_manager "${manager}" dybatpho::pkg_update --force
}

#######################################
# @description Check if a package is installed, with a package manager
# supported by dybatpho
# @arg $1 string Package manager name, one of `dybatpho::pkg_supported`
# @arg $2 string Package name
#######################################
function package_manager::check_installed {
  local manager package
  dybatpho::expect_args manager package -- "$@"
  __package_manager_with_manager "${manager}" dybatpho::pkg_installed "${package}"
}

#######################################
# @description Install packages with a package manager supported by dybatpho
# @arg $1 string Package manager name, one of `dybatpho::pkg_supported`
# @arg $@ string Package names, and `--arg`/`-a` options handed to the manager itself
#######################################
function package_manager::install {
  local manager
  dybatpho::expect_args manager -- "$@"
  shift
  local -a options=() packages=()
  while (($#)); do
    case "$1" in
      -a | --arg)
        (($# > 1)) || dybatpho::die "package_manager::install: expected a value after $1"
        options+=("$1" "$2")
        shift
        ;;
      *) packages+=("$1") ;;
    esac
    shift
  done
  ((${#packages[@]})) || dybatpho::die "package_manager::install: expected at least one package"
  dybatpho::progress "Installing package ${packages[*]}"
  __package_manager_with_manager "${manager}" dybatpho::pkg_install --force "${options[@]}" -- "${packages[@]}"
}

#######################################
# @description Make sure a command is available, installing the package that
# provides it with a package manager supported by dybatpho
# @arg $1 string Package manager name, one of `dybatpho::pkg_supported`
# @arg $2 string Command that must be available
# @arg $3 string Package providing the command
#######################################
function package_manager::require {
  local manager command package
  dybatpho::expect_args manager command package -- "$@"
  __package_manager_with_manager "${manager}" dybatpho::pkg_require --force "${command}" "${manager}:${package}"
}

#######################################
# @description Sync repositories of Gentoo
# @noargs
#######################################
function package_manager::sync_portage_repo {
  package_manager::sync_repo emerge
}

#######################################
# @description Sync repositories of Arch
# @noargs
#######################################
function package_manager::sync_pacman_repo {
  dybatpho::progress "Syncing package repositories"
  # The upgrade comes with the sync: installing on top of a bare `-Sy` leaves
  # the system partially upgraded. `paru` also refreshes the AUR metadata, so
  # it wins when it is installed and allowed to run.
  if dybatpho::is command paru && ! dybatpho::is_root; then
    dybatpho::dry_run paru -Syu --noconfirm
  else
    dybatpho::privilege_run -- pacman -Syu --noconfirm
  fi
}

#######################################
# @description Sync repositories of Ubuntu, Debian...
# @noargs
#######################################
function package_manager::sync_apt_repo {
  package_manager::sync_repo apt
}

#######################################
# @description Sync repositories of Alpine
# @noargs
#######################################
function package_manager::sync_apk_repo {
  package_manager::sync_repo apk
}

#######################################
# @description Sync repositories of Termux
# @noargs
#######################################
function package_manager::sync_termux_repo {
  dybatpho::progress "Syncing package repositories"
  dybatpho::dry_run pkg update
}

#######################################
# @description Sync repositories of F-Droid
# @noargs
#######################################
function package_manager::sync_fdroid_repo {
  dybatpho::progress "Syncing application repositories"
  dybatpho::dry_run fdroidcl update
}

#######################################
# @description Sync repositories of MacOS
# @noargs
#######################################
function package_manager::sync_brew_repo {
  package_manager::sync_repo brew
}

#######################################
# @description Initialize Gentoo package manager
# @noargs
#######################################
function package_manager::init_gentoo {
  package_manager::sync_portage_repo
  # `qlist` and `equery` are also what `dybatpho::pkg_installed` queries on emerge.
  package_manager::require emerge qlist app-portage/portage-utils
  package_manager::require emerge equery app-portage/gentoolkit
}

#######################################
# @description Initialize Arch package manager
# @noargs
#######################################
function package_manager::init_arch {
  package_manager::sync_pacman_repo
  if dybatpho::is_root; then
    dybatpho::warn "makepkg refuses to run as root, skip installing \`paru\` and AUR packages"
    return 0
  fi
  if ! dybatpho::is command paru; then
    dybatpho::progress "Installing \`paru\` for managing AUR packages"
    # Rust is only needed to build paru, so it goes again unless it was there
    # before, from pacman or from rustup.
    local -a build_packages=(git base-devel)
    local remove_rust=false
    if ! dybatpho::is command cargo; then
      build_packages+=(rust)
      remove_rust=true
    fi
    package_manager::install pacman "${build_packages[@]}"
    local paru
    dybatpho::create_temp_dir paru
    dybatpho::dry_run git clone https://aur.archlinux.org/paru.git "${paru}"
    dybatpho::dry_run bash -c "cd \"${paru}\" && makepkg -si --noconfirm"
    if dybatpho::is true "${remove_rust}"; then
      dybatpho::privilege_run -- pacman -Rscn --noconfirm rust
    fi
  fi
}

#######################################
# @description Initialize Ubuntu package manager
# @noargs
#######################################
function package_manager::init_ubuntu {
  package_manager::sync_apt_repo
}

#######################################
# @description Initialize Alpine package manager
# @noargs
#######################################
function package_manager::init_alpine {
  package_manager::sync_apk_repo
}

#######################################
# @description Initialize Termux package manager
# @noargs
#######################################
function package_manager::init_termux {
  package_manager::sync_termux_repo
}

#######################################
# @description Check if `adb` has a device that accepts commands, which
# `fdroidcl install` needs to put an APK on the tablet. A device that is still
# `unauthorized` or `offline` does not count.
# @noargs
# @exitcode 0 A device is connected and ready
# @exitcode 1 There is none, or `adb` is missing
#######################################
function package_manager::has_android_device {
  local devices
  devices="$(adb devices 2> /dev/null)" || return 1
  grep -Eq '[[:space:]]device$' <<< "${devices}"
}

#######################################
# @description Initialize F-Droid application manager. Without an `adb` device
# nothing can be installed, so it only warns and asks the caller to skip.
# @env DRY_RUN string When true, the device is not required: commands are only printed
# @noargs
# @exitcode 0 The store is ready
# @exitcode 2 No `adb` device: it warned, and the apps are left out
#######################################
function package_manager::init_fdroid {
  if ! dybatpho::is true "${DYBATPHO_DRY_RUN:-${DRY_RUN:-}}" && ! package_manager::has_android_device; then
    dybatpho::warn "No adb device, skipping the F-Droid apps: pair Wireless debugging with" \
      "\`adb pair\` and \`adb connect localhost:<port>\`, then run the setup again"
    return 2
  fi
  package_manager::sync_fdroid_repo
  package_manager::check_installed_fdroidcl com.looker.droidify \
    || package_manager::install_via_fdroidcl com.looker.droidify
}

#######################################
# @description Initialize Flatpak package manager
# @noargs
#######################################
function package_manager::init_flatpak {
  package_manager::add_flatpak_repo flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  package_manager::install_via_flatpak com.github.tchx84.Flatseal flathub
}

#######################################
# @description Initialize MacOS package manager
# and install `mas` for Apple Store apps
# @noargs
#######################################
function package_manager::init_macos {
  package_manager::sync_brew_repo
  package_manager::require brew mas mas
}

#######################################
# @description Add repository to Gentoo portage
# @arg $1 string Name of repository
# @arg $2 string URL of the repository
#######################################
function package_manager::add_overlay {
  local name url
  dybatpho::expect_args name url -- "$@"
  if ! dybatpho::is file "/etc/portage/repos.conf/${name}.conf"; then
    dybatpho::privilege_run -- mkdir -p /etc/portage/repos.conf
    local repo_conf
    dybatpho::create_temp repo_conf ".conf"
    cat > "${repo_conf}" << EOF
[${name}]
location = /var/db/repos/${name}
sync-type = git
sync-uri = ${url}
EOF
    dybatpho::privilege_run -- install -m 0644 "${repo_conf}" "/etc/portage/repos.conf/${name}.conf"
  fi
  # Not only after writing the file: a first sync that failed is tried again.
  if ! dybatpho::is dir "/var/db/repos/${name}/.git"; then
    dybatpho::privilege_run -- emaint sync --yes --repo "${name}" || dybatpho::die "Failed to sync repository ${name}"
  fi
}

#######################################
# @description Add repository of APT (include PPA) to Ubuntu or Debian
# @arg $1 string Name of repository
# @arg $2 string URL of repository
# @arg $3 string Suite of repository (e.g., bionic, focal, stable)
# @arg $4 string Components (e.g., main, universe)
# @arg $5 string URL of repository's GPG apt-key or fingerprint (can be with or without 0x prefix)
#######################################
function package_manager::add_apt_repo {
  local name url suite components key
  dybatpho::expect_args name url suite components key -- "$@"
  local apt_dir="/etc/apt"
  local path gpg_path
  path="$(dybatpho::path_join "${apt_dir}" "sources.list.d" "${name}.list")"
  gpg_path="$(dybatpho::path_join "${apt_dir}" "keyrings" "${name}.gpg")"
  # A key in trusted.gpg.d is trusted for every repository, not only its own.
  local old_gpg_path=""
  if dybatpho::is file "${path}" && grep -F "${apt_dir}/trusted.gpg.d/${name}.gpg" "${path}" > /dev/null; then
    old_gpg_path="${apt_dir}/trusted.gpg.d/${name}.gpg"
  fi
  if ! dybatpho::is file "${path}" || [[ -n "${old_gpg_path}" ]]; then
    dybatpho::debug "Adding repository ${name}."
    if ! [[ "${key}" =~ ^https://.* ]]; then
      key="https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x${key#0x}"
    fi
    local temp_key repo_list
    dybatpho::create_temp temp_key ".gpg"
    dybatpho::curl_download "${key}" "${temp_key}"
    # Keyservers and most vendors serve an armored key, which apt only reads
    # once dearmored; a few serve the binary keyring apt takes as it is.
    if grep -q -- '-----BEGIN PGP PUBLIC KEY BLOCK-----' "${temp_key}"; then
      dybatpho::require gpg
      local dearmored
      dybatpho::create_temp dearmored ".gpg"
      gpg --dearmor --yes -o "${dearmored}" "${temp_key}"
      temp_key="${dearmored}"
    fi
    # `install` rather than `cp`: temp files are 0600, and apt run as a normal
    # user must still read both files.
    dybatpho::privilege_run -- install -d -m 0755 "${apt_dir}/keyrings"
    dybatpho::privilege_run -- install -m 0644 "${temp_key}" "${gpg_path}"
    dybatpho::create_temp repo_list ".list"
    printf '%s\n' "deb [signed-by=${gpg_path}] ${url} ${suite} ${components}" > "${repo_list}"
    dybatpho::privilege_run -- install -m 0644 "${repo_list}" "${path}"
    [[ -z "${old_gpg_path}" ]] || dybatpho::privilege_run -- rm -f "${old_gpg_path}"
  else
    dybatpho::debug "Repository ${name} already exists, skipping."
  fi
}

#######################################
# @description Add repository of Fdroid
# @arg $1 string Name of repository
# @arg $2 string URL of the repository
#######################################
function package_manager::add_fdroid_repo {
  local name url
  dybatpho::expect_args name url -- "$@"
  dybatpho::dry_run fdroidcl repo add "${name}" "${url}"
}

#######################################
# @description Add repository of Flatpak
# @arg $1 string Name of repository
# @arg $2 string URL of the repository
#######################################
function package_manager::add_flatpak_repo {
  local name url
  dybatpho::expect_args name url -- "$@"
  if ! dybatpho::is command flatpak; then
    dybatpho::die "Flatpak is not installed. Please install it first."
  fi
  # Listed first, then searched: `grep -q` stops reading at a match, and the
  # broken pipe that leaves `flatpak` with fails the pipeline under pipefail.
  local remotes
  # Only the name column: the default output follows each name with a tab and
  # its options, which no `^name$` can match.
  remotes=$(flatpak remote-list --columns=name) || remotes=""
  if ! grep -q -e "^${name}$" <<< "${remotes}"; then
    dybatpho::progress "Adding Flatpak repository ${name}"
    dybatpho::dry_run flatpak remote-add --user --if-not-exists "${name}" "${url}"
  else
    dybatpho::debug "Flatpak repository ${name} already exists, skipping."
  fi
}

#######################################
# @description Add a Homebrew tap
# @arg $1 string Repository name
#######################################
function package_manager::add_brew_tap {
  local name
  dybatpho::expect_args name -- "$@"

  dybatpho::progress "Adding Homebrew tap ${name}"
  dybatpho::dry_run brew tap "${name}"
}

#######################################
# @description Check if a package is installed on Gentoo.
# Need package_manager::init_gentoo to be called first to ensure `qlist` is available.
# @arg $1 string Package name
#######################################
function package_manager::check_installed_portage {
  local package
  dybatpho::expect_args package -- "$@"
  package_manager::check_installed emerge "${package}"
}

#######################################
# @description Check if a package is installed on Arch
# @arg $1 string Package name
#######################################
function package_manager::check_installed_pacman {
  local package
  dybatpho::expect_args package -- "$@"
  package_manager::check_installed pacman "${package}"
}

#######################################
# @description Check if a package is installed on Ubuntu, Debian, Termux...
# @arg $1 string Package name
#######################################
function package_manager::check_installed_apt {
  local package
  dybatpho::expect_args package -- "$@"
  package_manager::check_installed apt "${package}"
}

#######################################
# @description Check if a package is installed on Alpine
# @arg $1 string Package name
#######################################
function package_manager::check_installed_apk {
  local package
  dybatpho::expect_args package -- "$@"
  package_manager::check_installed apk "${package}"
}

#######################################
# @description Check if a package is installed on Android via fdroidcl
# @arg $1 string Application ID
#######################################
function package_manager::check_installed_fdroidcl {
  local app_id
  dybatpho::expect_args app_id -- "$@"
  local packages
  packages=$(cmd package list packages 2> /dev/null) || return 1
  # A whole line: matching the ID as a word also found `<id>.debug`.
  grep -Fxq -e "package:${app_id}" <<< "${packages}"
}

#######################################
# @description Check if a package is installed via Flatpak
# @arg $1 string Application ID
#######################################
function package_manager::check_installed_flatpak {
  local package
  dybatpho::expect_args package -- "$@"
  local apps
  # Only the ID column: in the default output the name comes first, and a name
  # of several words pushed the ID out of the field it was read from.
  apps=$(flatpak list --app --columns=application) || return 1
  local -a ids=()
  local id
  while read -r id; do
    ids+=("${id}")
  done <<< "${apps}"
  dybatpho::array_contains ids "${package}"
}

#######################################
# @description Check if a package is installed on MacOS via brew
# @arg $1 string Package name
#######################################
function package_manager::check_installed_brew {
  local package
  dybatpho::expect_args package -- "$@"
  package_manager::check_installed brew "${package}"
}

#######################################
# @description Check if a package is installed on MacOS via Apple Store.
# Needs `mas` to be installed first.
# @arg $1 string Apple Store app ID
#######################################
function package_manager::check_installed_mas {
  local app_id
  dybatpho::expect_args app_id -- "$@"
  local apps
  apps=$(mas list) || return 1
  # The app ID is the first whitespace-separated field.
  local -a ids=()
  local id
  while read -r id _; do
    ids+=("${id}")
  done <<< "${apps}"
  dybatpho::array_contains ids "${app_id}"
}

#######################################
# @description Check if a package is installed on MacOS via download .dmg file
# and copy to /Applications
# @arg $1 string Name of application
#######################################
function package_manager::check_installed_dmg {
  local app_name
  dybatpho::expect_args app_name -- "$@"
  local found
  found=$(find /Applications -maxdepth 1 -name "${app_name}.app" -print -quit) || return 1
  [[ -n "${found}" ]]
}

#######################################
# @description Install a package in Gentoo
# @arg $1 string Package name
# @arg $@ string Flags of `emerge`
#######################################
function package_manager::install_via_portage {
  local package
  dybatpho::expect_args package -- "$@"
  shift
  local -a options
  __package_manager_arg_options_into options "$@"
  package_manager::install emerge "${options[@]}" "${package}"
}

#######################################
# @description Install a package in Arch
# @arg $1 string Package name
# @arg $@ string Flags of `paru -S`
#######################################
function package_manager::install_via_pacman {
  local package
  dybatpho::expect_args package -- "$@"
  shift
  dybatpho::progress "Installing package ${package}"
  # `makepkg` refuses to run as root, so root installs what the repositories
  # have with `pacman` and leaves out the AUR.
  if dybatpho::is_root; then
    if ! pacman -Si -- "${package}" > /dev/null 2>&1; then
      dybatpho::warn "${package} is not in the pacman repositories and the AUR needs a non-root user, skip it"
      return 0
    fi
    dybatpho::dry_run pacman --noconfirm -S --needed "$@" "${package}"
    return
  fi
  # `dybatpho::pkg_install` drives `pacman`, which can't build AUR packages, so
  # `paru` stays in charge here.
  dybatpho::dry_run paru --noconfirm -S --needed --skipreview "$@" "${package}"
}

#######################################
# @description Install a package in Ubuntu
# @arg $1 string Package name
# @arg $@ string Flags of `apt-get install`
#######################################
function package_manager::install_via_apt {
  local package
  dybatpho::expect_args package -- "$@"
  shift
  local -a options
  __package_manager_arg_options_into options "$@"
  package_manager::install apt "${options[@]}" "${package}"
}

#######################################
# @description Install a package in Alpine
# @arg $1 string Package name
# @arg $@ string Flags of `apk add`
#######################################
function package_manager::install_via_apk {
  local package
  dybatpho::expect_args package -- "$@"
  shift
  local -a options
  # No index is kept on these machines, and nothing is watching the install.
  __package_manager_arg_options_into options --no-cache --no-interactive "$@"
  package_manager::install apk "${options[@]}" "${package}"
}

#######################################
# @description Install a package in Termux
# @arg $1 string Package name
# @arg $@ string Flags of `pkg install`
#######################################
function package_manager::install_via_termux {
  local package
  dybatpho::expect_args package -- "$@"
  shift
  dybatpho::progress "Installing package ${package}"
  dybatpho::dry_run pkg install -y "$@" "${package}"
}

#######################################
# @description Install a package in Android
# @arg $1 string Application ID
# @arg $@ string Flags of `fdroidcl install`
#######################################
function package_manager::install_via_fdroidcl {
  local app_id
  dybatpho::expect_args app_id -- "$@"
  shift
  dybatpho::progress "Installing application ${app_id}"
  dybatpho::dry_run fdroidcl install "$@" "${app_id}"
}

#######################################
# @description Install a flatpak application
# @arg $1 string Application ID
# @arg $2 string Repository name
# @arg $@ string Flags of `flatpak install`
#######################################
function package_manager::install_via_flatpak {
  local app_id repo
  dybatpho::expect_args app_id repo -- "$@"
  shift 2
  dybatpho::progress "Installing Flatpak app ${app_id} from ${repo} repo"
  dybatpho::dry_run flatpak install -y --user "$@" "${repo}" "${app_id}"
}

#######################################
# @description Install a package in MacOS via Homebrew
# @arg $1 string Package name
# @arg $@ string Flags of `brew install`, such as `--cask` or `--HEAD`
#######################################
function package_manager::install_via_brew {
  local package
  dybatpho::expect_args package -- "$@"
  shift
  local -a options
  __package_manager_arg_options_into options "$@"
  package_manager::install brew "${options[@]}" "${package}"
}

#######################################
# @description Install a package in MacOS via Apple Store
# @arg $1 string Apple Store app ID
# @arg $@ string Flags of `mas install`
#######################################
function package_manager::install_via_mas {
  local app_id
  dybatpho::expect_args app_id -- "$@"
  shift
  # The title is only shown, so an app `mas` can't describe still installs.
  local info
  info=$(mas info "${app_id}") || info=""
  dybatpho::progress "Installing app ${info%%$'\n'*}"
  dybatpho::dry_run mas install "$@" "${app_id}"
}

#######################################
# @description Install a package in MacOS via download .dmg file
# and copy to /Applications
# @arg $1 string Name of application
# @arg $2 string URL to download
#######################################
function package_manager::install_via_dmg {
  local app_name url
  dybatpho::expect_args app_name url -- "$@"
  dybatpho::progress "Installing app ${app_name}"
  local temp_file
  dybatpho::create_temp temp_file ".dmg"
  dybatpho::curl_download "${url}" "${temp_file}"
  local plist mount_dir
  plist=$(hdiutil mount -plist "${temp_file}")
  # The first mount point the property list names; none means nothing to copy.
  local -a mount_match=()
  dybatpho::string_match mount_match "${plist}" $'/Volumes/[^"<\n]+' || return 1
  mount_dir="${mount_match[0]}"
  # /Applications is not writable by the user, and the volume is mounted as root
  # The caller runs this under `||`, where `set -e` is off, so a failed copy
  # must fail the install itself, and still unmount the volume.
  if ! dybatpho::privilege_run -- cp -r "${mount_dir}/${app_name}.app" /Applications; then
    dybatpho::privilege_run -- hdiutil unmount "${mount_dir}" || true
    dybatpho::error "Could not copy ${app_name}.app from ${mount_dir}"
    return 1
  fi
  dybatpho::privilege_run -- hdiutil unmount "${mount_dir}"
}
