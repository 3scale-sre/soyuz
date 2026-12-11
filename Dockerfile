# Common UBI 10 base for both Soyuz variants.
#
# The digest is maintained by the image recipe's `base-images` update; a UBI
# 10.x patch release is proposed as a reviewed pull request rather than being
# picked up implicitly. The ARG is declared before the first FROM so every stage
# uses the same base.
ARG BASE_IMAGE=registry.access.redhat.com/ubi10/ubi:10.3

FROM hashicorp/terraform:1.17.3 AS terraform
FROM amazon/aws-cli:2.42.7 AS aws
FROM regclient/regctl:v0.11.7 AS regctl

# Build-only stage. Nothing from it ships except the four binaries below: the Red
# Hat Go toolset compiles PolicyGenerator, and the published upstream release
# artifacts (kubectl, gh, yq) are fetched rather than built.
# The tools stage always runs on the build host: the payload binaries are
# cross-compiled for TARGETARCH, so an arm64 build does not emulate a Go toolchain.
FROM --platform=${BUILDPLATFORM} ${BASE_IMAGE} AS tools

ARG TARGETARCH

ENV KUBECTL_VERSION="v1.37.2"
ENV GITHUB_CLI_VERSION="2.105.0"
ENV YQ_VERSION="v4.54.3"
ENV POLICY_GENERATOR_VERSION="v1.19.0"

RUN dnf -y -q install --setopt=install_weak_deps=False \
      go-toolset git wget tar gzip findutils \
    && dnf -q clean all && rm -rf /var/cache/dnf

RUN set -eux; \
    case "${TARGETARCH}" in arm64) arch=arm64 ;; amd64) arch=amd64 ;; *) echo "unsupported TARGETARCH=${TARGETARCH}" >&2; exit 1 ;; esac; \
    mkdir -p /out; \
    wget -q -O /out/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${arch}/kubectl"; \
    wget -q -O /tmp/gh.tgz "https://github.com/cli/cli/releases/download/v${GITHUB_CLI_VERSION}/gh_${GITHUB_CLI_VERSION}_linux_${arch}.tar.gz"; \
    tar --strip-components=2 --extract --file /tmp/gh.tgz "gh_${GITHUB_CLI_VERSION}_linux_${arch}/bin/gh"; \
    mv gh /out/gh; \
    wget -q -O /tmp/yq.tgz "https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_${arch}.tar.gz"; \
    tar --extract --file /tmp/yq.tgz "./yq_linux_${arch}"; \
    mv "yq_linux_${arch}" /out/yq; \
    chmod 775 /out/kubectl /out/gh /out/yq

# Built from source: the published release binaries are linked against an older
# Go toolchain and keep inheriting its stdlib CVEs. Dependency versions are
# pinned so a rebuild is reproducible.
RUN set -eux; \
    git clone --depth 1 --branch "${POLICY_GENERATOR_VERSION}" \
      https://github.com/open-cluster-management-io/policy-generator-plugin.git /src; \
    cd /src; \
    go get golang.org/x/net@v0.62.0 golang.org/x/text@v0.44.0; \
    CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} go build -trimpath -o /out/PolicyGenerator ./cmd/PolicyGenerator; \
    chmod 775 /out/PolicyGenerator

# Python payload: boto3 and its transitive dependencies are hash-locked and live
# in their own venv, so no RPM-managed library is overwritten.
FROM ${BASE_IMAGE} AS python

RUN dnf -y -q install --setopt=install_weak_deps=False python3-pip \
    && dnf -q clean all && rm -rf /var/cache/dnf

COPY requirements/boto3.txt /tmp/requirements.txt

RUN python3 -m venv /opt/3scale/venv \
    && /opt/3scale/venv/bin/pip install --quiet --no-cache-dir --require-hashes -r /tmp/requirements.txt \
    && rm -f /tmp/requirements.txt

FROM ${BASE_IMAGE}

ENV LANG="en_US.UTF-8"
ENV LANGUAGE="en_US.UTF-8"
ENV LC_ALL="en_US.UTF-8"

# Runtime capabilities: Red Hat Ruby and MySQL dump client, plus the shell and
# archive tooling the dump/obfuscate targets use. No Debian Ruby copy, no Oracle
# MySQL tarball, no hand-copied shared libraries.
RUN dnf -y -q install --setopt=install_weak_deps=False \
      git make openssh-clients wget curl jq glibc-langpack-en gnupg2 less \
      pigz tar gzip unzip zip xz \
      ruby rubygem-json mysql8.4 \
    && dnf -q clean all && rm -rf /var/cache/dnf

# The gem is the repository obfuscator, loaded as a library by
# hack/rds-s3-dump/obfuscator.rb. Version-pinned: its API is what the dump path
# depends on.
RUN gem install --no-document --quiet -v 0.6 my_obfuscate \
    && rm -rf /usr/local/share/gems/cache

COPY --from=tools --chmod=775 /out/kubectl /out/gh /out/yq /usr/local/bin/

ENV KUSTOMIZE_PLUGIN_HOME="/opt/kustomize/plugin"
COPY --from=tools --chmod=775 /out/PolicyGenerator \
  /opt/kustomize/plugin/policy.open-cluster-management.io/v1/policygenerator/PolicyGenerator

COPY --from=terraform /bin/terraform /usr/local/bin/terraform
COPY --from=regctl /regctl /usr/local/bin/regctl
COPY --from=aws /usr/local/aws-cli /usr/local/aws-cli
COPY --from=python /opt/3scale/venv /opt/3scale/venv

ENV AWS_BIN="/usr/local/aws-cli/v2/current/bin"
ENV BIN_3SCALE="/opt/3scale/bin"
ENV PATH="$BIN_3SCALE:$AWS_BIN:$PATH"

ADD bin/ $BIN_3SCALE
RUN chmod -R 0755 $BIN_3SCALE
