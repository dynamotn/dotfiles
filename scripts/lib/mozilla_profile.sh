#!/usr/bin/env bash
# dyshellint disable=SC2154 the MOZILLA_* layout, PROFILE and REFRESH are set by the entry point
# @file mozilla_profile.sh
# @brief Shared machinery of the Gecko profile managers, `dyfox` and `dybird`
# @description Firefox/Zen and Thunderbird/Betterbird keep the same shape of
# profile tree, and both tools do the same two things to it: copy the live data
# into the dotfiles, or throw the live data away and lay it down again from the
# dotfiles. What differs between them is only the list of files each one cares
# about, so that list is all their entry points still hold.
#
# Every function reads the profile layout from the variables below, which the
# entry point sets once from its chezmoi template.
#
# @env MOZILLA_APP_NAME string Name of the application, as the user configured it
# @env MOZILLA_APP_KIND string What the application is, for the opening log line
# @env MOZILLA_PROCESS string Process to look for before touching any data
# @env MOZILLA_PROFILE_ROOT string Folder holding the live profiles
# @env MOZILLA_TEMPLATE_ROOT string Folder holding the `prefs` chezmoi templates
# @env MOZILLA_PROFILES array Profiles this installation knows about
# @env PROFILE string Profile the user selected, empty for all of them

# @env MOZILLA_FAILED_STORES number Folders `mozilla_profile::add` or `mozilla_profile::store` could not store
MOZILLA_FAILED_STORES=0

#######################################
# @description Folder of the live data of a profile
# @arg $1 string Profile
# @stdout Path of the profile folder
#######################################
function mozilla_profile::profile_dir {
  local profile
  dybatpho::expect_args profile -- "$@"
  dybatpho::path_join "${MOZILLA_PROFILE_ROOT}" "${profile}"
}

#######################################
# @description Folder of the `prefs` chezmoi templates of a profile
# @arg $1 string Profile
# @stdout Path of the template folder
#######################################
function mozilla_profile::prefs_template_dir {
  local profile
  dybatpho::expect_args profile -- "$@"
  dybatpho::path_join "${MOZILLA_TEMPLATE_ROOT}" "${profile}"
}

#######################################
# @description Check a profile against the one the user selected
# @arg $1 string Profile
# @exitcode 1 The user selected another profile
#######################################
function mozilla_profile::selected {
  local profile
  dybatpho::expect_args profile -- "$@"
  [[ -z "${PROFILE}" || "${PROFILE}" == "${profile}" ]]
}

#######################################
# @description Check the value of `--profile` against the known profiles
# @arg $1 string Value to validate, empty means every profile
# @exitcode 1 No profile goes by that name
#######################################
function mozilla_profile::validate_profile {
  local value
  dybatpho::expect_args value -- "$@"
  [[ -z "${value}" ]] && return 0
  dybatpho::array_contains MOZILLA_PROFILES "${value}" && return 0

  local profile list=""
  for profile in "${MOZILLA_PROFILES[@]}"; do
    list+="'${profile}' "
  done
  dybatpho::error "Profile must be one of this list: ${list}"
  return 1
}

#######################################
# @description Run a callback once per profile the user selected
# @arg $1 string Name of a function taking the profile as its only argument
#######################################
function mozilla_profile::for_each_profile {
  # Prefixed, since the callback runs in this scope and sees every local here.
  local __mozilla_profile_callback
  dybatpho::expect_args __mozilla_profile_callback -- "$@"
  local __mozilla_profile_each
  for __mozilla_profile_each in "${MOZILLA_PROFILES[@]}"; do
    if mozilla_profile::selected "${__mozilla_profile_each}"; then
      "${__mozilla_profile_callback}" "${__mozilla_profile_each}"
    else
      dybatpho::debug "Skip profile ${__mozilla_profile_each}, only ${PROFILE} is selected"
    fi
  done
}

#######################################
# @description Replace the live data of a profile with the dotfiles copy
# @arg $1 string Profile
#######################################
function mozilla_profile::refresh_profile {
  local profile
  dybatpho::expect_args profile -- "$@"
  local profile_dir
  profile_dir="$(mozilla_profile::profile_dir "${profile}")"
  # Set aside until the new copy is down, so a failed apply loses nothing.
  local aside="${profile_dir}.old"
  ! dybatpho::is exist "${aside}" \
    || dybatpho::die "${aside} is the live data of an interrupted refresh: move it back or remove it first"
  if dybatpho::is exist "${profile_dir}"; then
    dybatpho::dry_run mv "${profile_dir}" "${aside}" \
      || dybatpho::die "Cannot set ${profile_dir} aside"
  fi
  if ! dybatpho::dry_run chezmoi apply "${profile_dir}" --force; then
    if dybatpho::is exist "${aside}"; then
      rm -rf "${profile_dir}"
      mv "${aside}" "${profile_dir}" \
        || dybatpho::die "Cannot put the live data back, it is in ${aside}"
    fi
    dybatpho::die "Cannot lay ${profile_dir} down from the dotfiles, its live data is kept"
  fi
  dybatpho::dry_run rm -rf "${aside}"
}

#######################################
# @description Copy the preferences matching some patterns into a template
# @arg $1 string Template file to write
# @arg $2 string `prefs.js` of the profile
# @arg $@ string Patterns to look for, in the order they are written
#######################################
function mozilla_profile::extract_prefs {
  local output prefs_file
  dybatpho::expect_args output prefs_file -- "$@"
  shift 2

  # Collected apart from the template: writing the matches straight into it
  # would empty a good template as soon as one pattern stops matching, and
  # `prefs.js` drops a preference as soon as it holds its default value.
  local temp_file pattern
  dybatpho::create_temp temp_file ".js"
  for pattern in "$@"; do
    grep -e "${pattern}" -- "${prefs_file}" >> "${temp_file}" || true
  done

  if [[ ! -s "${temp_file}" ]]; then
    dybatpho::warn "No preference of ${prefs_file} matches $*, keeping ${output} as it is"
    return 0
  fi
  dybatpho::dry_run cp "${temp_file}" "${output}"
}

#######################################
# @description Track paths of one folder in the dotfiles as they are, in one
#   chezmoi call
# @arg $1 string Folder holding the paths, for the warning
# @arg $@ string Paths to track, taken literally
#######################################
function mozilla_profile::track {
  local folder
  dybatpho::expect_args folder -- "$@"
  shift

  # Several of these files only exist for some profiles or some versions of
  # the application, and chezmoi reports a missing path as an error.
  local path
  local -a paths=()
  for path in "$@"; do
    if [[ -e "${path}" ]]; then
      paths+=("${path}")
    else
      dybatpho::debug "No file at ${path}, nothing to track"
    fi
  done
  ((${#paths[@]})) || return 0

  if ! dybatpho::dry_run chezmoi add --create ${paths[@]+"${paths[@]}"}; then
    dybatpho::warn "Cannot add ${#paths[@]} file(s) of ${folder}"
    MOZILLA_FAILED_STORES=$((MOZILLA_FAILED_STORES + 1))
  fi
}

#######################################
# @description Track files of a folder in the dotfiles as they are
# @arg $1 string Folder holding the files
# @arg $@ string Names of the files, relative to that folder, globs allowed
#######################################
function mozilla_profile::add {
  local folder
  dybatpho::expect_args folder -- "$@"
  shift

  # chezmoi does not expand a glob, so it is expanded here; a name matching
  # nothing is passed on as it is, for `track` to report.
  local name pattern
  local -a matches paths=()
  for name in "$@"; do
    pattern="$(dybatpho::path_join "${folder}" "${name}")"
    mapfile -t matches < <(compgen -G "${pattern}" | sort || true)
    if ((${#matches[@]})); then
      paths+=(${matches[@]+"${matches[@]}"})
    else
      paths+=("${pattern}")
    fi
  done
  mozilla_profile::track "${folder}" ${paths[@]+"${paths[@]}"}
}

#######################################
# @description Track files of a folder in the dotfiles, encrypted unless the
#   profile is the public one
# @arg $1 string Profile
# @arg $2 string Folder holding the files
# @arg $@ string Names of the files, relative to that folder
#######################################
function mozilla_profile::store {
  local profile folder
  dybatpho::expect_args profile folder -- "$@"
  shift 2
  (($#)) || return 0

  if [[ "${profile}" == "public" ]]; then
    # Taken literally: a real file name such as `[Gmail].sbd` reads as a glob.
    local name
    local -a paths=()
    for name in "$@"; do
      paths+=("$(dybatpho::path_join "${folder}" "${name}")")
    done
    mozilla_profile::track "${folder}" ${paths[@]+"${paths[@]}"}
  elif ! dybatpho::dry_run chezmoi-dycrypt encrypt -i "${profile}" -f "${folder}" -a "create" "$@"; then
    # One call now carries a whole folder, so swallowing its failure would lose
    # every file of that folder without a word. The run carries on and says so
    # at the end instead.
    dybatpho::warn "Cannot encrypt $# file(s) of ${folder}"
    MOZILLA_FAILED_STORES=$((MOZILLA_FAILED_STORES + 1))
  fi
}

#######################################
# @description Encrypt every file under a folder into the dotfiles
# @arg $1 string Profile
# @arg $2 string Folder to walk, skipped when it does not exist
# @arg $@ string Extra `find` predicates narrowing the files to take
# @note The files are handed over one folder at a time, because
#   `chezmoi-dycrypt encrypt` takes the folder once and the file names after
#   it. One process per folder also replaces the one process per file the
#   `xargs` this used to run would have paid for.
#######################################
function mozilla_profile::store_tree {
  local profile root
  dybatpho::expect_args profile root -- "$@"
  shift 2

  if ! dybatpho::is dir "${root}"; then
    dybatpho::debug "Folder ${root} does not exist, nothing to encrypt"
    return 0
  fi

  local -a files=()
  # Sorted so that the files of one folder arrive together, and null separated
  # so that a space in a profile path cannot split one name into two. A folder
  # `find` cannot fully read still hands over the files it did read, and counts
  # as a failure at the end of the run.
  local list
  dybatpho::create_temp list ".lst"
  if ! command find "${root}" -type f "$@" -print0 > "${list}"; then
    dybatpho::warn "Cannot read all of ${root}"
    MOZILLA_FAILED_STORES=$((MOZILLA_FAILED_STORES + 1))
  fi
  sort -z -o "${list}" "${list}"
  mapfile -d '' -t files < "${list}"
  ((${#files[@]})) || return 0

  local file folder current=""
  local -a batch=()
  for file in "${files[@]}"; do
    folder="$(dybatpho::path_dirname "${file}")"
    if [[ "${folder}" != "${current}" ]]; then
      mozilla_profile::store "${profile}" "${current}" "${batch[@]}"
      current="${folder}"
      batch=()
    fi
    batch+=("$(dybatpho::path_basename "${file}")")
  done
  mozilla_profile::store "${profile}" "${current}" "${batch[@]}"
}

#######################################
# @description Run the tool: refresh the live data, or update the dotfiles
# @arg $1 string Name of the function updating the dotfiles of one profile
# @env REFRESH string Refresh the live data instead of updating the dotfiles
#######################################
function mozilla_profile::run {
  # Prefixed, since the update function runs in this scope.
  local __mozilla_profile_update
  dybatpho::expect_args __mozilla_profile_update -- "$@"
  dybatpho::info "Your ${MOZILLA_APP_KIND} in chezmoi settings is ${MOZILLA_APP_NAME}"

  # Copying a profile out from under a running application reads half written
  # databases, so this is where the tool stops.
  # Only status 1 means that no process matched.
  local running=0
  pgrep -f "${MOZILLA_PROCESS}" > /dev/null || running=$?
  ((running <= 1)) \
    || dybatpho::die "Cannot tell whether ${MOZILLA_APP_NAME} is running, pgrep failed with ${running}"
  if ((running == 0)); then
    dybatpho::die "${MOZILLA_APP_NAME} is running"
  elif dybatpho::is true "${REFRESH}"; then
    dybatpho::header "Refresh from scratch ${MOZILLA_APP_NAME} settings"
    mozilla_profile::for_each_profile mozilla_profile::refresh_profile
    dybatpho::success "Refresh from scratch ${MOZILLA_APP_NAME} settings"
  else
    dybatpho::header "Update ${MOZILLA_APP_NAME} settings"
    mozilla_profile::for_each_profile "${__mozilla_profile_update}"
    ((MOZILLA_FAILED_STORES == 0)) \
      || dybatpho::die "${MOZILLA_FAILED_STORES} folder(s) could not be stored, the dotfiles are not up to date"
    dybatpho::success "Update ${MOZILLA_APP_NAME} settings"
  fi
}
