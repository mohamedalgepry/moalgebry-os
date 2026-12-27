#!/usr/bin/env bash
# Build the apt repository that lives inside this repository.
#
# The tree is published from here - packages/ holds the .debs, repo/ holds the
# signed index - so there is no second repository and no third-party host.
# Signing is optional and controlled by APT_SIGNING_KEY: when it is set the
# Release file is signed and the image verifies it; when it is not, the script
# says so plainly, because an unsigned repository must never be what a released
# image trusts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

suite=${APT_SUITE:-stable}
component=main
arch=amd64
out=repo
packages_dir=packages

[[ -d $packages_dir ]] || { echo "no $packages_dir directory" >&2; exit 2; }
shopt -s nullglob
debs=("$packages_dir"/*.deb)
[[ ${#debs[@]} -gt 0 ]] || { echo "no packages to publish" >&2; exit 2; }

binary="$out/dists/$suite/$component/binary-$arch"
rm -rf "$out/dists"
mkdir -p "$binary"

# The packages are published from packages/ itself, not copied into a pool
# directory: one copy in the repository, and apt is happy because Filename is
# just a path relative to the archive root.

# Packages index, in the order apt expects: package, version, arch, filename,
# size and the checksums of the file actually published.
: > "$binary/Packages"
for deb in "${debs[@]}"; do
    dpkg-deb -f "$deb" > /tmp/control.$$
    printf 'Filename: %s\nSize: %s\nMD5sum: %s\nSHA256: %s\n\n' \
        "$deb" \
        "$(stat -c%s "$deb")" \
        "$(md5sum "$deb" | cut -d' ' -f1)" \
        "$(sha256sum "$deb" | cut -d' ' -f1)" >> /tmp/control.$$
    cat /tmp/control.$$ >> "$binary/Packages"
    rm -f /tmp/control.$$
done
gzip -9 -k -f "$binary/Packages"

{
    printf 'Origin: Moalgebry\nLabel: Moalgebry\nSuite: %s\nCodename: %s\nArchitectures: %s\nComponents: %s\nDescription: Moalgebry packages\n' \
        "$suite" "$suite" "$arch" "$component"
    printf 'Date: %s\n' "$(date -Ru)"
    printf 'MD5Sum:\n'
    for file in "$binary/Packages" "$binary/Packages.gz"; do
        printf ' %s %s %s\n' "$(md5sum "$file" | cut -d' ' -f1)" "$(stat -c%s "$file")" "${file#"$out/dists/$suite/"}"
    done
    printf 'SHA256:\n'
    for file in "$binary/Packages" "$binary/Packages.gz"; do
        printf ' %s %s %s\n' "$(sha256sum "$file" | cut -d' ' -f1)" "$(stat -c%s "$file")" "${file#"$out/dists/$suite/"}"
    done
} > "$out/dists/$suite/Release"

if [[ -n ${APT_SIGNING_KEY:-} && ${APT_SIGNING_KEY} == *"BEGIN PGP PRIVATE KEY BLOCK"* ]]; then
    # The secret holds the private key itself. It has to be imported before gpg can
    # use it, and the key id is then read from the key rather than taken from the
    # secret, because the secret is not an id. A throwaway GNUPGHOME keeps the
    # runner's own keyring untouched, and the file is removed as soon as gpg has it.
    export GNUPGHOME
    GNUPGHOME=$(mktemp -d)
    chmod 700 "$GNUPGHOME"
    printf '%s\n' "$APT_SIGNING_KEY" > "$GNUPGHOME/signing-key.asc"
    gpg --batch --quiet --import "$GNUPGHOME/signing-key.asc"
    rm -f "$GNUPGHOME/signing-key.asc"
    APT_SIGNING_KEY=$(gpg --batch --with-colons --list-secret-keys 2>/dev/null \
        | awk -F: '/^fpr/{print $10; exit}')
    echo "Signing with the key imported from the secret: $APT_SIGNING_KEY"
fi

if [[ -n ${APT_SIGNING_KEY:-} ]]; then
    # The key is passphrase protected on purpose: the private key is only ever
    # present as a CI secret, and a stolen copy is useless without the phrase.
    # Loopback pinentry lets gpg read the phrase from the environment instead of
    # asking a terminal that does not exist in CI.
    signing=(--batch --yes --pinentry-mode loopback --local-user "$APT_SIGNING_KEY")
    if [[ -n ${APT_SIGNING_KEY_PASSPHRASE:-} ]]; then
        signing+=(--passphrase "$APT_SIGNING_KEY_PASSPHRASE")
    fi
    gpg "${signing[@]}" --armor --detach-sign \
        --output "$out/dists/$suite/Release.gpg" "$out/dists/$suite/Release"
    gpg "${signing[@]}" --clearsign \
        --output "$out/dists/$suite/InRelease" "$out/dists/$suite/Release"
    echo "Release signed with $APT_SIGNING_KEY"
    # A published index whose signature does not verify is worse than no index,
    # so verify it here with the public keyring the image ships, not the signer's.
    keyring=${APT_KEYRING:-archive/moalgebry-archive-keyring.gpg}
    if [[ -f $keyring ]]; then
        gpg --batch --no-default-keyring --keyring "$keyring" \
            --verify "$out/dists/$suite/InRelease" >/dev/null 2>&1 \
            && echo "InRelease verifies against $keyring" \
            || { echo "InRelease does NOT verify against $keyring" >&2; exit 3; }
    fi
else
    echo "WARNING: Release is UNSIGNED. Interim only: an image that trusts this" >&2
    echo "repository without a key can be given packages by anyone who can serve it." >&2
fi

printf 'repository tree:\n'
find "$out" -type f | sort
