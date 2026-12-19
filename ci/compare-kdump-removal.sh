#!/usr/bin/env bash
# Two actual installations on one disposable GitHub runner. Same branch,
# firmware configuration and virtual hardware, with only the late purge varied.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
export MOALGEBRY_CI_INSTALL=1 MOALGEBRY_CI_FIRMWARE=uefi MOALGEBRY_CI_RESOLUTION=1920x1080
export MOALGEBRY_CI_KDUMP_BENCHMARK=0
out="test-results/permanent-kdump-comparison"
mkdir -p "$out"
for variant in baseline purged; do
    export MOALGEBRY_CI_KEEP_KDUMP=0
    [[ $variant != baseline ]] || export MOALGEBRY_CI_KEEP_KDUMP=1
    task="$out/$variant"
    mkdir -p "$task"
    GITHUB_ENV="$task/build.env" bash ci/plain-build.sh --build-only
    iso=$(sed -n 's/^ISO_PATH=//p' "$task/build.env" | tail -1)
    [[ $iso == dist/*-amd64.iso && -f $iso ]]
    cp image/LiveOS/filesystem.manifest "$task/filesystem.manifest"
    # Staging our exact generated file outside dist/ lets the next build enforce
    # that dist/ contains only its newly built ISO; never glob-delete builds.
    mv -- "$iso" "$task/test.iso"
    python3 ci/plain-install.py "$task/test.iso" "$task" 2>&1 | tee "$task/install.log"
    if [[ $variant == baseline ]]; then
        grep -qx 'kdump package: installed' "$task/guest-report.log"
    else
        grep -qx 'kdump package: absent' "$task/guest-report.log"
    fi
    grep -qx 'apparmor kernel: Y' "$task/guest-report.log"
    grep -qx 'apparmor service: active' "$task/guest-report.log"
    # Large and reproducible scratch files on this disposable runner only.
    rm -- "$task/test.iso" "$task/install-disk.img" "$task/installed-first-boot.qcow2"
done
printf '\n=== package differences (must be removed kdump-tools only) ===\n'
diff -u "$out/baseline/filesystem.manifest" "$out/purged/filesystem.manifest" || [[ $? == 1 ]]
for variant in baseline purged; do
    grep -v '^kdump-tools ' "$out/$variant/filesystem.manifest" > "$out/$variant/manifest-without-kdump"
done
cmp "$out/baseline/manifest-without-kdump" "$out/purged/manifest-without-kdump"
