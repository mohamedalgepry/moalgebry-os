#!/bin/bash
set -e
set -o pipefail
set -u

# The builder writes this file because a chroot cannot inherit its environment.
if [[ -f /root/moalgebry-repo.env ]]; then
    # shellcheck disable=SC1091
    . /root/moalgebry-repo.env
fi

# Our own apt repository carries only what is ours. The base, security and
# everything else stay on the Ubuntu archive, which the builder configures
# before the mods run. With MOALGEBRY_REPO_URL empty the image is built with no
# repository of ours at all, which is the honest state until one exists.
if [[ -z "${MOALGEBRY_REPO_URL:-}" ]]; then
    print_warn "NO MOALGEBRY REPOSITORY CONFIGURED: MOALGEBRY_REPO_URL was set to an empty value, so this image gets no moalgebry apt source and installs our packages from the copies in the tree only."
    print_warn "Unset it to use the default archive, or set it to the archive you want."
    exit 0
fi

print_ok "Wiring the moalgebry apt repository ($MOALGEBRY_REPO_URL)..."
# The keyring ships in the image, from the repository's own archive/ directory,
# rather than being fetched at install time: the image must not have to trust a
# network answer about which key to trust.
keyring=/usr/share/keyrings/moalgebry-archive-keyring.gpg
install -d -m 0755 /usr/share/keyrings
if [[ -f /root/archive/moalgebry-archive-keyring.gpg ]]; then
    install -m 0644 /root/archive/moalgebry-archive-keyring.gpg "$keyring"
elif [[ -n "${MOALGEBRY_REPO_KEY_URL:-}" ]]; then
    curl --fail --show-error --location "$MOALGEBRY_REPO_KEY_URL" |
        sed '1s/^\xEF\xBB\xBF//' | gpg --dearmor > "$keyring"
    judge "Fetch the moalgebry archive keyring"
else
    echo "FATAL: no archive keyring to trust the repository with" >&2
    exit 1
fi
judge "Install the moalgebry archive keyring"
mkdir -p /etc/apt/sources.list.d
# signed-by, never trusted=yes: this key may only vouch for this archive, not
# for the Ubuntu archive or anything else apt talks to.
printf 'deb [signed-by=%s] %s %s %s\n' \
    "$keyring" "$MOALGEBRY_REPO_URL" "${MOALGEBRY_REPO_SUITE:-stable}" main \
    > /etc/apt/sources.list.d/moalgebry.list
judge "Write the moalgebry apt source"
print_ok "moalgebry source line: $(cat /etc/apt/sources.list.d/moalgebry.list)"

# Pin only the names we own to our repository, and nothing else. Ubuntu keeps
# the default priority for every other package, so a stale copy of an Ubuntu
# package can never shadow the archive and security updates keep coming from
# Ubuntu.
# Pin by the archive's own Origin field, not by hostname: Origin comes from the
# signed Release, so a different server serving our index still matches, and a
# random host serving something else does not.
cat > /etc/apt/preferences.d/moalgebry <<EOF
Package: moalgebry-*
Pin: origin "Moalgebry"
Pin-Priority: 1001

Package: moalgebry
Pin: origin "Moalgebry"
Pin-Priority: 1001
EOF
judge "Write the moalgebry apt pin"

# Our archive is an origin of its own, and Ubuntu's unattended-upgrades list names
# only Ubuntu's, so a machine would never receive our updates unless a person ran
# apt by hand. This is a drop-in of ours rather than an edit of
# 50unattended-upgrades: a future Ubuntu package replaces that file, and this has
# to survive it. The origin is the archive's own Origin field from the signed
# Release, the same field the pin above uses.
cat > /etc/apt/apt.conf.d/52moalgebry-unattended <<EOF
// Install updates from our own archive, not only from Ubuntu's.
Unattended-Upgrade::Allowed-Origins {
	"Moalgebry:${MOALGEBRY_REPO_SUITE:-stable}";
};
EOF
judge "Add our archive to the unattended upgrade origins"
# The merged configuration, not the file just written: this is what
# unattended-upgrades itself will read.
printf 'unattended origins now: %s\n' \
    "$(apt-config dump 2>/dev/null | grep -i 'Allowed-Origins' | tr -s ' \n' ' ')"

# Prove the archive works from inside the image before anything relies on it:
# apt must reach the signed index and accept the signature. A failure here fails
# the build, because a source line that cannot be used is worse than none.
#
# Two different failures wear the same face, and they are not the same problem. A
# rate limit or a dropped connection is the network's fault and is worth retrying;
# an index apt refuses to accept is our fault and must stop the build at once. The
# runner that hit "TooManyRequests 503 Backend.max_conn reached" on 25 December is
# the first kind, so the update is tried three times with a growing pause, and only
# a network-shaped failure is retried.
function archive_update() {
    local output
    if output=$(apt update 2>&1); then
        printf '%s\n' "$output"
        return 0
    fi
    printf '%s\n' "$output"
    if printf '%s' "$output" | grep -qiE 'too many requests|503|connection failed|could not resolve|temporary failure|network is unreachable|timed out|connection reset'; then
        return 2
    fi
    return 1
}

archive_updated=0
pause=5
for attempt in 1 2 3; do
    if archive_update; then
        archive_updated=1
        break
    fi
    archive_status=$?
    if [[ $archive_status -eq 1 ]]; then
        print_error "apt refused the moalgebry archive for a reason that is not the network: the source line, the keyring or the index is wrong. Stopping here rather than retrying."
        exit 1
    fi
    if [[ $attempt -lt 3 ]]; then
        print_warn "the archive did not answer (attempt ${attempt} of 3, a network failure); trying again in ${pause}s"
        sleep "$pause"
        pause=$((pause * 3))
    fi
done
if [[ $archive_updated -ne 1 ]]; then
    print_error "the moalgebry archive could not be reached after three attempts. This is a network failure reaching ${MOALGEBRY_REPO_URL:-the archive}, not a fault in the image's apt configuration: nothing about the source line was proven or disproven by this run."
    exit 1
fi
judge "apt update against the moalgebry archive"
# The proof that matters is where apt would fetch the package from, not that a
# name appears in a policy listing: --print-uris names the archive it would use.
if ! apt-get install -y --print-uris moalgebry-gtk-theme 2>/dev/null | grep -q "${MOALGEBRY_REPO_URL%/}/"; then
    apt-get install -y --print-uris moalgebry-gtk-theme || true
    echo "FATAL: our archive answered but apt would not fetch our packages from it" >&2
    exit 1
fi
print_ok "Our archive is reachable, signed, and apt would fetch our packages from it."
