#!/usr/bin/env bash
# Functional acceptance of the toolbox candidate for one platform.
#
# Called with IMAGE_REF and PLATFORM set (the shared image-release workflow does
# this once per platform; test.yaml does it per matrix entry). The point is not
# that the image builds: it is that the capabilities the dump and obfuscate
# targets actually use are present and run, and that the operating system is the
# one this migration claims.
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

# The migration exists to remove these two operating systems from the payload.
run sh -c 'command -v apk >/dev/null && exit 1 || exit 0' \
  || fail "apk is still present"
run sh -c 'dpkg --version >/dev/null 2>&1 && exit 1 || exit 0' \
  || fail "dpkg is still present"

mysql_version="$(run mysqldump --version)"
case "${mysql_version}" in
  *"Ver 8.4"*) ;;
  *) fail "unexpected mysqldump: ${mysql_version}" ;;
esac
run sh -c 'mysqldump --help 2>/dev/null | grep -q -- --set-gtid-purged' \
  || fail "mysqldump lacks --set-gtid-purged (used by hack/rds-s3-dump/run.sh)"

ruby_version="$(run ruby -v)"
case "${ruby_version}" in
  "ruby 3.3"*) ;;
  *) fail "unexpected ruby: ${ruby_version}" ;;
esac
run ruby -e 'require "json"; require "my_obfuscate"; exit(MyObfuscate.respond_to?(:new) ? 0 : 1)' \
  || fail "the obfuscator library does not load"

# End-to-end obfuscation of a complete-insert fixture. my_obfuscate parses
# `mysqldump -c` output, i.e. INSERT statements that name their columns.
out="$(printf '%s\n' 'INSERT INTO `t` (`email`,`token`) VALUES ("a@example.com","access-token-1234");' |
  run ruby -e '
    require "my_obfuscate"
    config = { :t => { :email => :email, :token => { :type => :fixed, :string => "redacted" } } }
    MyObfuscate.new(config).obfuscate(STDIN, STDOUT)
  ')" || fail "obfuscation run failed"
case "${out}" in
  *"INSERT INTO"*) ;;
  *) fail "obfuscated output lost its statement shape: ${out}" ;;
esac
case "${out}" in
  *"access-token-1234"*) fail "the access token was not obfuscated" ;;
esac
case "${out}" in
  *"redacted"*) ;;
  *) fail "the fixed replacement was not applied: ${out}" ;;
esac

run python3 -c 'import sys; assert sys.version_info[:2] == (3, 12), sys.version' \
  || fail "unexpected python version"
run /opt/3scale/venv/bin/python3 -c 'import boto3; print(boto3.__version__)' >/dev/null \
  || fail "boto3 is not importable from the payload venv"
run /opt/3scale/venv/bin/python3 -c 'import urllib3; print(urllib3.__version__)' >/dev/null \
  || fail "urllib3 is not importable from the payload venv"

for tool in aws terraform regctl kubectl gh yq ruby mysql mysqldump pigz jq git make; do
  run sh -c "command -v ${tool} >/dev/null" || fail "${tool} is missing"
done
run aws --version >/dev/null || fail "aws --version failed"
run kubectl version --client >/dev/null || fail "kubectl is not runnable"
run gh --version >/dev/null || fail "gh is not runnable"
run yq --version >/dev/null || fail "yq is not runnable"

# The payload entrypoints must exist and be executable, including the renamed
# interpreter for s3upload.py.
run sh -c 'test -x /opt/3scale/bin/run-hack-target.sh' || fail "run-hack-target.sh missing"
run /opt/3scale/bin/s3upload.py --help >/dev/null || fail "s3upload.py is not runnable"

echo "toolbox ${PLATFORM}: ok (${mysql_version}; ${ruby_version})"
