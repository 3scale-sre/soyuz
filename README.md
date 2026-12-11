# Soyuz

[![test](https://github.com/3scale-sre/soyuz/actions/workflows/test.yaml/badge.svg)](https://github.com/3scale-sre/soyuz/actions/workflows/test.yaml)
[![image-release](https://github.com/3scale-sre/soyuz/actions/workflows/image-release.yaml/badge.svg)](https://github.com/3scale-sre/soyuz/actions/workflows/image-release.yaml)
[![license](https://badgen.net/github/license/3scale-sre/soyuz)](https://github.com/3scale-sre/soyuz/blob/main/LICENSE)

[![soyuz](soyuz.jpg)](https://www.pexels.com/photo/space-technology-research-science-41006/)

## About

Docker image with basic 3scale toolbox for troubleshooting, pipelines and related tasks.

## Variants and tags

Both variants are built from the same **UBI 10 standard** base and published to
`quay.io/3scale-sre/soyuz`:

| Variant | Dockerfile | Capabilities | Consumers |
|---|---|---|---|
| `toolbox` | `Dockerfile` | Red Hat Ruby 3.3 with the obfuscator gem, MySQL 8.4 client (`mysqldump`), Python 3.12 venv with boto3, AWS CLI v2, terraform, regctl, kubectl, gh, yq, PolicyGenerator | `rds-s3-dump`, obfuscated restore, dump/restore helper pipelines |
| `ci` | `Dockerfile-ci` | git, make, bash, jq, curl, gnupg, patch, pigz, Python venv with boto3, AWS CLI v2, terraform, regctl, kubectl, gh, yq, PolicyGenerator, liche | the promotion Tasks themselves (`open-pr`, `update-manifest`, `fetch-image-tag`, `update-prod-image`), poller launchers and the PipelineRun cleaner |

Tag families:

- **Candidates**, published on every merge to main that changes a build input:
  `<variant>-ci-<run number>-<sha12>`, for example `ci-ci-42-9f1c2ab34de5`. These
  are what automation consumes; they are immutable.
- **Releases**, still published by pushing a `v*` tag (`release.yaml`): `vX.Y.Z`
  for the toolbox and `vX.Y.Z-ci` for the CI image. This is the human-facing path;
  it is no longer the only way an image is published.

## Checks

`test.yaml` builds each variant on amd64 and arm64 and then runs
`hack/checks/<variant>.sh` against the built image. The checks are functional, not
smoke: the toolbox check runs a real mysqldump-shaped obfuscation through the
obfuscator gem and asserts the removal of the Debian/Alpine mechanics; the CI
check asserts the tool surface the promotion Tasks use and that the venv (not the
system Python) owns boto3.

The same scripts run from the published image after a release, once per platform,
because the shared `image-release` workflow passes `IMAGE_REF` and `PLATFORM`.

## Base updates

`.github/image-recipe.json` pins the UBI 10 base by digest per variant. A weekly
`base-inputs-bump` run proposes a digest update when a platform these images build
actually changed — an unrelated platform moving in the base index does not open a
pull request. Each variant has its own update, so a base move can produce up to
two pull requests, both labelled `automated/base-image-bump`.
