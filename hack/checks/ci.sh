#!/usr/bin/env bash
# Functional acceptance of the CI candidate for one platform.
#
# The CI variant is what runs the promotion machinery itself (open-pr,
# update-manifest, fetch-image-tag, update-prod-image) and, after the migration,
# the poller launchers and the PipelineRun cleaner. So this checks the tool and
# library surface those paths use, and that the Alpine mechanics are gone.
set -euo pipefail

: "${IMAGE_REF:?IMAGE_REF is required}"
: "${PLATFORM:?PLATFORM is required}"

want_arch="${PLATFORM#*/}"
want_arch="${want_arch%%/*}"

run() { docker run --rm -i --platform "${PLATFORM}" "${IMAGE_REF}" "$@"; }

fail() { echo "FAIL: $*" >&2; exit 1; }

# Ask the running container, not the local CLI: `docker image inspect --platform`
# is not available on every runner.
case "${want_arch}" in
  amd64) expected_machine="x86_64" ;;
  arm64) expected_machine="aarch64" ;;
  *) fail "unsupported platform ${PLATFORM}" ;;
esac
got_machine="$(run uname -m)"
[ "${got_machine}" = "${expected_machine}" ] || fail "image runs as ${got_machine}, expected ${expected_machine}"

os_id="$(run sh -c '. /etc/os-release; echo "${ID}:${VERSION_ID}"')"
[ "${os_id}" = "rhel:10.3" ] || fail "expected RHEL 10.3 base, got ${os_id}"

run sh -c 'command -v apk >/dev/null && exit 1 || exit 0' \
  || fail "apk is still present"
# Alpine replaced these with pip over system packages; on UBI the venv owns them.
run sh -c 'python3 -c "import boto3" 2>/dev/null && exit 1 || exit 0' \
  || fail "system python imports boto3; the payload venv must own it"

for tool in aws terraform regctl kubectl gh yq liche git make bash jq curl patch pigz gpg; do
  run sh -c "command -v ${tool} >/dev/null" || fail "${tool} is missing"
done

run aws --version >/dev/null || fail "aws --version failed"
run kubectl version --client >/dev/null || fail "kubectl is not runnable"
run gh --version >/dev/null || fail "gh is not runnable"
run yq --version >/dev/null || fail "yq is not runnable"
run liche --version >/dev/null || fail "liche is not runnable"
run terraform version >/dev/null || fail "terraform is not runnable"
run regctl version >/dev/null || fail "regctl is not runnable"

# What the promotion Tasks actually call: yq for manifest edits, git for the
# branch work, and the Python helpers through the payload venv.
run yq -n '.a.b = 1 | .a.b' >/dev/null || fail "yq cannot evaluate"
run sh -c 'git --version >/dev/null' || fail "git is not runnable"
run /opt/3scale/venv/bin/python3 -c 'import boto3, urllib3; print(boto3.__version__, urllib3.__version__)' >/dev/null \
  || fail "boto3/urllib3 are not importable from the payload venv"
run python3 -c 'import sys; assert sys.version_info[:2] == (3, 12), sys.version' \
  || fail "unexpected python version"

run sh -c 'test -x /opt/3scale/bin/run-hack-target.sh' || fail "run-hack-target.sh missing"
run /opt/3scale/bin/s3upload.py --help >/dev/null || fail "s3upload.py is not runnable"

# The CI variant must stay a CI variant: no Ruby, no MySQL client.
run sh -c 'command -v ruby >/dev/null && exit 1 || exit 0' \
  || fail "the CI variant should not carry Ruby"
run sh -c 'command -v mysqldump >/dev/null && exit 1 || exit 0' \
  || fail "the CI variant should not carry the MySQL client"

echo "ci ${PLATFORM}: ok"
