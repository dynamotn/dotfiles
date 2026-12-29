setup() {
  load test_helper
  setup_dotfiles_test_env
  . "${DOTFILES_DIR}/scripts/lib/package_manager.sh"
  eval "$(declare -f dybatpho::is | sed '1s/dybatpho::is/__orig_dybatpho_is/')"
  # Arch takes another path as root, and CI runs the suite as root, so each
  # test runs as a regular user unless it says otherwise.
  # shellcheck disable=SC2329 # invoked by the library under test
  function dybatpho::is_root { return 1; }
}

@test "package_manager::add_apt_repo converts fingerprints to keyserver URLs in dry-run mode" {
  export DRY_RUN='true'
  # A rehearsal prints only the host of a URL, so the key's URL is read from
  # the download call itself.
  local url_file="${BATS_TEST_TMPDIR}/key-url"
  # shellcheck disable=SC2329 # invoked by package_manager::add_apt_repo
  function dybatpho::curl_download {
    printf '%s\n' "$1" > "${url_file}"
  }

  run package_manager::add_apt_repo sample https://packages.example stable main ABCD1234
  assert_success
  assert_output --partial '/etc/apt/keyrings/sample.gpg'
  assert_output --partial '/etc/apt/sources.list.d/sample.list'
  run cat "${url_file}"
  assert_output 'https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0xABCD1234'
}

@test "package_manager::check_installed_fdroidcl and check_installed_mas read an id that starts with a dash" {
  # The id went to grep as its first operand, so one starting with `-` was read
  # as an option and an installed application was reported missing.
  printf '#!/bin/sh\nprintf "package:-42\\npackage:org.example\\n"\n' > "${HOME}/.local/bin/cmd"
  printf '#!/bin/sh\nprintf -- "-42 Odd App\\n497799835 Xcode\\n"\n' > "${HOME}/.local/bin/mas"
  chmod +x "${HOME}/.local/bin/cmd" "${HOME}/.local/bin/mas"

  run package_manager::check_installed_fdroidcl -42
  assert_success
  run package_manager::check_installed_mas -42
  assert_success
  run package_manager::check_installed_mas 1234
  assert_failure
}

@test "package_manager::add_apt_repo dearmors an armored key and keeps a binary one" {
  export DRY_RUN='true'
  local gpg_calls="${BATS_TEST_TMPDIR}/gpg-calls"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "${gpg_calls}" > "${HOME}/.local/bin/gpg"
  chmod +x "${HOME}/.local/bin/gpg"
  # shellcheck disable=SC2329 # invoked by package_manager::add_apt_repo
  function dybatpho::curl_download {
    printf -- '-----BEGIN PGP PUBLIC KEY BLOCK-----\nabc\n' > "$2"
  }
  run package_manager::add_apt_repo sample https://packages.example stable main ABCD1234
  assert_success
  assert_output --partial 'install -m 0644'
  run cat "${gpg_calls}"
  assert_output --partial '--dearmor'

  rm -f "${gpg_calls}"
  # shellcheck disable=SC2329 # invoked by package_manager::add_apt_repo
  function dybatpho::curl_download { printf '\x99\x01binary' > "$2"; }
  run package_manager::add_apt_repo sample https://packages.example stable main https://example.com/key.gpg
  assert_success
  assert_file_not_exist "${gpg_calls}"
}

@test "package_manager::add_flatpak_repo adds a missing remote in dry-run mode" {
  export DRY_RUN='true'
  stub flatpak ': if [ "$1" = "remote-list" ]; then exit 0; fi'

  run package_manager::add_flatpak_repo flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  assert_success
  assert_output --partial 'flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo'
  unstub flatpak
}

@test "package_manager::check_installed_apt delegates to dpkg-query" {
  cat > "${HOME}/.local/bin/dpkg-query" << 'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-W" && "$4" == "sample" ]]; then
  printf 'install ok installed'
  exit 0
fi
exit 1
EOF
  chmod +x "${HOME}/.local/bin/dpkg-query"

  run package_manager::check_installed_apt sample
  assert_success
}

@test "package_manager::install_via_flatpak prints the install command in dry-run mode" {
  export DRY_RUN='true'

  run package_manager::install_via_flatpak com.example.App flathub
  assert_success
  assert_output --partial 'flatpak install -y --user flathub com.example.App'
}

@test "package_manager::init_flatpak wires repository setup and Flatseal install" {
  local actions_file="${BATS_TEST_TMPDIR}/actions"
  function package_manager::add_flatpak_repo { printf 'repo:%s|%s\n' "$1" "$2" >> "${actions_file}"; }
  function package_manager::install_via_flatpak { printf 'install:%s|%s\n' "$1" "$2" >> "${actions_file}"; }

  run package_manager::init_flatpak
  assert_success
  run cat "${actions_file}"
  assert_success
  assert_output $'repo:flathub|https://dl.flathub.org/repo/flathub.flatpakrepo\ninstall:com.github.tchx84.Flatseal|flathub'
}

# ---------------------------------------------------------------------------
# package_manager::sync_* — each prints a progress message and runs the sync command
# ---------------------------------------------------------------------------

@test "package_manager::sync_portage_repo prints progress and syncs portage in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::sync_portage_repo
  assert_success
  assert_output --partial 'emerge --sync'
}

@test "package_manager::sync_pacman_repo uses paru when available" {
  export DRY_RUN='true'
  cat > "${HOME}/.local/bin/paru" << 'EOF'
#!/usr/bin/env bash
echo "paru $*"
EOF
  chmod +x "${HOME}/.local/bin/paru"
  run package_manager::sync_pacman_repo
  assert_success
  assert_output --partial 'paru -Sy'
}

@test "package_manager::sync_pacman_repo falls back to pacman when paru is missing" {
  export DRY_RUN='true'
  function dybatpho::is {
    if [[ "$1" == "command" && "$2" == "paru" ]]; then
      return 1
    fi
    __orig_dybatpho_is "$@"
  }
  run package_manager::sync_pacman_repo
  assert_success
  assert_output --partial 'pacman -Sy'
}

@test "package_manager::sync_apt_repo calls apt update in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::sync_apt_repo
  assert_success
  assert_output --partial 'apt-get update'
}

@test "package_manager::sync_apk_repo calls apk update in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::sync_apk_repo
  assert_success
  assert_output --partial 'apk update'
}

@test "package_manager::sync_termux_repo calls pkg update in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::sync_termux_repo
  assert_success
  assert_output --partial 'pkg update'
}

@test "package_manager::sync_fdroid_repo calls fdroidcl update in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::sync_fdroid_repo
  assert_success
  assert_output --partial 'fdroidcl update'
}

@test "package_manager::has_android_device wants a device that accepts commands" {
  function adb { printf 'List of devices attached\n%s\n' "${ADB_LINE}"; }
  ADB_LINE=$'localhost:37001\tdevice' run package_manager::has_android_device
  assert_success
  for state in unauthorized offline; do
    ADB_LINE=$'7a921237\t'"${state}" run package_manager::has_android_device
    assert_failure
  done
  ADB_LINE='' run package_manager::has_android_device
  assert_failure
}

@test "package_manager::has_android_device fails without adb" {
  function adb { return 127; }
  run package_manager::has_android_device
  assert_failure
}

@test "package_manager::init_fdroid warns and asks to skip without a device" {
  function package_manager::has_android_device { return 1; }
  function package_manager::sync_fdroid_repo { printf 'synced\n'; }
  run package_manager::init_fdroid
  assert_failure 2
  assert_output --partial "No adb device"
  refute_output --partial "synced"
}

@test "package_manager::init_fdroid does not need a device in dry-run mode" {
  export DRY_RUN='true'
  function package_manager::has_android_device { return 1; }
  function package_manager::check_installed_fdroidcl { return 0; }
  run package_manager::init_fdroid
  assert_success
  assert_output --partial 'fdroidcl update'
}

@test "package_manager::sync_brew_repo calls brew update in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::sync_brew_repo
  assert_success
  assert_output --partial 'brew update'
}

# ---------------------------------------------------------------------------
# package_manager::init_* — delegate to sync + optional install
# ---------------------------------------------------------------------------

@test "package_manager::init_ubuntu delegates to package_manager::sync_apt_repo" {
  local called_file="${BATS_TEST_TMPDIR}/called"
  function package_manager::sync_apt_repo { printf 'synced\n' > "${called_file}"; }
  run package_manager::init_ubuntu
  assert_success
  run cat "${called_file}"
  assert_output "synced"
}

@test "package_manager::init_alpine delegates to package_manager::sync_apk_repo" {
  local called_file="${BATS_TEST_TMPDIR}/called"
  function package_manager::sync_apk_repo { printf 'synced\n' > "${called_file}"; }
  run package_manager::init_alpine
  assert_success
  run cat "${called_file}"
  assert_output "synced"
}

@test "package_manager::init_termux delegates to package_manager::sync_termux_repo" {
  local called_file="${BATS_TEST_TMPDIR}/called"
  function package_manager::sync_termux_repo { printf 'synced\n' > "${called_file}"; }
  run package_manager::init_termux
  assert_success
  run cat "${called_file}"
  assert_output "synced"
}

@test "package_manager::init_fdroid installs droidify when not present" {
  local actions_file="${BATS_TEST_TMPDIR}/actions"
  function package_manager::has_android_device { return 0; }
  function package_manager::sync_fdroid_repo { printf 'synced\n' >> "${actions_file}"; }
  function package_manager::check_installed_fdroidcl { return 1; }
  function package_manager::install_via_fdroidcl { printf 'installed:%s\n' "$1" >> "${actions_file}"; }
  run package_manager::init_fdroid
  assert_success
  run cat "${actions_file}"
  assert_output $'synced\ninstalled:com.looker.droidify'
}

@test "package_manager::init_macos installs mas when missing" {
  export DRY_RUN='true'
  local actions_file="${BATS_TEST_TMPDIR}/actions"
  function package_manager::sync_brew_repo { printf 'synced\n' >> "${actions_file}"; }
  # The host may already have mas, which would skip the install under test.
  function dybatpho::is {
    if [[ "$1" == "command" && "$2" == "mas" ]]; then
      return 1
    fi
    __orig_dybatpho_is "$@"
  }
  run package_manager::init_macos
  assert_success
  assert_output --partial 'brew install mas'
}

@test "package_manager::init_arch installs paru when missing in dry-run mode" {
  export DRY_RUN='true'
  function dybatpho::is {
    if [[ "$1" == "command" && "$2" == "paru" ]]; then
      return 1
    fi
    __orig_dybatpho_is "$@"
  }
  run package_manager::init_arch
  assert_success
  assert_output --partial 'paru.git'
}

@test "package_manager::init_arch keeps a Rust that was installed before" {
  export DRY_RUN='true'
  function dybatpho::is {
    if [[ "$1" == "command" && "$2" == "paru" ]]; then
      return 1
    fi
    __orig_dybatpho_is "$@"
  }
  printf '#!/bin/sh\n' > "${HOME}/.local/bin/cargo"
  chmod +x "${HOME}/.local/bin/cargo"

  run package_manager::init_arch
  assert_success
  assert_output --partial 'paru.git'
  refute_output --partial 'rust'
}

@test "package_manager::init_arch skips paru as root" {
  export DRY_RUN='true'
  function dybatpho::is_root { return 0; }
  function dybatpho::is {
    if [[ "$1" == "command" && "$2" == "paru" ]]; then
      return 1
    fi
    __orig_dybatpho_is "$@"
  }

  run package_manager::init_arch
  assert_success
  assert_output --partial 'pacman -Syu'
  assert_output --partial 'makepkg refuses to run as root'
  refute_output --partial 'paru.git'
}

@test "package_manager::sync_pacman_repo upgrades with pacman as root even with paru" {
  export DRY_RUN='true'
  function dybatpho::is_root { return 0; }
  printf '#!/bin/sh\n' > "${HOME}/.local/bin/paru"
  chmod +x "${HOME}/.local/bin/paru"

  run package_manager::sync_pacman_repo
  assert_success
  assert_output --partial 'pacman -Syu --noconfirm'
  refute_output --partial 'paru'
}

# ---------------------------------------------------------------------------
# package_manager::add_overlay / package_manager::add_fdroid_repo / package_manager::add_brew_tap
# ---------------------------------------------------------------------------

@test "package_manager::add_overlay creates config and syncs repo in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::add_overlay myrepo https://example.com/myrepo.git
  assert_success
  assert_output --partial 'myrepo'
  assert_output --partial 'emaint sync'
}

@test "package_manager::add_overlay syncs again when the first sync left no repository" {
  export DRY_RUN='true'
  local synced=1
  eval "_real_is () $(declare -f dybatpho::is | tail -n +2)"
  function dybatpho::is {
    case "$2" in
      /etc/portage/repos.conf/*) return 0 ;;
      /var/db/repos/myrepo/.git) return "${synced}" ;;
      *) _real_is "$@" ;;
    esac
  }
  run package_manager::add_overlay myrepo https://example.com/myrepo.git
  assert_output --partial 'emaint sync'
  refute_output --partial 'repos.conf'
  synced=0
  run package_manager::add_overlay myrepo https://example.com/myrepo.git
  assert_success
  refute_output --partial 'emaint sync'
}

@test "package_manager::add_apt_repo moves a key out of trusted.gpg.d" {
  export DRY_RUN='true'
  local moved=0
  eval "_real_is () $(declare -f dybatpho::is | tail -n +2)"
  function dybatpho::is { [[ "$1:$2" == file:/etc/apt/sources.list.d/sample.list ]] || _real_is "$@"; }
  function grep {
    [[ "$*" != *trusted.gpg.d* ]] || return "${moved}"
    command grep "$@"
  }
  function dybatpho::curl_download { printf 'key\n' > "$2"; }
  run package_manager::add_apt_repo sample https://packages.example stable main ABCD1234
  assert_success
  assert_output --partial '/etc/apt/keyrings/sample.gpg'
  assert_output --partial 'rm -f /etc/apt/trusted.gpg.d/sample.gpg'
  moved=1
  run package_manager::add_apt_repo sample https://packages.example stable main ABCD1234
  assert_success
  refute_output --partial 'keyrings'
}

@test "package_manager::add_fdroid_repo calls fdroidcl repo add in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::add_fdroid_repo myrepo https://example.com/repo
  assert_success
  assert_output --partial 'fdroidcl repo add myrepo https://example.com/repo'
}

@test "package_manager::add_brew_tap calls brew tap in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::add_brew_tap user/repo
  assert_success
  assert_output --partial 'brew tap user/repo'
}

@test "package_manager::add_apt_repo skips when source list already exists" {
  export DRY_RUN='true'
  local list_path="/etc/apt/sources.list.d/sample.list"
  function dybatpho::is {
    if [[ "$1" == "file" && "$2" == "${list_path}" ]]; then return 0; fi
    __orig_dybatpho_is "$@"
  }
  run package_manager::add_apt_repo sample https://packages.example stable main ABCD1234
  assert_success
  refute_output --partial 'keyserver.ubuntu.com'
}

# ---------------------------------------------------------------------------
# package_manager::check_installed_* — stub the underlying commands
# ---------------------------------------------------------------------------

@test "package_manager::check_installed_pacman delegates to pacman -Q" {
  cat > "${HOME}/.local/bin/pacman" << 'EOF'
#!/usr/bin/env bash
[[ "$1" == "-Q" && "$3" == "vim" ]] && exit 0; exit 1
EOF
  chmod +x "${HOME}/.local/bin/pacman"
  run package_manager::check_installed_pacman vim
  assert_success
}

@test "package_manager::check_installed_apk delegates to apk info -e" {
  cat > "${HOME}/.local/bin/apk" << 'EOF'
#!/usr/bin/env bash
[[ "$1" == "info" && "$2" == "-e" && "$4" == "curl" ]] && { printf 'curl\n'; exit 0; }; exit 1
EOF
  chmod +x "${HOME}/.local/bin/apk"
  run package_manager::check_installed_apk curl
  assert_success
}

@test "package_manager::check_installed_flatpak delegates to flatpak list" {
  stub flatpak 'list --app --columns=application : printf "org.other.App\ncom.example.App\n"'
  run package_manager::check_installed_flatpak com.example.App
  assert_success
  unstub flatpak
}

@test "package_manager::check_installed_fdroidcl matches a whole package id" {
  printf '#!/bin/sh\nprintf "package:com.x.app.debug\\n"\n' > "${HOME}/.local/bin/cmd"
  chmod +x "${HOME}/.local/bin/cmd"
  run package_manager::check_installed_fdroidcl com.x.app
  assert_failure
  run package_manager::check_installed_fdroidcl com.x.app.debug
  assert_success
}

@test "package_manager::check_installed_brew delegates to brew list" {
  stub brew 'list --formula --versions -- mytool : printf "mytool 1.0\n"'
  run package_manager::check_installed_brew mytool
  assert_success
  unstub brew
}

@test "package_manager::check_installed_brew finds a cask that is not a formula" {
  stub brew \
    'list --formula --versions -- firefox : exit 1' \
    'list --cask --versions -- firefox : printf "firefox 1.0\n"'
  run package_manager::check_installed_brew firefox
  assert_success
  unstub brew
}

@test "package_manager::check_installed_dmg checks /Applications for .app bundle" {
  mkdir -p "${BATS_TEST_TMPDIR}/Applications/MyApp.app"
  function find {
    if [[ "$1" == "/Applications" ]]; then
      command find "${BATS_TEST_TMPDIR}/Applications" "${@:2}"
    else
      command find "$@"
    fi
  }
  run package_manager::check_installed_dmg MyApp
  assert_success
}

# ---------------------------------------------------------------------------
# package_manager::install_via_* — dry-run output assertions
# ---------------------------------------------------------------------------

@test "package_manager::install_via_portage prints emerge command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_portage app-misc/jq
  assert_success
  assert_output --partial 'emerge --noreplace --ask=n app-misc/jq'
}

@test "package_manager::install_via_pacman prints paru command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_pacman neovim
  assert_success
  assert_output --partial 'paru --noconfirm -S --needed --skipreview neovim'
}

@test "package_manager::install_via_pacman installs a repository package with pacman as root" {
  export DRY_RUN='true'
  function dybatpho::is_root { return 0; }
  # Only `-Si` reaches the stub: the install itself is a dry run.
  printf '#!/bin/sh\n[ "$1" = "-Si" ] && [ "$3" = "neovim" ]\n' > "${HOME}/.local/bin/pacman"
  chmod +x "${HOME}/.local/bin/pacman"

  run package_manager::install_via_pacman neovim --asdeps
  assert_success
  assert_output --partial 'pacman --noconfirm -S --needed --asdeps neovim'
  refute_output --partial 'paru'
}

@test "package_manager::install_via_pacman skips an AUR package as root" {
  export DRY_RUN='true'
  function dybatpho::is_root { return 0; }
  printf '#!/bin/sh\nexit 1\n' > "${HOME}/.local/bin/pacman"
  chmod +x "${HOME}/.local/bin/pacman"

  run package_manager::install_via_pacman neovim-git
  assert_success
  assert_output --partial 'neovim-git is not in the pacman repositories'
  refute_output --partial 'paru'
  refute_output --partial '-S --needed'
}

@test "package_manager::install_via_apt prints apt install command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_apt ripgrep
  assert_success
  assert_output --partial 'apt-get install -y ripgrep'
}

@test "package_manager::install_via_apk prints apk add command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_apk curl
  assert_success
  assert_output --partial 'apk add --no-cache --no-interactive curl'
}

@test "package_manager::install_via_termux prints pkg install command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_termux git
  assert_success
  assert_output --partial 'pkg install -y git'
}

@test "package_manager::install_via_fdroidcl prints fdroidcl install command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_fdroidcl com.example.App
  assert_success
  assert_output --partial 'fdroidcl install com.example.App'
}

@test "package_manager::install_via_brew prints brew install command in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_brew fzf
  assert_success
  assert_output --partial 'brew install fzf'
}

@test "package_manager::install_via_brew passes brew flags through to the install command" {
  export DRY_RUN='true'
  run package_manager::install_via_brew firefox --cask --HEAD
  assert_success
  assert_output --partial 'brew install --cask --HEAD firefox'
}

@test "package_manager::install_via_mas prints mas install command in dry-run mode" {
  export DRY_RUN='true'
  cat > "${HOME}/.local/bin/mas" << 'EOF'
#!/usr/bin/env bash
if [[ "$1" == "info" ]]; then printf 'Xcode 14.0\n'; exit 0; fi
exit 0
EOF
  chmod +x "${HOME}/.local/bin/mas"
  run package_manager::install_via_mas 497799835
  assert_success
  assert_output --partial 'mas install 497799835'
}

@test "package_manager::install_via_brew runs brew without its confirmation prompt" {
  # Homebrew 7 asks before installing unless HOMEBREW_NO_ASK is set.
  printf '#!/bin/sh\nprintf "ask=%%s args=%%s\\n" "${HOMEBREW_NO_ASK:-}" "$*"\n' > "${HOME}/.local/bin/brew"
  chmod +x "${HOME}/.local/bin/brew"

  run package_manager::install_via_brew fzf
  assert_success
  assert_output --partial 'ask=1 args=install fzf'
  [[ -z "${HOMEBREW_NO_ASK:-}" ]]
}

@test "package_manager::install_via_* hand extra flags to the package manager in dry-run mode" {
  export DRY_RUN='true'
  run package_manager::install_via_pacman foo --asdeps
  assert_success
  assert_output --partial '--skipreview --asdeps foo'
  run package_manager::install_via_apk foo --virtual
  assert_success
  assert_output --partial 'apk add --no-cache --no-interactive --virtual foo'
  run package_manager::install_via_apt foo --no-install-recommends
  assert_success
  assert_output --partial '--no-install-recommends foo'
  run package_manager::install_via_termux foo --reinstall
  assert_success
  assert_output --partial 'pkg install -y --reinstall foo'
  run package_manager::install_via_fdroidcl com.example.App --user=0
  assert_success
  assert_output --partial 'fdroidcl install --user=0 com.example.App'
  run package_manager::install_via_flatpak com.example.App flathub --noninteractive
  assert_success
  assert_output --partial 'flatpak install -y --user --noninteractive flathub com.example.App'
}

@test "package_manager::check_installed_flatpak and check_installed_mas reject an absent id" {
  stub flatpak 'list --app --columns=application : printf "com.example.App\n"'
  run package_manager::check_installed_flatpak com.example
  assert_failure
  unstub flatpak

  printf '#!/bin/sh\nprintf "  497799835  Xcode (15.0)\\n"\n' > "${HOME}/.local/bin/mas"
  chmod +x "${HOME}/.local/bin/mas"
  run package_manager::check_installed_mas 497799835
  assert_success
  run package_manager::check_installed_mas 49779
  assert_failure
}

@test "package_manager::install_via_dmg copies the app from the first mounted volume" {
  # shellcheck disable=SC2329 # invoked by package_manager::install_via_dmg
  function dybatpho::curl_download { :; }
  # shellcheck disable=SC2329 # invoked by package_manager::install_via_dmg
  function dybatpho::privilege_run {
    shift
    printf 'run:%s\n' "$*"
  }
  cat > "${HOME}/.local/bin/hdiutil" << 'SH'
#!/bin/sh
printf '<key>mount-point</key>\n<string>/Volumes/My App</string>\n<string>/Volumes/Other</string>\n'
SH
  chmod +x "${HOME}/.local/bin/hdiutil"

  run package_manager::install_via_dmg MyApp https://example.com/MyApp.dmg
  assert_success
  assert_output --partial 'run:cp -r /Volumes/My App/MyApp.app /Applications'
  assert_output --partial 'run:hdiutil unmount /Volumes/My App'
}

@test "package_manager::install_via_dmg fails and unmounts when the copy fails" {
  function dybatpho::curl_download { :; }
  function dybatpho::privilege_run {
    shift
    printf 'run:%s\n' "$*"
    [[ "$1" != "cp" ]]
  }
  printf '#!/bin/sh\nprintf "<string>/Volumes/My App</string>\\n"\n' > "${HOME}/.local/bin/hdiutil"
  chmod +x "${HOME}/.local/bin/hdiutil"

  run package_manager::install_via_dmg MyApp https://example.com/MyApp.dmg
  assert_failure
  assert_output --partial 'run:hdiutil unmount /Volumes/My App'
}
