#!/bin/bash

#==========================
# Color
#==========================
export Green="\033[32m"
export Red="\033[31m"
export Yellow="\033[33m"
export Blue="\033[36m"
export Font="\033[0m"
export GreenBG="\033[42;37m"
export RedBG="\033[41;37m"
export INFO="${Blue}[ INFO ]${Font}"
export OK="${Green}[  OK  ]${Font}"
export ERROR="${Red}[FAILED]${Font}"
export WARNING="${Yellow}[ WARN ]${Font}"

#==========================
# Print Colorful Text
#==========================
function print_ok() {
  echo -e "${OK} ${Blue} $1 ${Font}"
}

function print_info() {
  echo -e "${INFO} ${Font} $1"
}

function print_error() {
  echo -e "${ERROR} ${Red} $1 ${Font}"
}

function print_warn() {
  echo -e "${WARNING} ${Yellow} $1 ${Font}"
}

function judge() {
  if [[ 0 -eq $? ]]; then
    print_ok "$1 succeeded"
    sleep 0.2
  else
    print_error "$1 failed"
    exit 1
  fi
}

function wait_network() {
    local wget_opts=(--spider -q --timeout=5 --tries=1)

    until wget "${wget_opts[@]}" https://github.com; do
        echo "Waiting for network (https://github.com) ... ETA: 25s"
        sleep 1
    done

    print_ok "Network is online. Continue..."
}

export -f print_ok print_error print_warn judge wait_network print_info

#==========================
# Our own packages
#==========================
# A package this project builds is installed from the tree the image is built from.
# The archive is a copy of those packages for machines that are already installed;
# asking apt for them made every build depend on raw.githubusercontent.com, which
# rate-limits a runner, and a build on 25 December died on exactly that
# ("TooManyRequests 503 Backend.max_conn reached"). Ubuntu's own packages still come
# from apt, through the same sources as before: only our packages change route.
#
# Names with no .deb in /root/packages fall through to the archive when one is
# configured, so a build without the packages still works.
function install_our_packages() {
    local names=("$@") name file found
    local debs=()
    local missing=()
    for name in "${names[@]}"; do
        found=0
        for file in /root/packages/"${name}"_*.deb; do
            if [[ -e "$file" ]]; then
                debs+=("$file")
                found=1
            fi
        done
        if [[ $found -eq 0 ]]; then
            missing+=("$name")
        fi
    done
    if [[ ${#debs[@]} -gt 0 ]]; then
        print_ok "Installing ${#debs[@]} package(s) from the tree: ${names[*]}"
        # Unpack everything first, then configure, so a package that names another
        # in Depends is satisfied whatever order the file names come in.
        dpkg --unpack "${debs[@]}"
        # A Depends that names an Ubuntu package is not in the tree, and dpkg cannot
        # configure ours until apt brings it: moalgebry-shell-theme needs
        # gnome-shell-extension-user-theme, and the build of 25 December stopped there
        # with "dpkg: dependency problems prevent configuration". apt fetches only the
        # Ubuntu side - ours are already unpacked from the tree - and --no-remove means
        # apt aborts rather than remove anything to make the problem go away. If apt
        # still cannot satisfy it, the configure below fails and the build stops.
        if ! dpkg --configure -a; then
            print_info "Unmet dependency after unpacking the tree; asking apt for the Ubuntu side"
            apt-get install -y --no-remove -f
            dpkg --configure -a
        fi
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        if [[ -n "${MOALGEBRY_REPO_URL:-}" ]]; then
            print_ok "Not in the tree, installing from our archive: ${missing[*]}"
            apt install -y "${missing[@]}"
        else
            print_error "no package in the tree for: ${missing[*]}"
            return 1
        fi
    fi
    return 0
}

function install_our_package() {
    install_our_packages "$1"
}

# A mod is run as its own bash process, not sourced into this one, so the functions
# have to be exported or a mod calling them gets "command not found" - which is how
# the build of 25 December died at mod 79.
export -f install_our_packages
export -f install_our_package
