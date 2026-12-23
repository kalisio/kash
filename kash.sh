#!/usr/bin/env bash

### Variables provided by this script
###   - TMP_DIR: a path where to write temp files
###   - OS_ID: debian or ubuntu or alpine ...
###   - OS_VERSION:
###   - CI: true or false
###   - CI_ID: github or gitlab or travis or empty (CI = false)

### Docs for CI systems:
###  - github actions: https://docs.github.com/en/actions/learn-github-actions/variables#default-environment-variables
###  - gitlab ci: https://docs.gitlab.com/ee/ci/variables/predefined_variables.html
###  - travis ci: https://docs.travis-ci.com/user/environment-variables/#default-environment-variables


if [[ -n ${KASH_LOADED:-} ]]; then
    return 0 2>/dev/null || exit 0
fi
KASH_LOADED=1

### Host detection
###

. /etc/os-release

OS_ID=$ID
OS_VERSION=${VERSION_ID:-}

# VERSION_ID is an optional field, do what we can to deduce when missing
if [[ "$OS_VERSION" = "" ]]; then
    case "$OS_ID" in
        debian)
            OS_VERSION=$(cat /etc/debian_version)
            OS_VERSION=${OS_VERSION%%.*}
            ;;
        *)
            OS_VERSION=unknown
            ;;
    esac
fi

echo "Running on ${OS_ID}-${OS_VERSION}"

CI=false
CI_ID=

if [ "${GITHUB_ACTIONS:-}" = true ]; then
    CI_ID="github"

    # Add ~/.local/bin to PATH
    mkdir -p "$HOME/.local/bin"
    export PATH=$PATH:$HOME/.local/bin
elif [ "${GITLAB_CI:-}" = true ]; then
    CI_ID="gitlab"

    # Add ~/.local/bin to PATH
    mkdir -p "$HOME/.local/bin"
    export PATH=$PATH:$HOME/.local/bin
elif [  "${TRAVIS:-}" = true ]; then
    CI_ID="travis"
fi

if [ -n "$CI_ID" ]; then
    CI=true
    echo "Running in CI mode ($CI_ID) ..."

    # Make sure we have the requirements to run kash functions
    set +e
    command -v curl >/dev/null 2>&1 && command -v git >/dev/null 2>&1 && command -v sha256sum >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1
    RC=$?
    set -e

    if [ "$RC" -ne 0 ]; then
        case "$OS_ID" in
            debian | ubuntu)
                if [ "$(id -u)" -eq 0 ]; then
                    apt-get update && apt-get --no-install-recommends --yes install sudo curl ca-certificates coreutils git unzip
                else
                    sudo apt-get update && sudo apt-get --no-install-recommends --yes install curl ca-certificates coreutils git unzip
                fi
                ;;
            alpine)
                apk update && apk add curl ca-certificates coreutils git unzip
                ;;
            *)
                ;;
        esac
    fi

    # Emulate development k-mongo when running on CI
    cat <<EOF > ~/.local/bin/k-mongo
#!/usr/bin/env bash
mongod --dbpath /var/lib/mongo --logpath /var/log/mongodb/mongod.log --fork --port 27017
EOF
    chmod a+x ~/.local/bin/k-mongo

    # Most CI services understand ANSI colors
    export TERM=xterm-color

    # Allow nvm to work on alpine distro (downloads an unofficial build targeting musl libc)
    # See:
    #   - https://github.com/nvm-sh/nvm/issues/1102#issuecomment-1112898778
    #   - https://github.com/nvm-sh/nvm/pull/3212
    if [ "$OS_ID" = "alpine" ]; then
        export NVM_NODEJS_ORG_MIRROR="https://unofficial-builds.nodejs.org/download/release" # Set up unofficial builds
    fi
fi

# If nvm is present, make it available to script
if [ -d "$HOME/.nvm" ]; then
    . "$HOME/.nvm/nvm.sh"
fi

# If sonar-scanner-cli is present, add it to PATH
# See install_sonar_scanner_cli
if [ -d "$HOME/.local/sonar-scanner" ]; then
    export PATH=$PATH:$HOME/.local/sonar-scanner/bin
fi

# Define a TMP_DIR to operate with temp files
if [ -n "${RUNNER_TEMP:-}" ]; then # RUNNER_TEMP is Github Action specific
    TMP_DIR="$RUNNER_TEMP"
else
    TMP_DIR="$(mktemp -d -p "${XDG_RUNTIME_DIR:-}" kalisio.XXXXXX)"
fi

### Requirements
###

# https://github.com/mikefarah/yq/releases
YQ_VERSION=4.40.5
# https://github.com/FiloSottile/age/releases
AGE_VERSION=1.4.0
# https://github.com/getsops/sops/releases
SOPS_VERSION=3.13.3

# https://github.com/kubernetes/kubernetes/tree/master/CHANGELOG
KUBECTL_VERSION=1.35.11
# https://github.com/helm/helm/releases
HELM_VERSION=3.22.2
# https://github.com/helmfile/helmfile/releases
HELMFILE_VERSION=1.8.7
# https://github.com/rclone/rclone/releases
RCLONE_VERSION=1.73.4
# https://github.com/cli/cli/releases
GH_VERSION=2.88.0
# https://github.com/nvm-sh/nvm/releases
NVM_VERSION=0.40.3
# https://github.com/pnpm/pnpm/releases
PNPM_VERSION=10.34.5
# https://nodejs.org/en/about/previous-releases#looking-for-latest-release-of-a-version-branch
NODE20_VERSION=20.19
NODE22_VERSION=22.21
NODE24_VERSION=24.22.1
NODE26_VERSION=26.12.1

# https://www.mongodb.com/try/download/community
MONGODB7_VERSION=7.0.21
MONGODB8_VERSION=8.0.10

# https://docs.sonarsource.com/sonarqube-server/latest/analyzing-source-code/scanners/sonarscanner/
SONAR_SCANNER_CLI_VERSION=6.2.1.4610

# https://github.com/aquasecurity/trivy/releases
TRIVY_VERSION=0.77.0
TRIVY_SHA256=c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6

# Install yq in ~/.local/bin
# Arg1: a writable folder where to write downloaded files
install_yq() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/yq"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://github.com/mikefarah/yq/releases/download/v${YQ_VERSION}/yq_linux_amd64.tar.gz
        # checksum has to be extracted from custom file ...
        curl -OLsS https://github.com/mikefarah/yq/releases/download/v${YQ_VERSION}/checksums
        curl -OLsS https://github.com/mikefarah/yq/releases/download/v${YQ_VERSION}/checksums_hashes_order
        curl -OLsS https://github.com/mikefarah/yq/releases/download/v${YQ_VERSION}/extract-checksum.sh
        chmod u+x extract-checksum.sh
        ./extract-checksum.sh "SHA-256" "yq_linux_amd64.tar.gz" | awk '{ print $2 " " $1}' | sha256sum --check --quiet
        cd ~-
    fi
    cd "$DL_PATH"
    tar xf yq_linux_amd64.tar.gz
    mv yq_linux_amd64 ~/.local/bin/yq
    chmod u+x ~/.local/bin/yq
    cd ~-
}

# Call this to ensure yq is available
ensure_yq() {
    set +e
    command -v yq >/dev/null 2>&1
    local RC=$?
    set -e

    if [ "$RC" -ne  0 ]; then
        mkdir -p "$TMP_DIR/dl"
        install_yq "$TMP_DIR/dl"
    fi
}

# Install age in ~/.local/bin
# Arg1: a writable folder where to write downloaded files
install_age() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/age"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://github.com/FiloSottile/age/releases/download/v${AGE_VERSION}/age-v${AGE_VERSION}-linux-amd64.tar.gz
        # no checksum ...
        cd ~-
    fi
    cd "$DL_PATH"
    tar xf age-v${AGE_VERSION}-linux-amd64.tar.gz
    cp age/age ~/.local/bin
    cp age/age-keygen ~/.local/bin
    cd ~-
}

# Call this to ensure age is available
ensure_age() {
    set +e
    command -v age >/dev/null 2>&1
    local RC=$?
    set -e

    if [ "$RC" -ne  0 ]; then
        mkdir -p "$TMP_DIR/dl"
        install_age "$TMP_DIR/dl"
    fi
}

# Install sops in ~/.local/bin
# Arg1: a writable folder where to write downloaded files
install_sops() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/sops"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}/sops-v${SOPS_VERSION}.linux.amd64
        curl -OLsS https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}/sops-v${SOPS_VERSION}.checksums.txt
        sha256sum --ignore-missing --quiet -c sops-v${SOPS_VERSION}.checksums.txt
        cd ~-
    fi
    cd "$DL_PATH"
    cp sops-v${SOPS_VERSION}.linux.amd64 ~/.local/bin/sops
    chmod u+x ~/.local/bin/sops
    cd ~-
}

# Call this to ensure sops is available
ensure_sops() {
    set +e
    command -v sops >/dev/null 2>&1
    local RC=$?
    set -e

    if [ "$RC" -ne  0 ]; then
        mkdir -p "$TMP_DIR/dl"
        install_sops "$TMP_DIR/dl"
    fi
}

# Make sure nvm is installed
# Arg1: a writable folder where to write downloaded files
# NOTE: also define 'yarn' as a default package, ie. it'll be automatically
# installed with each node version. pnpm is installed separately in ~/.local/bin
# (see install_pnpm) so it doesn't depend on the active node version.
install_nvm() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/nvm"

    # Node builds for alpine x64/musl required libstdc++
    # See. https://github.com/nvm-sh/nvm/issues/1102#issuecomment-550572252
    if [ "$OS_ID" = "alpine" ] && [ "${CI:-}" = true ]; then
        apk add libstdc++
    fi

    mkdir -p "$DL_PATH" && cd "$DL_PATH"
    curl -OLsS https://raw.githubusercontent.com/nvm-sh/nvm/v${NVM_VERSION}/install.sh
    # Make sure current user has a .bashrc where nvm installer will setup things since we mandate bash as execution shell
    if [ ! -f "$HOME/.bashrc" ]; then touch "$HOME/.bashrc"; fi
    bash ./install.sh
    # Tell nvm to install yarn with every node installation
    # cf. https://github.com/nvm-sh/nvm?tab=readme-ov-file#default-global-packages-from-file-while-installing
    # We use bash -i to have $NVM_DIR loaded
    bash -i -c 'echo "yarn" > "$NVM_DIR/default-packages"'
    cd ~-

    # Standalone binary, doesn't need node to be installed yet
    install_pnpm
}

# Install node16, requires nvm to be installed
install_node16() {
    bash -i -c "nvm install $NODE16_VERSION"
}

# Install node18, requires nvm to be installed
install_node18() {
    bash -i -c "nvm install $NODE18_VERSION"
}

# Install node20, requires nvm to be installed
install_node20() {
    bash -i -c "nvm install $NODE20_VERSION"
}

# Install node22, requires nvm to be installed
install_node22() {
    bash -i -c "nvm install $NODE22_VERSION"
}

# Install node24, requires nvm to be installed
install_node24() {
    bash -i -c "nvm install $NODE24_VERSION"
}

# Install node26, requires nvm to be installed
# NOTE: official node 26 binaries are linked against libatomic.so.1 which
# minimal images (eg. debian:12 used on CI) do not provide
install_node26() {
    case "$OS_ID" in
        debian | ubuntu)
            if ! dpkg -s libatomic1 >/dev/null 2>&1; then
                sudo apt-get update && sudo apt-get --no-install-recommends --yes install libatomic1
            fi
            ;;
        *)
            ;;
    esac
    bash -i -c "nvm install $NODE26_VERSION"
}

# Return the node package manager
get_node_package_manager() {
    local REPO_ROOT="$1"
    if [ -f "$REPO_ROOT/pnpm-lock.yaml" ]; then
        echo "pnpm"
        return 0
    fi
    if [ -f "$REPO_ROOT/yarn.lock" ]; then
        echo "yarn"
        return 0
    fi
    if [ -f "$REPO_ROOT/package-lock.json" ]; then
        echo "npm"
        return 0
    fi
    # Check for the packageManager property in package.json if any
    if [ -f "$REPO_ROOT/package.json" ]; then
        local PM=$(grep -o '"packageManager"[[:space:]]*:[[:space:]]*"[^"]*"' "$REPO_ROOT/package.json" | cut -d'"' -f4 | cut -d'@' -f1)
        if [ -n "$PM" ]; then
            echo "$PM"
            return 0
        fi
    fi
    # Fallback
    echo "npm"
    return 0
}

# Install mongo7 in ~/.local/bin/mongo7
# Arg1: a writable folder where to write downloaded files
# NOTE: each mongo version is installed in a separate folder to support multiple versions
install_mongo7() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/mongo7"
    mkdir -p "$DL_PATH" && cd "$DL_PATH"
    case "$OS_ID" in
        debian)
            local MONGODB_SUFFIX=debian12-${MONGODB7_VERSION}
            ;;
        ubuntu)
            local MONGODB_SUFFIX=ubuntu2204-${MONGODB7_VERSION}
            ;;
        *)
    esac

    curl -OLsS "https://fastdl.mongodb.org/linux/mongodb-linux-x86_64-${MONGODB_SUFFIX}.tgz"
    tar xf "mongodb-linux-x86_64-${MONGODB_SUFFIX}.tgz"
    mkdir -p ~/.local/bin/mongo7
    cp -fR "mongodb-linux-x86_64-${MONGODB_SUFFIX}/bin/mongod" ~/.local/bin/mongo7
    sudo mkdir -p /var/lib/mongo7 && sudo mkdir -p /var/log/mongodb7
    sudo chmod a+rwx /var/lib/mongo7 && sudo chmod a+rwx /var/log/mongodb7
    cd ~-
}

# Install mongo8 in ~/.local/bin/mongo8
# Arg1: a writable folder where to write downloaded files
# NOTE: each mongo version is installed in a separate folder to support multiple versions
install_mongo8() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/mongo8"
    mkdir -p "$DL_PATH" && cd "$DL_PATH"
    case "$OS_ID" in
        debian)
            local MONGODB_SUFFIX=debian12-${MONGODB8_VERSION}
            ;;
        ubuntu)
            local MONGODB_SUFFIX=ubuntu2204-${MONGODB8_VERSION}
            ;;
        *)
    esac

    curl -OLsS "https://fastdl.mongodb.org/linux/mongodb-linux-x86_64-${MONGODB_SUFFIX}.tgz"
    tar xf "mongodb-linux-x86_64-${MONGODB_SUFFIX}.tgz"
    mkdir -p ~/.local/bin/mongo8
    cp -fR "mongodb-linux-x86_64-${MONGODB_SUFFIX}/bin/mongod" ~/.local/bin/mongo8
    sudo mkdir -p /var/lib/mongo8 && sudo mkdir -p /var/log/mongodb8
    sudo chmod a+rwx /var/lib/mongo8 && sudo chmod a+rwx /var/log/mongodb8
    cd ~-
}

# Install sonar-scanner in ~/.local/sonar-scanner-cli
# Arg1: a writable folder where to write downloaded files
install_sonar_scanner_cli() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/sonarscannercli"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://binaries.sonarsource.com/Distribution/sonar-scanner-cli/sonar-scanner-cli-${SONAR_SCANNER_CLI_VERSION}-linux-x64.zip
        unzip sonar-scanner-cli-${SONAR_SCANNER_CLI_VERSION}-linux-x64.zip
        cd ~-
    fi
    cd "$DL_PATH"
    mv sonar-scanner-${SONAR_SCANNER_CLI_VERSION}-linux-x64 ~/.local/sonar-scanner
    cd ~-
}

# Install kubectl in ~/.local/bin
# Expected args:
#  1. a writable folder where to write downloaded files
install_kubectl() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/kubectl"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://dl.k8s.io/release/v${KUBECTL_VERSION}/bin/linux/amd64/kubectl && \
        curl -OLsS https://dl.k8s.io/release/v${KUBECTL_VERSION}/bin/linux/amd64/kubectl.sha256 && \
        echo "$(cat kubectl.sha256) kubectl" | sha256sum --check
        cd ~-
    fi
    cd "$DL_PATH"
    mv kubectl ~/.local/bin/kubectl
    chmod u+x ~/.local/bin/yq
    cd ~-
}

# Install helm in ~/.local/bin
# Expected args:
#  1. a writable folder where to write downloaded files
install_helm() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/helm"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://get.helm.sh/helm-v${HELM_VERSION}-linux-amd64.tar.gz
        curl -OLsS https://get.helm.sh/helm-v${HELM_VERSION}-linux-amd64.tar.gz.sha256sum
        sha256sum --ignore-missing --quiet -c helm-v${HELM_VERSION}-linux-amd64.tar.gz.sha256sum
        cd ~-
    fi
    cd "$DL_PATH"
    tar xf helm-v${HELM_VERSION}-linux-amd64.tar.gz
    cp linux-amd64/helm ~/.local/bin
    cd ~-
}

# Install helmfile in ~/.local/bin
# Expected args:
#  1. a writable folder where to write downloaded files
install_helmfile() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/helmfile"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://github.com/helmfile/helmfile/releases/download/v${HELMFILE_VERSION}/helmfile_${HELMFILE_VERSION}_linux_amd64.tar.gz
        curl -OLsS https://github.com/helmfile/helmfile/releases/download/v${HELMFILE_VERSION}/helmfile_${HELMFILE_VERSION}_checksums.txt
        sha256sum --ignore-missing --quiet -c helmfile_${HELMFILE_VERSION}_checksums.txt
        cd ~-
    fi
    cd "$DL_PATH"
    tar xf helmfile_${HELMFILE_VERSION}_linux_amd64.tar.gz
    cp helmfile ~/.local/bin
    cd ~-
}

# Returns 0 if a given git tag already exists, 1 otherwise.
# Arg1: the tag name (eg. geokoder-1.2.0)
# Arg2: the repository directory (defaults to current directory)
git_tag_exists() {
    local TAG_NAME="$1"
    local REPO_DIR="${2:-.}"
    git -C "$REPO_DIR" show-ref --tags "$TAG_NAME" --quiet
}

# Updates dependencies, lints and packages a Helm chart into a destination directory.
# Arg1: the chart name (relative to the charts/ directory)
# Arg2: the destination directory for the .tgz archive
# Arg3: optional version override (if not set, uses version from Chart.yaml)
# Arg4: the repository root (defaults to current directory)
package_chart() {
    local CHART="$1"
    local DEST_DIR="$2"
    local VERSION="${3:-}"
    local REPO_ROOT="${4:-.}"

    helm dependencies update "$REPO_ROOT/charts/$CHART"
    helm lint "$REPO_ROOT/charts/$CHART"

    if [[ -n "$VERSION" ]]; then
        helm package "$REPO_ROOT/charts/$CHART" \
            --destination "$DEST_DIR" \
            --version "$VERSION"
    else
        helm package "$REPO_ROOT/charts/$CHART" \
            --destination "$DEST_DIR"
    fi
}

# Pushes all Helm chart archives from a directory to an OCI registry.
# Arg1: the directory containing .tgz archives
# Arg2: the OCI registry URL (without oci:// prefix)
push_charts_oci() {
    local CHARTS_DIR="$1"
    local REGISTRY_URL="$2"

    for TGZ in "$CHARTS_DIR"/*.tgz; do
        helm push "$TGZ" "oci://$REGISTRY_URL"
    done
}

# Pushes all Helm chart archives from a directory to an S3-compatible storage via rclone
# and rebuilds the Helm repository index once at the end.
# Arg1: the directory containing .tgz archives
# Arg2: the rclone remote name (eg. kalisio_charts)
# Arg3: the path to the rclone config file
push_charts_s3() {
    local CHARTS_DIR="$1"
    local RCLONE_REMOTE="$2"
    local RCLONE_CONF="$3"

    # Upload all chart archives
    rclone copy --config "$RCLONE_CONF" "$CHARTS_DIR" "$RCLONE_REMOTE:" \
        --include "*.tgz"

    # Rebuild index.yaml by merging with the existing one , once for all charts
    rclone copy --config "$RCLONE_CONF" "$RCLONE_REMOTE:index.yaml" "$CHARTS_DIR" \
        2>/dev/null || true
    helm repo index "$CHARTS_DIR" --merge "$CHARTS_DIR/index.yaml"

    # Upload the updated index.yaml only
    rclone copy --config "$RCLONE_CONF" "$CHARTS_DIR/index.yaml" "$RCLONE_REMOTE:"
}


# Install rclone in ~/.local/bin
# Arg1: a writable folder where to write downloaded files
install_rclone() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/rclone"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://downloads.rclone.org/v${RCLONE_VERSION}/rclone-v${RCLONE_VERSION}-linux-amd64.zip
        curl -OLsS https://downloads.rclone.org/v${RCLONE_VERSION}/SHA256SUMS
        grep "rclone-v${RCLONE_VERSION}-linux-amd64.zip" SHA256SUMS | sha256sum --check --quiet
        cd ~-
    fi
    cd "$DL_PATH"
    unzip -q rclone-v${RCLONE_VERSION}-linux-amd64.zip
    cp rclone-v${RCLONE_VERSION}-linux-amd64/rclone ~/.local/bin
    cd ~-
}

# Install gh CLI in ~/.local/bin
# Expected args:
#  1. a writable folder where to write downloaded files
install_gh() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/gh"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz
        curl -OLsS https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_checksums.txt
        sha256sum --ignore-missing --quiet -c gh_${GH_VERSION}_checksums.txt
        cd ~-
    fi
    cd "$DL_PATH"
    tar xf gh_${GH_VERSION}_linux_amd64.tar.gz
    cp gh_${GH_VERSION}_linux_amd64/bin/gh ~/.local/bin
    cd ~-
}

# Call this to ensure gh is available
ensure_gh() {
    set +e
    command -v gh >/dev/null 2>&1
    local RC=$?
    set -e
    if [ "$RC" -ne 0 ]; then
        mkdir -p "$TMP_DIR/dl"
        install_gh "$TMP_DIR/dl"
    fi
}

# Install trivy in ~/.local/bin
# NOTE: the archive checksum is pinned in TRIVY_SHA256 instead of being read from the release
# checksums file, so that a compromised release cannot be installed (see CVE-2026-33634).
# Expected args:
#  1. a writable folder where to write downloaded files
install_trivy() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/trivy"
    if [ ! -d "$DL_PATH" ]; then
        mkdir -p "$DL_PATH" && cd "$DL_PATH"
        curl -OLsS https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz
        cd ~-
    fi
    cd "$DL_PATH"
    # Always check the archive before extracting it, even if it was downloaded earlier.
    # Explicit return: 'set -e' is ignored when the caller runs us in a condition (eg. 'cmd || ...')
    echo "${TRIVY_SHA256}  trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" | sha256sum --check --quiet || { cd ~-; return 1; }
    tar xf trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz
    cp trivy ~/.local/bin
    cd ~-
}

# Call this to ensure trivy is available in the pinned version (TRIVY_VERSION)
# NOTE: fails if another trivy version is found in the PATH (see CVE-2026-33634)
ensure_trivy() {
    set +e
    command -v trivy >/dev/null 2>&1
    local RC=$?
    set -e
    if [ "$RC" -ne 0 ]; then
        mkdir -p "$TMP_DIR/dl"
        install_trivy "$TMP_DIR/dl" || return 1
    fi

    local VERSION
    VERSION=$(trivy --version | head -n 1)
    if [ "$VERSION" != "Version: ${TRIVY_VERSION}" ]; then
        echo "Expected trivy ${TRIVY_VERSION} but found '$VERSION' ($(command -v trivy))"
        return 1
    fi
}

# Call this to ensure pnpm is available
ensure_pnpm() {
    set +e
    command -v pnpm >/dev/null 2>&1
    local RC=$?
    set -e
    if [ "$RC" -ne 0 ]; then
        install_pnpm
    fi
}

# Install pnpm as a standalone binary in ~/.local/bin (added to PATH by kash),
# so it doesn't depend on the active nvm node version and survives across CI steps.
# The statically linked build works on both glibc (ubuntu, debian) and musl (alpine).
install_pnpm() {
    mkdir -p "$HOME/.local/bin"
    curl -fsSL -o "$HOME/.local/bin/pnpm" "https://github.com/pnpm/pnpm/releases/download/v${PNPM_VERSION}/pnpm-linuxstatic-x64"
    chmod +x "$HOME/.local/bin/pnpm"
}

# Install micromamba in ~/.local/bin
# and enable shell to use it right after installation
install_micromamba() {
    export PREFIX_LOCATION="${PREFIX_LOCATION:-${HOME}/micromamba}"
    # Mandatory for micromamba to work post installation
    export MAMBA_ROOT_PREFIX="$PREFIX_LOCATION"
    export BIN_FOLDER="${BIN_FOLDER:-${HOME}/.local/bin}"
    export INIT_YES="no"
    export CONDA_FORGE_YES="yes"

    curl -Lso /tmp/install_micromamba.sh https://micro.mamba.pm/install.sh
    bash /tmp/install_micromamba.sh < /dev/null

    export MAMBA_EXE="${BIN_FOLDER}/micromamba"
    export PATH="$(dirname "$MAMBA_EXE"):$PATH"
    eval "$("$MAMBA_EXE" shell hook -s bash)"
}

# Install uv
# Expected args:
#  1. a writable folder where to write downloaded files
install_uv() {
    local DL_ROOT=$1
    local DL_PATH="$DL_ROOT/uv"

    mkdir -p "$DL_PATH" && cd "$DL_PATH"
    curl -OLsS https://astral.sh/uv/install.sh
    bash ./install.sh
}

# Install listed requirements
# Usage: install_reqs mongo7 nvm node16 yq
install_reqs() {
    mkdir -p "$TMP_DIR/dl"

    for REQ in "$@"; do
        echo "Installing $REQ ..."
        install_"$REQ" "$TMP_DIR/dl"
    done
}

# Select which node version is active (ie. which one is started when calling node)
use_node() {
    local VERSION=$1

    nvm use "$VERSION"
}

# Select which mongo version is active (ie. which one is started when calling mongod)
use_mongo() {
    local VERSION=$1

    if [ "$CI" = true ]; then
        # CI k-mongo will use whatever binary is in $HOME/.local/bin

        # Binaries
        ln -sf "$HOME/.local/bin/mongo$VERSION/mongod" ~/.local/bin
        # And working dirs
        sudo ln -sf "/var/lib/mongo$VERSION" /var/lib/mongo
        sudo ln -sf "/var/log/mongodb$VERSION" /var/log/mongodb

        echo "Now using mongo $VERSION:"
        "$HOME/.local/bin/mongod" --version
    else
        # Developer's k-mongo will use MONGO_VERSION
        export MONGO_VERSION="$VERSION"
    fi
}

### Utils
###

# Extract a value from a TOML file
# Expected args:
# 1. the toml file
# 2. the field to extract
get_toml_value() {
    local TOML_SRC="$1"
    local TOML_FIELD="$2"

    ensure_yq
    yq --input-format=toml --output-format=yaml ".$TOML_FIELD" "$TOML_SRC"
}

# Extract a value from a JSON file
# Expected args:
# 1. the toml file
# 2. the field to extract
get_json_value() {
    local JSON_SRC="$1"
    local JSON_FIELD="$2"

    ensure_yq
    yq --input-format=yaml --output-format=yaml ".$JSON_FIELD" "$JSON_SRC"
}

# Extract a value from a YAML file
# Expected args:
# 1. the yaml file
# 2. the field to extract
get_yaml_value() {
    local YAML_SRC="$1"
    local YAML_FIELD="$2"
    ensure_yq
    yq --input-format=yaml --output-format=yaml ".$YAML_FIELD" "$YAML_SRC"
}

# Extract version major from a version string.
# Expected args:
# 1. the version string
get_semver_major() {
    local VERSION="$1"
    local VERSION_REGEX="^([0-9]+)(\.[0-9]+)?(\.[0-9]+)?$"
    if [[ "$VERSION" =~ $VERSION_REGEX ]]; then
        printf "%s" "${BASH_REMATCH[1]}"
    fi
}

# Extract version minor from a version string.
# Expected args:
# 1. the version string
get_semver_minor() {
    local VERSION="$1"
    local VERSION_REGEX="^[0-9]+\.([0-9]+)(\.[0-9]+)?$"
    if [[ "$VERSION" =~ $VERSION_REGEX ]]; then
        printf "%s" "${BASH_REMATCH[1]}"
    fi
}

# Extract version minor from a version string.
# Expected args:
# 1. the version string
get_semver_patch() {
    local VERSION="$1"
    local VERSION_REGEX="^[0-9]+\.[0-9]+\.([0-9]+)$"
    if [[ "$VERSION" =~ $VERSION_REGEX ]]; then
        printf "%s" "${BASH_REMATCH[1]}"
    fi
}

# Generates the markdown anchor corresponding to the given title taking
# markdown flavors into account.
# Expected args:
# 1. the section title
# 2. the markdown flavor (github, gitlab, ...)
normalize_markdown_anchor() {
    local SECTION_TITLE="$1"
    local MARKDOWN_FLAVOR="$2"

    case "$MARKDOWN_FLAVOR" in
        github)
            echo "$SECTION_TITLE" | tr '/' '-'
            ;;
        gitlab)
            echo "$SECTION_TITLE" | tr -d '/'
            ;;
        *)
            echo "$SECTION_TITLE"
            ;;
    esac
}

### Git
###

# Returns the current git tag (or empty string if not on a tag)
# Arg1: the repository root
get_git_tag() {
    case "$CI_ID" in
        gitlab)
            echo "${CI_COMMIT_TAG:-}"
            ;;
    #     github)
    #         if [ "$GITHUB_REF_TYPE" = "tag" ]; then
    #            echo "$GITHUB_REF_NAME"
    #         fi
    #         ;;
    #     travis)
    #         echo "${TRAVIS_TAG:-}"
    #         ;;
        *)
            local REPO_ROOT="$1"
            cd "$REPO_ROOT"
            git tag --points-at
            cd ~-
            ;;
    esac
}

# Tells whether a released version is the highest stable version of the
# repository, ie. whether its images should also be tagged 'latest'.
# Released versions are read from the remote git tags (works on shallow
# checkouts). Pre-release versions (eg. 1.2.0-rc.1) are never 'latest'.
# Returns 0 if VERSION is the highest one, 1 otherwise (or if the remote tags
# cannot be listed, so that 'latest' is never moved by mistake).
# Arg1: the repository root
# Arg2: the released version (eg. 1.2.3)
# Arg3: the git tag prefix before the version (eg. 'v' or '@kalisio/krawler@')
is_latest_release() {
    local REPO_ROOT="$1"
    local VERSION="$2"
    local TAG_PREFIX="$3"
    [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    local TAGS
    if ! TAGS=$(git -C "$REPO_ROOT" ls-remote --tags --refs origin 2>/dev/null); then
        echo "-> Warning: unable to list remote tags, 'latest' will not be updated" >&2
        return 1
    fi
    local HIGHEST
    HIGHEST=$( { printf '%s\n' "$TAGS" | sed -n "s|^.*refs/tags/${TAG_PREFIX}||p"; echo "$VERSION"; } \
        | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1)
    [ "$HIGHEST" = "$VERSION" ]
}

# Returns the current git branch (might be empty string if on a tag and repo was checked out with --depth 1)
# Arg1: the repository root
get_git_branch() {
    case "$CI_ID" in
        gitlab)
            if [ -z "${CI_COMMIT_TAG:-}" ]; then
                echo "$CI_COMMIT_REF_NAME"
            fi
            ;;
    #     github)
    #         if [ "$GITHUB_REF_TYPE" = "branch" ]; then
    #            echo "$GITHUB_REF_NAME"
    #         fi
    #         ;;
    #     travis)
    #         if [ -z "$TRAVIS_TAG" ]; then
    #             echo "$TRAVIS_BRANCH"
    #         fi
    #         ;;
        *)
            local REPO_ROOT="$1"
            cd "$REPO_ROOT"
            git branch --show-current
            cd ~-
            ;;
    esac
}

# Returns the current git commit sha, always defined
# Arg1: the repository root
get_git_commit_sha() {
    local REPO_ROOT="$1"
    cd "$REPO_ROOT"
    git rev-parse HEAD

    # case "$CI_ID" in
    #     github)
    #         echo "$GITHUB_SHA"
    #         ;;
    #     gitlab)
    #         echo "$CI_COMMIT_SHA"
    #         ;;
    #     travis)
    #         echo "$TRAVIS_COMMIT"
    #         ;;
    #     *)
    #         git rev-parse HEAD
    #         ;;
    # esac
    cd ~-
}

# Returns the current git commit _short_ sha, always defined
# Arg1: the repository root
get_git_commit_short_sha() {
    local REPO_ROOT="$1"
    cd "$REPO_ROOT"
    git rev-parse --short HEAD
    cd ~-
}

# Returns the list of changed files between two commits
# Arg1: commit to (default to latest known)
# Arg2: commit from (defaults to the one before arg1)
# NOTE: requires git history to work (ie probably not with shallow clone)
# NOTE: needs to be called from inside a git repo
# get_git_changed_files() {
#     local COMMIT0=${1:-HEAD}
#     local COMMIT1=${2:-"$COMMIT0"^}

#     cd "$REPO_ROOT"
#     if [ -z "$CI_ID" ]; then
#         git diff --name-only "$COMMIT0" "$COMMIT1"
#     fi
#     cd ~-
# }

# Returns current commit message
# Arg1: the repository root
get_git_commit_message() {
    local REPO_ROOT="$1"
    cd "$REPO_ROOT"
    git show -s --pretty=%B
    cd ~-
}

# Returns current commit author name
# Arg1: the repository root
get_git_commit_author_name() {
    local REPO_ROOT="$1"
    cd "$REPO_ROOT"
    git show -s --pretty=%an
    cd ~-
}

# Returns current commit author email
# Arg1: the repository root
get_git_commit_author_email() {
    local REPO_ROOT="$1"
    cd "$REPO_ROOT"
    git show -s --pretty=%ae
    cd ~-
}

# Shallow clone a repo (with no history), will also (shallow) clone submodules.
# Expected args:
# 1. the url of the repo to clone
# 2. the directory where to clone the repo
# 3. the ref to clone (branch or tag)
git_shallow_clone() {
    local REPO_URL=$1
    local REPO_DIR=$2
    local REPO_REF=${3:-}

    local GIT_OPS="--depth 1 --recurse-submodules --shallow-submodules"
    if [ -n "$REPO_REF" ]; then
        GIT_OPS="$GIT_OPS --branch $REPO_REF"
    fi

    git clone $GIT_OPS "$REPO_URL" "$REPO_DIR"
}

# Shallow clone a subset of a repo (with no history), will also (shallow) clone submodules.
# Expected args:
# 1. the url of the repo to clone
# 2. the directory where to clone the repo
# 3. the ref to clone (branch or tag)
git_shallow_sparse_clone() {
    local REPO_URL=$1
    local REPO_DIR=$2
    local REPO_REF=${3:-}

    local GIT_OPS="--depth 1 --recurse-submodules --shallow-submodules --filter=blob:none --sparse"
    if [ -n "$REPO_REF" ]; then
        GIT_OPS="$GIT_OPS --branch $REPO_REF"
    fi

    git clone $GIT_OPS "$REPO_URL" "$REPO_DIR"
}

### Github
###

# Creates a GitHub pull request on the given repository.
# Skips silently if an open pull request already exists for the same
# head/base combination (idempotent).
# Requires gh CLI to be authenticated:
#  - CI mode  : set GH_TOKEN environment variable
#  - Dev mode : run 'gh auth login' beforehand
# Expected args:
#  1. full repository name (eg. kalisio/kargo)
#  2. pull request title
#  3. pull request body (supports multiline)
#  4. source branch name
#  5. target branch name (defaults to master)
gh_create_pull_request() {
    local REPO="$1"
    local TITLE="$2"
    local BODY="$3"
    local HEAD="$4"
    local BASE="${5:-master}"
    ensure_gh
    local PR_COUNT
    PR_COUNT=$(gh pr list \
        --repo "$REPO" \
        --head "$HEAD" \
        --base "$BASE" \
        --state open \
        --json number \
        --jq 'length')
    if [ "$PR_COUNT" -gt 0 ]; then
        echo "-> Pull request already open for $HEAD → $BASE on $REPO, skipping"
        return 0
    fi
    gh pr create \
        --repo "$REPO" \
        --title "$TITLE" \
        --body "$BODY" \
        --head "$HEAD" \
        --base "$BASE"
}

# Deploys generated documentation using github pages system.
# Arg1: the repository url
# Arg2: the folder where documentation has been generated
# Arg3: the author name to use when committing the updated documentation.
# Arg4: the author email to use when committing the updated documentation.
# Arg5: the commit message.
# Arg6: the branch where to commit the documentation (defaults to gh-pages)
deploy_gh_pages() {
    local REPO_URL="$1"
    local DOCS_DIR="$2"
    local COMMIT_AUTHOR_NAME="$3"
    local COMMIT_AUTHOR_EMAIL="$4"
    local COMMIT_MESSAGE="$5"
    local DOCS_BRANCH="${6:-gh-pages}"

    local WORK_DIR
    WORK_DIR="$(mktemp -d -p "$TMP_DIR" gh_pages.XXXXXX)"

    # Clone repo to a temp location
    git clone --depth 1 --branch "$DOCS_BRANCH" "$REPO_URL" "$WORK_DIR"
    # Copy built doc
    cp -fR "$DOCS_DIR"/* "$WORK_DIR"
    # Add new doc and commit (add a .nojekyll file to skip Github jekyll processing)
    cd "$WORK_DIR" && touch .nojekyll && git add --all
    # Check whether the doc has changed otherwise commit will raise an error
    # https://github.com/kalisio/kash/issues/8
    if git diff --cached --quiet; then
        echo "No changes to deploy"
        return 0
    fi
    # Commit
    git -c user.name="$COMMIT_AUTHOR_NAME" -c user.email="$COMMIT_AUTHOR_EMAIL" commit --message "$COMMIT_MESSAGE"
    # Push
    git push origin "$DOCS_BRANCH"
}

### Log
###

KASH_TXT_B="\e["
KASH_TXT_E="m"
KASH_TXT_BOLD="${KASH_TXT_B}1${KASH_TXT_E}"
KASH_TXT_RESET="${KASH_TXT_B}0${KASH_TXT_E}"

# Creates a foldable log section in CI systems
# Arg1: the section title
# NOTE: foldable section must be terminated using end_group and the same $TITLE
begin_group() {
    local TITLE="$1"

    if [ "$CI" = true ]; then
        if [ "$CI_ID" = "github" ]; then
            # see https://docs.github.com/en/actions/using-workflows/workflow-commands-for-github-actions#grouping-log-lines
            echo "::group::$TITLE"
        elif [ "$CI_ID" = "gitlab" ]; then
            # see https://docs.gitlab.com/ee/ci/jobs/#custom-collapsible-sections
            local SECTION
            SECTION=$(echo "$TITLE" | tr ' .:-' '_')
            echo -e "section_start:$(date +%s):$SECTION\r\e[0K\e[95m$TITLE\e[0m"
        elif [ "$CI_ID" = "travis" ]; then
            # see
            echo "travis_fold:start:$TITLE"
        fi
    else
        echo -e "${KASH_TXT_BOLD}%< --- $TITLE ------${KASH_TXT_RESET}"
    fi
}

# Terminates a foldable log section in CI systems
# Arg1: the section title
end_group() {
    local TITLE="$1"

    if [ "$CI" = true ]; then
        if [ "$CI_ID" = "github" ]; then
            echo "::endgroup::"
        elif [ "$CI_ID" = "gitlab" ]; then
            local SECTION
            SECTION=$(echo "$TITLE" | tr ' .:-' '_')
            echo -e "section_end:$(date +%s):$SECTION\r\e[0K"
        elif [ "$CI_ID" = "travis" ]; then
            echo "travis_fold:end:$TITLE"
        fi
    else
        echo -e "${KASH_TXT_BOLD}------ $TITLE --- >%${KASH_TXT_RESET}"
    fi
}

### Slack
###

slack_send() {
    local PAYLOAD="$1"
    local URL="$2"

    curl -X POST -H "Content-type: application/json" --data "$PAYLOAD" "$URL"
}

# Push a simple message to a slack channel
# Arg1: the Slack webhook where to push the message
# Arg2: the message (can be markdown formatted)
slack_log() {
    local URL="$1"
    local MSG="$2"

    local PAYLOAD="{ blocks: [ { \"type\": \"section\", \"text\": { \"type\": \"mrkdwn\", \"text\": \"$MSG\" } } ] }"
    slack_send "$PAYLOAD" "$URL"
}

# Push a colored message to a slack channel
# Arg1: the Slack webhook where to push the message
# Arg2: the message (can be markdown formatted)
# Arg3: the color to use (as and hex value)
slack_color_log() {
    local URL="$1"
    local MSG="$2"
    local COLOR="$3"

    local PAYLOAD="{ attachments: [ { \"color\": \"$COLOR\", blocks: [ { \"type\": \"section\", \"text\": { \"type\": \"mrkdwn\", \"text\": \"$MSG\" } } ] } ] }"
    slack_send "$PAYLOAD" "$URL"
}

# Report ci job result to slack channel
# Expected usage is to do the following:
# trap 'slack_ci_report "$ROOT_DIR" "CI step name" "$?" "$SLACK_WEBHOOK_APPS"' EXIT
# Exit code 0 = success, anything else is failure
# Arg1: the repository root
# Arg2: the exit code of the ci job
# Arg3: the slack webhook where to push report
slack_ci_report() {
    local REPO_DIR="$1"
    local CI_STEP_NAME="$2"
    local RET_CODE="$3"
    local SLACK_WEBHOOK="$4"

    local STATUS="success"
    local COLOR="#2eb886"
    if [ "$RET_CODE" != "0" ]; then STATUS="failed"; COLOR="#a30200"; fi

    local MESSAGE
    case "$CI_ID" in
        github)
            MESSAGE=$(printf "*%s*: %s %s *@%s* (%s, <%s|repo>, <%s|commit>, <%s|run>)" \
                "$GITHUB_REPOSITORY" \
                "$CI_STEP_NAME" \
                "$STATUS" \
                "$GITHUB_REF_NAME" \
                "$GITHUB_ACTOR" \
                "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" \
                "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/commit/$GITHUB_SHA" \
                "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID")
            ;;
        *)
            ;;
    esac

    slack_color_log "$SLACK_WEBHOOK" "$MESSAGE" "$COLOR"
}

# Report e2e test result to slack channel
# Arg1: the app name
# Arg2: the exit code of the tests
# Arg3: the slack webhook where to push report
# Arg4: link to chrome logs
# Arg5: link to screenshots
slack_e2e_report() {
    local APP="$1"
    local RET_CODE="$2"
    local SLACK_WEBHOOK="$3"
    local CHROME_LOGS_LINK="$4"
    local SCREEN_LINK="$5"

    local STATUS="success"
    local COLOR="#2eb886"
    if [ "$RET_CODE" != "0" ]; then STATUS="failed"; COLOR="#a30200"; fi

    local MESSAGE
    MESSAGE=$(printf "*%s*: run_e2e_tests %s" \
        "$APP" \
        "$STATUS")
    if [ -n "$CHROME_LOGS_LINK" ] && [ -n "$SCREEN_LINK" ]; then
        MESSAGE+=" (<${CHROME_LOGS_LINK}|chrome logs> | <${SCREEN_LINK}|screenshots>)"
    elif [ -n "$CHROME_LOGS_LINK" ]; then
        MESSAGE+=" (<${CHROME_LOGS_LINK}|chrome logs>"
    elif [ -n "$SCREEN_LINK" ]; then
        MESSAGE+=" (<${SCREEN_LINK}|screenshots>)"
    fi

    slack_color_log "$SLACK_WEBHOOK" "$MESSAGE" "$COLOR"
}

### Trivy
###

# Scan a folder with trivy (vulnerabilities, secrets and misconfigurations) and write the full report as json.
# The scan never fails because of findings: use trivy_report to fail on a severity threshold.
# Expected args:
#  1. the folder to scan
#  2. the json report file to write
#  3+. optional extra trivy arguments (eg. --skip-dirs node_modules --ignorefile .trivyignore.yaml)
trivy_scan_fs() {
    local SRC_DIR="$1"
    local REPORT_FILE="$2"
    shift 2

    ensure_trivy || return 1
    trivy fs --scanners vuln,secret,misconfig --format json --output "$REPORT_FILE" --exit-code 0 "$@" "$SRC_DIR"
}

# Scan a container image with trivy (vulnerabilities and secrets) and write the full report as json.
# The image is looked up locally first (docker daemon), then in its remote registry.
# The scan never fails because of findings: use trivy_report to fail on a severity threshold.
# Expected args:
#  1. the image to scan (eg. kalisio/kapture:dev-node24-bookworm)
#  2. the json report file to write
#  3+. optional extra trivy arguments (eg. --ignore-unfixed)
trivy_scan_image() {
    local IMAGE="$1"
    local REPORT_FILE="$2"
    shift 2

    ensure_trivy || return 1
    trivy image --scanners vuln,secret --format json --output "$REPORT_FILE" --exit-code 0 "$@" "$IMAGE"
}

# Generate an html report from a trivy json report, then either print the blocking issues in the logs
# and fail if issues of the given severities are found, or only print the number of issues by severity.
# The default html template (templates/trivy-html.tpl) sorts issues by severity, CRITICAL first,
# and also lists secrets, which trivy's own html template does not.
# Expected args:
#  1. the trivy json report
#  2. the html report file to write
#  3. the severities that make the function fail (eg. CRITICAL,HIGH), empty to never fail
#  4. optional html template (defaults to kash templates/trivy-html.tpl)
trivy_report() {
    local REPORT_FILE="$1"
    local HTML_FILE="$2"
    local FAIL_SEVERITIES="$3"
    local TEMPLATE="${4:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/templates/trivy-html.tpl}"

    ensure_trivy || return 1
    trivy convert --format template --template "@$TEMPLATE" --output "$HTML_FILE" "$REPORT_FILE"

    if [ -n "$FAIL_SEVERITIES" ]; then
        # Only print the blocking issues, the html report has them all
        trivy convert --format table --scanners vuln,secret,misconfig --severity "$FAIL_SEVERITIES" --exit-code 1 "$REPORT_FILE"
    else
        # Report only: a full table can be thousands of lines long (eg. for an image), the html report has them all
        echo "-> $(trivy_summary "$REPORT_FILE")"
    fi
}

# Convert a trivy json report to SARIF, eg. to upload it to Github code scanning (Security tab).
# The report gets the given category: Github requires a distinct one for each report of the same tool.
# Locations are made relative to the scanned folder, which should be the repository root for a fs scan.
# Expected args:
#  1. the trivy json report
#  2. the sarif file to write
#  3. the category of the results (eg. trivy-fs, trivy-image-kapture)
#  4. optional severities to include (defaults to CRITICAL,HIGH: code scanning alerts are meant to be acted upon)
trivy_sarif_report() {
    local REPORT_FILE="$1"
    local SARIF_FILE="$2"
    local CATEGORY="$3"
    local SEVERITIES="${4:-CRITICAL,HIGH}"

    ensure_trivy || return 1
    ensure_yq
    trivy convert --format sarif --severity "$SEVERITIES" --output "$SARIF_FILE" "$REPORT_FILE"
    # trivy convert sets the base of the paths to the json report location, drop it to keep the paths
    # relative to the repository root. The category goes in automationDetails.id as '<category>/'.
    yq -i -p json -o json "del(.runs[].originalUriBaseIds) | del(.runs[].results[].locations[].physicalLocation.artifactLocation.uriBaseId) | .runs[].automationDetails.id = \"$CATEGORY/\"" "$SARIF_FILE"
}

# Print the number of issues by severity found in a trivy json report
# (eg. CRITICAL: 13, HIGH: 97, MEDIUM: 130, LOW: 25, UNKNOWN: 0), to be used in a slack message for instance.
# NOTE: a vulnerability is counted once for each package it affects
# Expected args:
#  1. the trivy json report
trivy_summary() {
    local REPORT_FILE="$1"

    ensure_yq
    local SUMMARY=""
    local SEVERITY
    local COUNT
    for SEVERITY in CRITICAL HIGH MEDIUM LOW UNKNOWN; do
        COUNT=$(yq -p json -o yaml "[.Results[] | (.Vulnerabilities, .Misconfigurations, .Secrets) | .[]? | select(.Severity == \"$SEVERITY\")] | length" "$REPORT_FILE")
        SUMMARY+="${SUMMARY:+, }$SEVERITY: $COUNT"
    done
    echo "$SUMMARY"
}

# Report a trivy scan result to a slack channel: repository, branch, number of issues by severity,
# and links to the CI run and to the reports.
# Expected args:
#  1. the slack webhook where to push the report
#  2. the trivy json report (can be missing if the scan did not run)
#  3. the exit code of the scan (0 = success, anything else is failure)
#  4. optional link to the reports (eg. the CI artifact url)
#  5. optional title of the scan, to tell several reports apart (defaults to 'Trivy scan')
slack_trivy_report() {
    local SLACK_WEBHOOK="$1"
    local REPORT_FILE="$2"
    local RET_CODE="$3"
    local REPORTS_URL="${4:-}"
    local TITLE="${5:-Trivy scan}"

    local STATUS="success"
    local COLOR="#2eb886"
    if [ "$RET_CODE" != "0" ]; then STATUS="failed"; COLOR="#a30200"; fi

    local REPOSITORY
    local REF
    local RUN_URL
    case "$CI_ID" in
        github)
            REPOSITORY="$GITHUB_REPOSITORY"
            REF="$GITHUB_REF_NAME"
            RUN_URL="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
            ;;
        gitlab)
            REPOSITORY="$CI_PROJECT_PATH"
            REF="$CI_COMMIT_REF_NAME"
            RUN_URL="$CI_PIPELINE_URL"
            ;;
        *)
            echo "slack_trivy_report only works on CI (github or gitlab)"
            return 0
            ;;
    esac

    local MESSAGE="*$REPOSITORY*: $TITLE $STATUS *@$REF*"
    if [ -f "$REPORT_FILE" ]; then
        MESSAGE+=" ($(trivy_summary "$REPORT_FILE"))"
    fi
    MESSAGE+=" (<$RUN_URL|run>"
    if [ -n "$REPORTS_URL" ]; then
        MESSAGE+=", <$REPORTS_URL|reports>"
    fi
    MESSAGE+=")"

    slack_color_log "$SLACK_WEBHOOK" "$MESSAGE" "$COLOR"
}
#
### Centralized trap management
#
# Register a function to be called on script exit (EXIT, INT, TERM).
# Multiple functions can be registered, they will all be called in order.
# The original script exit code is preserved in KASH_EXIT_CODE so that
# registered functions can use it (instead of $? which gets overwritten
# by each function execution).
#
# Usage:
#   my_cleanup() {
#       echo "Script exited with code $KASH_EXIT_CODE"
#   }
#   add_function_to_trap my_cleanup

KASH_TRAP_FUNCTIONS=()
KASH_EXIT_CODE=0

add_function_to_trap() {
    KASH_TRAP_FUNCTIONS+=("$1")

    # Install the trap on first registration
    if [ ${#KASH_TRAP_FUNCTIONS[@]} -eq 1 ]; then
        trap _kash_run_trap_functions EXIT
        trap '_kash_run_trap_functions; trap - INT; kill -INT $$' INT
        trap '_kash_run_trap_functions; trap - TERM; kill -TERM $$' TERM
    fi
}

_kash_run_trap_functions() {
    KASH_EXIT_CODE=$?    # Capture immediately, before anything else can change it
    local fn
    for fn in "${KASH_TRAP_FUNCTIONS[@]}"; do
        "$fn" || true
    done
}

### SOPS
###

# Generates the decrypted filename for the given encrypted file
# Arg1: the encrypted filename
# NOTE: decrypted file will be XXXXX.dec.ext
enc2dec() {
    local ENC="$1"
    local BASENAME
    BASENAME="$(basename "$ENC")"
    local FILENAME="${BASENAME%%.*}"
    local EXTENSION="${BASENAME##*.}"
    local DEC
    DEC="$(dirname "$ENC")/${FILENAME}.dec.${EXTENSION}"
    echo "$DEC"
}

# Generates the encrypted filename for the given decrypted file
# Arg1: the decrypted filename
# NOTE: decrypted file will be XXXXX.dec.ext
dec2enc() {
    local DEC="$1"
    local BASENAME
    BASENAME="$(basename "$DEC")"
    local FILENAME="${BASENAME%%.*}"
    local EXTENSION="${BASENAME##*.}"
    local ENC
    ENC="$(dirname "$DEC")/${FILENAME}.enc.${EXTENSION}"
    echo "$ENC"
}



### Secure SOPS decryption
###

# Internal SOPS init: create the registry and register cleanup
_sops_init() {
    local TMP_DIR="/tmp"
    [ -d /dev/shm ] && [ -w /dev/shm ] && TMP_DIR="/dev/shm"

    SOPS_REGISTRY=$(mktemp -p "$TMP_DIR" ".sops-registry-XXXXXX")
    chmod 600 "$SOPS_REGISTRY"
    export SOPS_REGISTRY

    add_function_to_trap _sops_cleanup
}

# Ensure SOPS cleanup mechanism is ready (idempotent)
ensure_sops_init() {
    if [ -z "${SOPS_REGISTRY:-}" ]; then
        _sops_init
    fi
}

# Register a file in the persistent registry.
_sops_register() {
    echo "$1" >> "$SOPS_REGISTRY"
}

# Destroy every registered file then the registry itself.
_sops_cleanup() {
    [ -z "${SOPS_REGISTRY:-}" ] && return 0
    [ -f "$SOPS_REGISTRY" ] || return 0

    local f
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        if [ -e "$f" ]; then
            shred -u "$f" 2>/dev/null || rm -f "$f"
        fi
    done < "$SOPS_REGISTRY"

    shred -u "$SOPS_REGISTRY" 2>/dev/null || rm -f "$SOPS_REGISTRY"
    unset SOPS_REGISTRY
}

# Ensure the AGE key is available
_sops_ensure_key() {
    if [ -z "${SOPS_AGE_KEY-}" ] && [ -z "${SOPS_AGE_KEY_FILE-}" ]; then
        export SOPS_AGE_KEY_FILE="${DEVELOPMENT_DIR:-}/age/keys.txt"
    fi
    if [ -n "${SOPS_AGE_KEY_FILE-}" ] && [ ! -f "$SOPS_AGE_KEY_FILE" ]; then
        echo "-> Error: SOPS_AGE_KEY_FILE missing: $SOPS_AGE_KEY_FILE" >&2
        return 1
    fi
}

# Check that a name is a valid bash variable identifier
_sops_valid_var_name() {
    [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]
}

# Return a RAM location (/dev/shm) or /tmp as fallback
_sops_tmpdir() {
    if [ -d /dev/shm ] && [ -w /dev/shm ]; then
        echo "/dev/shm"
    else
        echo "/tmp"
    fi
}

# Load environment variables from N encrypted env files.
# No file is ever written to disk.
# Usage: load_env_files file1.enc.env file2.enc.env
load_env_files() {
    _sops_ensure_key || return 1

    local ENC DECRYPTED SOPS_ERR
    for ENC in "$@"; do
        [ -f "$ENC" ] || continue

        SOPS_ERR=$(mktemp)
        if ! DECRYPTED=$(sops --decrypt "$ENC" 2>"$SOPS_ERR"); then
            echo "-> Error: failed to decrypt $ENC" >&2
            cat "$SOPS_ERR" >&2
            rm -f "$SOPS_ERR"
            return 1
        fi
        rm -f "$SOPS_ERR"

        set -a
        eval "$DECRYPTED"
        local RC=$?
        set +a
        unset DECRYPTED

        if [ $RC -ne 0 ]; then
            echo "-> Error: invalid env format in $ENC" >&2
            return $RC
        fi
    done
}

#
# Decrypt a file directly to stdout, for piping to a command that accepts
# the secret via stdin (e.g. docker login --password-stdin).
#
# Usage:
#   decrypt_stdout password.enc.value | docker login --password-stdin
#
decrypt_stdout() {
    _sops_ensure_key || return 1


    local ENC="$1"

    if [ ! -f "$ENC" ]; then
        echo "-> Error: $ENC not found" >&2
        return 1
    fi

    local SOPS_ERR
    SOPS_ERR=$(mktemp)
    if ! sops --decrypt "$ENC" 2>"$SOPS_ERR"; then
        echo "-> Error: failed to decrypt $ENC" >&2
        cat "$SOPS_ERR" >&2
        rm -f "$SOPS_ERR"
        return 1
    fi
    rm -f "$SOPS_ERR"
}
# Decrypt a file to RAM or to a precise path.
# Returns the path of the decrypted file on stdout.
# Triggers ensure_sops_init automatically.
#
# Usage:

#   # RAM mode (path doesn't matter)
#   KUBE=$(decrypt_file kubeconfig.enc.yaml)
#   kubectl --kubeconfig "$KUBE" ...
#
#   # Precise path mode (Helm, helmfile, rclone)
#   decrypt_file rclone.enc.conf "$NAMESPACE_DIR/rclone.dec.conf"
decrypt_file() {
    _sops_ensure_key || return 1
    ensure_sops_init

    local ENC="$1"
    local OUT="${2:-}"

    if [ ! -f "$ENC" ]; then
        echo "-> Error: $ENC not found" >&2
        return 1
    fi

    if [ -z "$OUT" ]; then
        OUT=$(mktemp -p "$(_sops_tmpdir)" "decrypted.XXXXXX")
    else
        local PARENT
        PARENT=$(dirname "$OUT")
        [ -d "$PARENT" ] || mkdir -p "$PARENT"
    fi

    local SOPS_ERR
    SOPS_ERR=$(mktemp)
    if ! sops --decrypt --output "$OUT" "$ENC" 2>"$SOPS_ERR"; then
        echo "-> Error: failed to decrypt $ENC" >&2
        cat "$SOPS_ERR" >&2
        rm -f "$SOPS_ERR" "$OUT" 2>/dev/null
        return 1
    fi
    rm -f "$SOPS_ERR"

    chmod 600 "$OUT"
    _sops_register "$OUT"
    echo "$OUT"
}



### Kalisio
###

# Returns the kalisio flavor based on the git ref (tag or branch name).
# Known flavors are 'dev', 'test' and 'prod'.
# Expected args:
# 1. the git ref name
get_flavor_from_git_ref() {
    local GIT_REF=$1

    case "$GIT_REF" in
        # Will match anything beginning with 'prod-'
        prod-*)
            printf "prod"
            ;;
        # Will match single 'test' or anything beginning with 'test-'
        test | test-*)
            printf "test"
            ;;
        # Anything else is 'dev' flavor
        *)
            printf "dev"
            ;;
    esac
}

# Returns the kalisio version based on the git ref (tag or branch name).
# Version may be MAJOR.MINOR (eg. with 'test' flavors) or MAJOR.MINOR.PATCH (eg. with 'prod' flavors)
# Expected args:
# 1. the git ref name
get_version_from_git_ref() {
    local GIT_REF=$1

    local VERSION_REGEX="-v([0-9]+\.[0-9]+(\.[0-9]+)?)"
    if [[ "$GIT_REF" =~ $VERSION_REGEX ]]; then
        printf "%s" "${BASH_REMATCH[1]}"
    fi
}

# Returns the kalisio custom field based on the git ref (tag or branch name).
# Expected args:
# 1. the git ref name
get_custom_from_git_ref() {
    local GIT_REF=$1

    local CUSTOM_REGEX="(^|-)([a-zA-Z0-9_]+)$"
    if [[ "$GIT_REF" =~ $CUSTOM_REGEX ]]; then
        if [[ "${BASH_REMATCH[1]}" == "" ]]; then
            # If first capture group is empty => that's probably a 'dev' flavor.
            # The branch name = the custom field (except for master and main)
            #
            case "${BASH_REMATCH[2]}" in
                # Also exclude 'test' as it's a valid branch name for test flavor
                master | main | test)
                    ;;
                *)
                    printf "%s" "${BASH_REMATCH[2]}"
                    ;;
            esac
        else
            # Otherwise, that's probably a test or prod flavor,
            printf "%s" "${BASH_REMATCH[2]}"
        fi
    fi
}

# Returns the kalisio flavor (prod, test, dev) according to current branch/tag name
# Expected args:
# 1. the repository root folder
get_flavor_from_git() {
    local REPO_DIR=$1

    local GIT_TAG
    GIT_TAG=$(get_git_tag "$REPO_DIR")
    local GIT_BRANCH
    GIT_BRANCH=$(get_git_branch "$REPO_DIR")
    local GIT_REF="${GIT_TAG:-$GIT_BRANCH}"

    get_flavor_from_git_ref "$GIT_REF"
}

# Returns the git ref that produced the given container tag.
# Eg.
#   - container tag is 2.2.0-test => git ref = test-v2.2
#   - container tag is 2.2.2-prod => git ref = prod-v2.2.2
#   - container tag is 2.2.2-dev => git ref = master
# Expected args:
# 1. the container tag
get_git_ref_from_container_tag() {
    local CONTAINER_TAG=$1
    local CONTAINER_TAG_REGEX="^([0-9]+\.[0-9]+\.[0-9]+)-(.*)$"
    if [[ "$CONTAINER_TAG" =~ $CONTAINER_TAG_REGEX ]]; then
        if [ "${BASH_REMATCH[2]}" = "prod" ]; then
            # Prod container => tag is prod-v1.2.3
            printf "%s-v%s" "${BASH_REMATCH[2]}" "${BASH_REMATCH[1]}"
        elif [ "${BASH_REMATCH[2]}" = "test" ]; then
            # Test container => branch is test-v1.2 (or just test)
            printf "%s-v%s" "${BASH_REMATCH[2]}" "${BASH_REMATCH[1]%.*}"
        else
            # Dev container => branch is master
            printf "master"
        fi
    fi

    # Also possible to find just 'test' or 'dev' as container tags
    if [ "$CONTAINER_TAG" = "test" ]; then
        printf "test"
    elif [ "$CONTAINER_TAG" = "dev" ]; then
        printf "master"
    fi
}

# Returns the kli file to use based on flavor, version etc ...
# Expected args:
# 1. the base directory where to find kli files
# 2. the app name
# 3. the app source directory
# 4. a git ref to override the git ref found in the app source directory
get_kli_file() {
    local KLI_BASE="$1"
    local KLI_NAME="$2"
    local REPO_DIR="$3"
    local OVERRIDE_GIT_REF="${4:-}"

    local GIT_REF="$OVERRIDE_GIT_REF"
    if [[ "$GIT_REF" = "" ]]; then
        local GIT_TAG
        local GIT_BRANCH
        GIT_TAG=$(get_git_tag "$REPO_DIR")
        GIT_BRANCH=$(get_git_branch "$REPO_DIR")
        GIT_REF="${GIT_TAG:-$GIT_BRANCH}"
    fi

    local APP_FLAVOR
    local APP_VERSION
    local APP_CUSTOM
    APP_FLAVOR=$(get_flavor_from_git_ref "$GIT_REF")
    APP_VERSION=$(get_version_from_git_ref "$GIT_REF")
    APP_CUSTOM=$(get_custom_from_git_ref "$GIT_REF")

    local KLI_FILE="$KLI_NAME"
    [[ "$APP_VERSION" != "" ]] && KLI_FILE="$KLI_FILE-$APP_VERSION"
    [[ "$APP_CUSTOM" != "" ]] && KLI_FILE="$KLI_FILE-$APP_CUSTOM"

    printf "%s/%s/%s/%s.js" "$KLI_BASE" "$KLI_NAME" "$APP_FLAVOR" "$KLI_FILE"
}

# Runs kli in a separate folder.
# Expected args:
# 1. the folder where to install everything
# 2. the node version to use (16, 18 ...)
# 3. the kli file to use
# 4. 'klifull' to install and link using kli, anything else will only clone
# NOTE: you should probably 'undef' environment variables before calling this
# like KALISIO_DEVELOPMENT_DIR ...
run_kli() {
    local WORK_DIR="$1"
    local NODE_VERSION="$2"
    local KLI_FILE="$3"
    local KLI_RUN="${4:-klifull}"

    # Clone kli in venv if not there
    if [ ! -d "$WORK_DIR/kli" ]; then
        git_shallow_clone "https://github.com/kalisio/kli.git" "$WORK_DIR/kli"
        cd "$WORK_DIR/kli" && nvm exec "$NODE_VERSION" yarn install && cd ~-
    fi

    cd "$WORK_DIR"
    nvm exec "$NODE_VERSION" node "$WORK_DIR/kli/index.js" "$KLI_FILE" --clone --shallow-clone --fail-on-error
    if [ "$KLI_RUN" = klifull ]; then
        # Installation relies on the KLI configuration file and depends on the package manager.
        # With pnpm, KLI generates a `.pnpmfile.cjs` hook to handle linking automatically during installation.
        # With Yarn, linking is performed in a separate step after installation.
        nvm exec "$NODE_VERSION" node "$WORK_DIR/kli/index.js" "$KLI_FILE" --install --fail-on-error
        # The following link command will be ignore on PNPM
        nvm exec "$NODE_VERSION" node "$WORK_DIR/kli/index.js" "$KLI_FILE" --link --link-folder "$WORK_DIR/yarn-links" --fail-on-error
    fi
    cd ~-
}

# Runs Kalisio's meta kli
# Expected args:
# 1. the folder where to install everything
# 2. the node version to use (24, 26, ...)
# 3. the kli file to use
# 4. 'klifull' to install dependencies using kli, anything else will only clone
# NOTE: the function will use the global KALISIO_META_CLI_GIT_URL environment variable
# to fetch the meta-ekosystem repository. If not provided, it concatenates KALISIO_GITHUB_URL
# with 'kalisio/meta-ekosystem' to generate the url.
# KALISIO_META_CLI_GIT_REF can be used to specify a tag, branch or commit.
run_meta_kli() {
    local WORK_DIR="$1"
    local NODE_VERSION="$2"
    local KLI_FILE="$3"
    local KLI_RUN="${4:-klifull}"

    if [[ ! -d "$WORK_DIR/meta-ekosystem" ]]; then
        local REPO_URL="${KALISIO_META_CLI_GIT_URL:-${KALISIO_GITHUB_URL:-}/kalisio/meta-ekosystem.git}"
        local REPO_DIR="${WORK_DIR}/meta-ekosystem"
        local REPO_REF="${KALISIO_META_CLI_GIT_REF:-}"

        # We only need packages/meta-cli subfolder, so we do a sparse checkout
        git_shallow_sparse_clone "$REPO_URL" "$REPO_DIR" "$REPO_REF"
        cd "$REPO_DIR"
        git sparse-checkout set scripts packages/meta-cli
        nvm exec "$NODE_VERSION" pnpm install
        cd ~-
    fi

    local KLI_OPTS="--clone"
    [[ "$KLI_RUN" = klifull ]] && KLI_OPTS="$KLI_OPTS --install"
    cd "$WORK_DIR" && nvm exec "$NODE_VERSION" node "$WORK_DIR/meta-ekosystem/packages/meta-cli/bin/kli.js" "$KLI_FILE" $KLI_OPTS
}

# Setup the workspace for a 'simple' project.
# A 'simple' project has no kli file, but require a 'development' repo.
# It can also depend on other repo but they must be specified as additional args
# Expected args:
# 1. the workspace directory
# 2. the url of the 'development' repository
# ... additional repo url to pull. Those additional repository will be cloned in the
# workspace directory, using the basename of the repo url as repo directory.
setup_workspace() {
    local WORKSPACE_DIR="$1"
    local DEVELOPMENT_REPO_URL="$2"

    # Clone development repo
    git_shallow_clone "$DEVELOPMENT_REPO_URL" "$WORKSPACE_DIR/development"

    shift 2
    # And then additional dependencies
    for DEPENDENCY_URL in "$@"; do
        git_shallow_clone "$DEPENDENCY_URL" "$WORKSPACE_DIR/$(basename "$DEPENDENCY_URL" .git)"
    done
}

# Setup a suitable workspace for the given app.
# Expected args:
# 1. the app repository dir
# 2. the workspace dir
# 3. the url to use to clone the corresponding 'development' repository
# 4. the node version to use to setup the workspace (matter because we run kli using this node version)
# 5. the directory in which we'll find kli files relative to the 'development' repository root directory
# 6. the kind of kli we want to run (nokli, kli or klifull => cf. run_kli())
# 7. (only in dev mode) the ref (ie. tag or branch) to checkout in the workspace
setup_app_workspace() {
    ensure_yq

    local REPO_DIR="$1"
    local WORKSPACE_DIR="$2"
    local DEVELOPMENT_REPO_URL="$3"
    local NODE_VER="$4"
    local KLI_BASE="$5"
    local KLI_RUN="${6:-klifull}"

    # clone development in $WORKSPACE_DIR
    local DEVELOPMENT_DIR="$WORKSPACE_DIR/development"
    git_shallow_clone "$DEVELOPMENT_REPO_URL" "$DEVELOPMENT_DIR"

    # NOTE: we don't reuse init_app_infos here since init_app_infos
    # fetch app version from package.json (it requires a cloned repo)
    # Here we might be setting up workspace for a specific
    # branch / tag that's not currently checked out.

    # fetch app name and ref (tag or branch) required
    local APP_NAME
    APP_NAME=$(yq --output-format=yaml '.name' "$REPO_DIR/package.json")
    local GIT_REF=""
    if [ "$CI" = true ]; then
        # fetch ref using git on local repo
        GIT_REF=$(get_git_tag "$REPO_DIR")
        if [ -z "$GIT_REF" ]; then
            GIT_REF=$(get_git_branch "$REPO_DIR")
        fi
    else
        # fetch ref from argument
        GIT_REF="$7"
    fi

    local APP_FLAVOR
    APP_FLAVOR=$(get_flavor_from_git_ref "$GIT_REF")
    local APP_VERSION
    APP_VERSION=$(get_version_from_git_ref "$GIT_REF")
    local APP_CUSTOM
    APP_CUSTOM=$(get_custom_from_git_ref "$GIT_REF")

    # determine associated kli file
    local KLI_FILE="$DEVELOPMENT_DIR"
    [[ "$KLI_BASE" != "" ]] && KLI_FILE="$KLI_FILE/$KLI_BASE"
    KLI_FILE="$KLI_FILE/$APP_NAME/$APP_FLAVOR/$APP_NAME"
    [[ "$APP_VERSION" != "" ]] && KLI_FILE="$KLI_FILE-$APP_VERSION"
    [[ "$APP_CUSTOM" != "" ]] && KLI_FILE="$KLI_FILE-$APP_CUSTOM"
    KLI_FILE="$KLI_FILE.js"

    # run kli !
    if [ "$KLI_RUN" = kli ] || [ "$KLI_RUN" = klifull ]; then
        echo "About to populate workspace using $KLI_FILE ..."
        # if [ "$CI" != true ]; then
        #     unset KALISIO_DEVELOPMENT_DIR
        # fi
        run_kli "$WORKSPACE_DIR" "$NODE_VER" "$KLI_FILE" "$KLI_RUN"
    fi
}

# Gather information about an app
# Defines APP_INFOS variable as an array. This array contains the app name, the app version,
# the flavor based on the git tag and branch ...
# Arg1: the repository root
# Arg2: the folder where to search for kli files
# NOTE: the results should be extracted using get_app_xxx functions below.
init_app_infos() {
    ensure_yq

    local REPO_ROOT="$1"
    local KLI_BASE="$2"

    local APP_NAME
    APP_NAME=$(yq --output-format=yaml '.name' "$REPO_ROOT/package.json")
    local APP_VERSION
    APP_VERSION=$(yq --output-format=yaml '.version' "$REPO_ROOT/package.json")
    local APP_VERSION_MAJOR
    local APP_VERSION_MINOR
    APP_VERSION_MAJOR=$(get_semver_major "$APP_VERSION")
    APP_VERSION_MINOR=$(get_semver_minor "$APP_VERSION")

    local GIT_TAG
    GIT_TAG=$(get_git_tag "$REPO_ROOT")
    local GIT_BRANCH
    GIT_BRANCH=$(get_git_branch "$REPO_ROOT")
    local GIT_REF="${GIT_TAG:-$GIT_BRANCH}"

    local APP_FLAVOR
    APP_FLAVOR=$(get_flavor_from_git_ref "$GIT_REF")
    local APP_CUSTOM
    APP_CUSTOM=$(get_custom_from_git_ref "$GIT_REF")

    local KLI_FILE="$KLI_BASE/$APP_NAME/$APP_FLAVOR/$APP_NAME"
    case "$APP_FLAVOR" in
        prod)
            KLI_FILE="$KLI_FILE-$APP_VERSION"
            ;;
        test)
            KLI_FILE="$KLI_FILE-$APP_VERSION_MAJOR.$APP_VERSION_MINOR"
            ;;
        *)
            ;;
    esac
    [[ "$APP_CUSTOM" != "" ]] && KLI_FILE="$KLI_FILE-$APP_CUSTOM"
    KLI_FILE="$KLI_FILE.js"

    APP_INFOS=("$APP_NAME" "$APP_VERSION" "$APP_FLAVOR" "$APP_CUSTOM" "$GIT_TAG" "$GIT_BRANCH" "$KLI_FILE")
}

# Extract app name from app infos
# NOTE: requires a call to init_app_infos first
get_app_name() {
    echo "${APP_INFOS[0]}"
}

# Extract app version from app infos
# NOTE: requires a call to init_app_infos first
get_app_version() {
    echo "${APP_INFOS[1]}"
}

# Extract app flavor from app infos
# NOTE: requires a call to init_app_infos first
get_app_flavor() {
    echo "${APP_INFOS[2]}"
}

# Extract app flavor from app infos
# NOTE: requires a call to init_app_infos first
get_app_custom() {
    echo "${APP_INFOS[3]}"
}

# Extract app tag from app infos
# NOTE: requires a call to init_app_infos first
get_app_tag() {
    echo "${APP_INFOS[4]}"
}

# Extract app branch from app infos
# NOTE: requires a call to init_app_infos first
get_app_branch() {
    echo "${APP_INFOS[5]}"
}

# Extract app kli file from app infos
# NOTE: requires a call to init_app_infos first
get_app_kli_file() {
    echo "${APP_INFOS[6]}"
}

# Run backend tests for the given app.
# Expected arguments:
# 1. the app repository directory
# 2. the directory in which we'll find kli files relative to the 'development' repository root directory
# 3. whether to run SonarQube analysis and publish code quality & coverage results (boolean)
# 4. the node version to use (16, 18, ...)
# 5. the mongo version to use (5, 6, ...). Mongo will not be started if not provided
run_app_tests() {
    local REPO_DIR="$1"
    local KLI_BASE="$2"
    local RUN_SONAR="$3"
    local NODE_VER="$4"
    local MONGO_VER="$5"
    local WORKSPACE_DIR
    WORKSPACE_DIR="$(dirname "$REPO_DIR")"

    init_app_infos "$REPO_DIR" "$WORKSPACE_DIR/development/$KLI_BASE"

    local APP
    APP=$(get_app_name)
    local VERSION
    VERSION=$(get_app_version)
    local FLAVOR
    FLAVOR=$(get_app_flavor)

    local PM
    PM=$(get_node_package_manager "$REPO_DIR")
    if [ "$PM" = pnpm ]; then
        ensure_pnpm
    fi

    echo "About to run tests for $APP v$VERSION-$FLAVOR using $PM ..."

    ## Lint whole project
    ##

    cd "$REPO_DIR"
    "$PM" run lint
    cd ~-

    ## Start mongo
    ##

    if [ -n "$MONGO_VER" ]; then
        begin_group "Starting mongo $MONGO_VER ..."

        use_mongo "$MONGO_VER"
        k-mongo

        end_group "Starting mongo $MONGO_VER ..."
    fi

    ## Run tests
    ##

    cd "$REPO_DIR/api"

    use_node "$NODE_VER"
    "$PM" run test

    ## Run SonarQube analysis and publish code quality & coverage reports
    ##

    if [ "$RUN_SONAR" = true ]; then
        cd "$ROOT_DIR" && sonar-scanner
    fi

    cd ~-
}

# Setup the workspace for a lib project.
# A lib project has no kli file, but require a 'development' repo.
# It can also depend on other repo but they must be specified as additional args
# Expected args:
# 1. the workspace directory
# 2. the url of the 'development' repository
# ... additional repo url to pull. Those additional repository will be cloned in the
# workspace directory, using the basename of the repo url as repo directory.
setup_lib_workspace() {
    setup_workspace $@
}

# Gather information about a library
# Defines LIB_INFOS variable as an array. This array contains the lib name & the lib version
# Arg1: the repository root
# NOTE: the results should be extracted using get_lib_xxx functions below.
init_lib_infos() {
    ensure_yq

    local REPO_ROOT="$1"
    local LIB_NAME
    LIB_NAME=$(yq --output-format=yaml '.name' "$REPO_ROOT/package.json")
    local LIB_VERSION
    LIB_VERSION=$(yq --output-format=yaml '.version' "$REPO_ROOT/package.json")

    local GIT_TAG
    GIT_TAG=$(get_git_tag "$REPO_ROOT")
    local GIT_BRANCH
    GIT_BRANCH=$(get_git_branch "$REPO_ROOT")

    LIB_INFOS=("$LIB_NAME" "$LIB_VERSION" "$GIT_TAG" "$GIT_BRANCH")
}

# Extract lib name from lib infos
# NOTE: requires a call to init_lib_infos first
get_lib_name() {
    echo "${LIB_INFOS[0]}"
}

# Extract lib version from lib infos
# NOTE: requires a call to init_lib_infos first
get_lib_version() {
    echo "${LIB_INFOS[1]}"
}

# Extract lib tag from lib infos
# NOTE: requires a call to init_lib_infos first
get_lib_tag() {
    echo "${LIB_INFOS[2]}"
}

# Extract lib branch from lib infos
# NOTE: requires a call to init_lib_infos first
get_lib_branch() {
    echo "${LIB_INFOS[3]}"
}

# Run tests for a library module
# Expected arguments
# 1. Root directory
# 2. whether to run SonarQube analysis and publish code quality & coverage results (boolean)
# 3. node version to be used
# 4. mongo version to be used if required by tests
run_lib_tests () {
    local ROOT_DIR="$1"
    local RUN_SONAR="$2"
    local NODE_VER="$3"
    local MONGO_VER="$4"
    local SKIP_INSTALL="${5:-false}"
    local WORKSPACE_DIR
    WORKSPACE_DIR="$(dirname "$ROOT_DIR")"

    init_lib_infos "$ROOT_DIR"

    local LIB
    LIB=$(get_lib_name)
    local VERSION
    VERSION=$(get_lib_version)
    local GIT_TAG
    GIT_TAG=$(get_lib_tag)

    echo "About to run tests for $LIB v$VERSION..."

    ## Start mongo
    ##

    if [ -n "$MONGO_VER" ]; then
        begin_group "Starting mongo $MONGO_VER ..."

        use_mongo "$MONGO_VER"
        k-mongo

        end_group "Starting mongo $MONGO_VER ..."
    fi

    ## Run tests
    ##

    use_node "$NODE_VER"
    if PM=$(get_node_package_manager "$ROOT_DIR"); then
        echo "Detected pacakge manager: $PM"
        echo "Installing and testing the library"
        if [ "$SKIP_INSTALL" != "true" ]; then
            $PM install
        fi
        $PM test
    fi

    ## Run SonarQube analysis and publish code quality & coverage reports
    ##

    if [ "$RUN_SONAR" = true ]; then
        cd "$ROOT_DIR" && sonar-scanner
    fi
}

# Setup the workspace for a krawler job project.
# Cf. setup_lib_workspace
setup_job_workspace() {
    setup_workspace $@
}

# Gather information about a job
# Defines JOB_INFOS variable as an array. This array contains the job name & the job version along with the krawler version
# Arg1: the repository root
# NOTE: the results should be extracted using get_job_xxx functions below.
init_job_infos() {
    ensure_yq

    local REPO_ROOT="$1"
    local JOB_NAME
    JOB_NAME=$(yq --output-format=yaml '.name' "$REPO_ROOT/package.json")
    local JOB_VERSION
    JOB_VERSION=$(yq --output-format=yaml '.version' "$REPO_ROOT/package.json")
    local KRAWLER_VERSION
    # Prefer the explicit `krawler.version` field (used by krawler-ekosystem
    # packages, where @kalisio/krawler is a workspace symlink). Fall back to
    # peerDependencies["@kalisio/krawler"] for legacy single-job repos.
    KRAWLER_VERSION=$(yq --output-format=yaml '.krawler.version' "$REPO_ROOT/package.json")
    if [ "$KRAWLER_VERSION" = "null" ] || [ -z "$KRAWLER_VERSION" ]; then
        KRAWLER_VERSION=$(yq --output-format=yaml '.peerDependencies["@kalisio/krawler"]' "$REPO_ROOT/package.json")
    fi

    local GIT_TAG
    GIT_TAG=$(get_git_tag "$REPO_ROOT")
    local GIT_BRANCH
    GIT_BRANCH=$(get_git_branch "$REPO_ROOT")

    JOB_INFOS=("$JOB_NAME" "$JOB_VERSION" "$GIT_TAG" "$GIT_BRANCH" "$KRAWLER_VERSION")
}

# Extract job name from job infos
# NOTE: requires a call to init_job_infos first
get_job_name() {
    echo "${JOB_INFOS[0]}"
}

# Extract job version from job infos
# NOTE: requires a call to init_job_infos first
get_job_version() {
    echo "${JOB_INFOS[1]}"
}

# Extract job tag from job infos
# NOTE: requires a call to init_job_infos first
get_job_tag() {
    echo "${JOB_INFOS[2]}"
}

# Extract job branch from job infos
# NOTE: requires a call to init_job_infos first
get_job_branch() {
    echo "${JOB_INFOS[3]}"
}

# Extract krawler version from job infos
# NOTE: requires a call to init_job_infos first
get_job_krawler_version() {
    echo "${JOB_INFOS[4]}"
}

# Build a krawler job container.
# Expected args
# 1. the job repository directory
# 2. the prefix to use before the image name (ie. kalisio, some_other_namespace, ...)
# 3. the job variant to build (or empty if no variant)
# 4. the registry url where to push the built container
# 5. the registry username to use
# 6. the file containing the registry password
# 7. true to push the built container on the registry
# 8. the krawler image tag (defaults = dev)
build_job() {
    local REPO_DIR="$1"
    local IMAGE_PREFIX="$2"
    local JOB_VARIANT="$3"
    local REGISTRY_URL="$4"
    local REGISTRY_USERNAME="$5"
    local REGISTRY_PASSWORD_FILE="$6"
    local PUBLISH="$7"
    local KRAWLER_TAG="${8:-dev}"

    ## Init workspace
    ##

    init_job_infos "$REPO_DIR"

    local JOB
    JOB=$(get_job_name)
    local VERSION
    VERSION=$(get_job_version)
    local KRAWLER_VERSION
    KRAWLER_VERSION=$(get_job_krawler_version)
    local GIT_TAG
    GIT_TAG=$(get_job_tag)

    if [ -z "$GIT_TAG" ]; then
        echo "About to build $JOB development version based on krawler development version..."
    else
        echo "About to build $JOB v$VERSION based on krawler $KRAWLER_VERSION..."
    fi

    ## Build container
    ##

    local DOCKERFILE="dockerfile"
    local IMAGE_NAME="$REGISTRY_URL/$IMAGE_PREFIX/$JOB"
    local IMAGE_TAG="dev"

    # If building from a tag, make a tagged image and use specified krawler
    if [ -n "$GIT_TAG" ]; then
        IMAGE_TAG="$VERSION"
        KRAWLER_TAG="$KRAWLER_VERSION"
    fi

    # In case of job variant, update image name and source dockerfile
    if [ -n "$JOB_VARIANT" ]; then
        IMAGE_TAG="$JOB_VARIANT-$IMAGE_TAG"
        DOCKERFILE="$DOCKERFILE.$JOB_VARIANT"
    fi

    begin_group "Building $IMAGE_NAME:$IMAGE_TAG ..."

    docker login --username "$REGISTRY_USERNAME" --password-stdin "$REGISTRY_URL" < "$REGISTRY_PASSWORD_FILE"
    # DOCKER_BUILDKIT is here to be able to use Dockerfile specific dockerginore (job.Dockerfile.dockerignore)
    DOCKER_BUILDKIT=1 docker build \
        --build-arg KRAWLER_TAG="$KRAWLER_TAG" \
        -f "$DOCKERFILE" \
        -t "$IMAGE_NAME:$IMAGE_TAG" \
        "$REPO_DIR"

    if [ "$PUBLISH" = true ]; then
        docker push "$IMAGE_NAME:$IMAGE_TAG"
        # The highest stable release is also published as 'latest'
        if [ -n "$GIT_TAG" ] && is_latest_release "$REPO_DIR" "$VERSION" "v"; then
            local LATEST_TAG="latest"
            [ -n "$JOB_VARIANT" ] && LATEST_TAG="$JOB_VARIANT-latest"
            docker tag "$IMAGE_NAME:$IMAGE_TAG" "$IMAGE_NAME:$LATEST_TAG"
            docker push "$IMAGE_NAME:$LATEST_TAG"
        fi
    fi

    docker logout "$REGISTRY_URL"

    end_group "Building $IMAGE_NAME:$IMAGE_TAG ..."
}

# Build a krawler job container hosted in a krawler-ekosystem-style monorepo.
# Unlike build_job (which owns the docker build invocation), this delegates the
# docker build to the package's npm `build` (or `build:<variant>`) script  the
# package's package.json knows which dockerfile to use and how to wire the
# KRAWLER_TAG build-arg. This function only resolves the image name/tag from
# the job infos, runs the package script with the right TAG env var, then
# pushes if requested.
#
# Expected args
# 1. the workspace root (used to derive the git tag/branch)
# 2. the job package directory (eg. packages/krawler-meteofrance)
# 3. the prefix to use before the image name (ie. kalisio, some_other_namespace, ...)
# 4. the job variant to build (or empty if no variant  calls `build`, else `build:<variant>`)
# 5. the registry url where to push the built container
# 6. the registry username to use
# 7. the file containing the registry password
# 8. true to push the built container on the registry
build_krawler_job() {
    local WORKSPACE_ROOT="$1"
    local JOB_DIR="$2"
    local IMAGE_PREFIX="$3"
    local JOB_VARIANT="$4"
    local REGISTRY_URL="$5"
    local REGISTRY_USERNAME="$6"
    local REGISTRY_PASSWORD_FILE="$7"
    local PUBLISH="$8"

    ## Init job infos
    ##
    # NOTE: we read git state from the workspace (the job lives in a monorepo)
    # but read package metadata from the job's package.json.
    init_job_infos "$JOB_DIR"
    # Override git tag/branch to come from the workspace, not the package dir.
    JOB_INFOS[2]=$(get_git_tag "$WORKSPACE_ROOT")
    JOB_INFOS[3]=$(get_git_branch "$WORKSPACE_ROOT")

    local JOB
    JOB=$(get_job_name)
    local VERSION
    VERSION=$(get_job_version)
    local KRAWLER_VERSION
    KRAWLER_VERSION=$(get_job_krawler_version)
    local GIT_TAG
    GIT_TAG=$(get_job_tag)

    if [ -z "$GIT_TAG" ]; then
        echo "About to build $JOB development version based on krawler $KRAWLER_VERSION..."
    else
        echo "About to build $JOB v$VERSION based on krawler $KRAWLER_VERSION..."
    fi

    ## Resolve image name + tag
    ##
    # The job package name is typically @kalisio/krawler-<job>, image name drops
    # the org and uses just <job>.
    local JOB_BARE_NAME="${JOB##*/}"
    local IMAGE_NAME="$REGISTRY_URL/$IMAGE_PREFIX/k-${JOB_BARE_NAME##*krawler-}"
    # On non-release builds (no git tag), the suffix used for the published
    # image defaults to "dev" (continuous development image) but can be
    # overridden via JOB_DEFAULT_TAG. Release builds always use $VERSION.
    local DEFAULT_TAG="${JOB_DEFAULT_TAG:-dev}"
    local IMAGE_TAG="$DEFAULT_TAG"
    if [ -n "$GIT_TAG" ]; then
        IMAGE_TAG="$VERSION"
    fi
    if [ -n "$JOB_VARIANT" ]; then
        IMAGE_TAG="$JOB_VARIANT-$IMAGE_TAG"
    fi

    ## Run the package's build script
    ##
    local BUILD_SCRIPT="build"
    if [ -n "$JOB_VARIANT" ]; then
        BUILD_SCRIPT="build:$JOB_VARIANT"
    fi

    begin_group "Building $IMAGE_NAME:$IMAGE_TAG ..."

    docker login --username "$REGISTRY_USERNAME" --password-stdin "$REGISTRY_URL" < "$REGISTRY_PASSWORD_FILE"

    # The package script tags the image as <job-bare>:[<variant>-]<TAG>; we set
    # TAG so that the produced image already matches our IMAGE_NAME suffix.
    local LOCAL_TAG="$DEFAULT_TAG"
    if [ -n "$GIT_TAG" ]; then
        LOCAL_TAG="$VERSION"
    fi
    (cd "$WORKSPACE_ROOT" && TAG="$LOCAL_TAG" pnpm --filter "$JOB" run "$BUILD_SCRIPT")

    # Re-tag for the registry and push.
    docker tag "$JOB_BARE_NAME:$IMAGE_TAG" "$IMAGE_NAME:$IMAGE_TAG"

    if [ "$PUBLISH" = true ]; then
        docker push "$IMAGE_NAME:$IMAGE_TAG"
        # The highest stable release is also published as 'latest'
        if [ -n "$GIT_TAG" ] && is_latest_release "$WORKSPACE_ROOT" "$VERSION" "$JOB@"; then
            local LATEST_TAG="latest"
            [ -n "$JOB_VARIANT" ] && LATEST_TAG="$JOB_VARIANT-latest"
            docker tag "$IMAGE_NAME:$IMAGE_TAG" "$IMAGE_NAME:$LATEST_TAG"
            docker push "$IMAGE_NAME:$LATEST_TAG"
        fi
    fi

    docker logout "$REGISTRY_URL"

    end_group "Building $IMAGE_NAME:$IMAGE_TAG ..."
}

# Build vitepress docs and possibly publish it on github pages
# Expected arguments
# 1. Root directory
# 2. Repository name like kalisio/krawler
# 3. true to publish result on github pages
build_docs () {
    local ROOT_DIR="$1"
    local REPOSITORY="$2"
    local PUBLISH="$3"
    local WORKSPACE_DIR
    WORKSPACE_DIR="$(dirname "$ROOT_DIR")"
    local ORGANISATION="$(dirname $REPOSITORY)"

    if PM=$(get_node_package_manager "$ROOT_DIR"); then

        echo "Detected package manager: $PM"

        begin_group "Building docs for $REPOSITORY ..."

        if [ "$PM" = "pnpm" ]; then
            $PM install && $PM docs:build
        else
            rm -f .postcssrc.js && cd docs && $PM install && $PM build
        fi

        if [ "$PUBLISH" = true ]; then
            # Extract organisation from token and get load corresponding env (filename is uppercase)
            load_env_files "$WORKSPACE_DIR/development/common/${ORGANISATION^^}_GH_PAGES_PUSH_TOKEN.enc.env"

            local COMMIT_SHA
            COMMIT_SHA=$(get_git_commit_sha "$ROOT_DIR")
            local COMMIT_AUTHOR_NAME
            COMMIT_AUTHOR_NAME=$(get_git_commit_author_name "$ROOT_DIR")
            local COMMIT_AUTHOR_EMAIL
            COMMIT_AUTHOR_EMAIL=$(get_git_commit_author_email "$ROOT_DIR")
            deploy_gh_pages \
                "https://oauth2:$GH_PAGES_PUSH_TOKEN@github.com/$REPOSITORY.git" \
                "$ROOT_DIR/docs/.vitepress/dist" \
                "$COMMIT_AUTHOR_NAME" \
                "$COMMIT_AUTHOR_EMAIL" \
                "Docs built from $COMMIT_SHA"
        fi

        end_group "Building docs for $REPOSITORY ..."
    fi
}

# =============================================================================
# Monorepo functions
# =============================================================================

## Detect the ref/SHA to diff against to know which packages changed.
##
## Relies on kash's $CI_ID (github / gitlab / travis / empty) instead of
## probing raw env vars directly, so it keeps working whichever CI system
## fronts this repo.
## Echoes the ref on stdout, or an empty string when no usable diff base
## could be resolved (caller should then fall back to processing everything).
## All informational output goes to stderr: stdout is the return channel.
## Arg1: the repository root
## Arg2: the main branch to diff against locally (optional, defaults to master)
get_diff_base_ref() {
    local REPO_DIR="$1"
    local MAIN_BRANCH="${2:-master}"
    local ZERO_SHA="0000000000000000000000000000000000000000"
    local TARGET_REF=""

    case "$CI_ID" in
        github)
            if [ -n "${GITHUB_BASE_REF:-}" ]; then
                # Pull request: diff against the base branch
                TARGET_REF="origin/${GITHUB_BASE_REF}"
            elif [ -n "${GITHUB_EVENT_BEFORE:-}" ] && [ "${GITHUB_EVENT_BEFORE}" != "$ZERO_SHA" ]; then
                # Push: diff against the commit before the push
                TARGET_REF="${GITHUB_EVENT_BEFORE}"
            fi
            ;;
        gitlab)
            if [ -n "${CI_MERGE_REQUEST_TARGET_BRANCH_NAME:-}" ]; then
                TARGET_REF="origin/${CI_MERGE_REQUEST_TARGET_BRANCH_NAME}"
            elif [ -n "${CI_COMMIT_BEFORE_SHA:-}" ] && [ "${CI_COMMIT_BEFORE_SHA}" != "$ZERO_SHA" ]; then
                TARGET_REF="${CI_COMMIT_BEFORE_SHA}"
            fi
            ;;
        "")
            # Local run (no known CI): diff against the default branch so
            # devs still get filtering when iterating on a feature branch.
            TARGET_REF="origin/${MAIN_BRANCH}"
            ;;
        *)
            # Unhandled CI system (eg. travis): fall back to a full run
            ;;
    esac

    if [ -z "$TARGET_REF" ]; then
        echo ""
        return 0
    fi

    # Branch refs need fetching if missing locally; commit SHAs are only
    # usable if the checkout fetched enough history to contain them.
    if [[ "$TARGET_REF" == origin/* ]]; then
        local BARE_REF="${TARGET_REF#origin/}"
        if ! git -C "$REPO_DIR" rev-parse --verify --quiet "$TARGET_REF" > /dev/null; then
            # Route to stderr: this function's stdout is captured by the caller
            git -C "$REPO_DIR" fetch --quiet origin "$BARE_REF" >&2 || TARGET_REF=""
        fi
    elif ! git -C "$REPO_DIR" rev-parse --verify --quiet "$TARGET_REF" > /dev/null 2>&1; then
        TARGET_REF=""
    fi

    echo "$TARGET_REF"
}

# List the directory names of the packages changed since the given ref.
# Arg1: the repository root  Arg2: the target ref
get_changed_packages() {
    git -C "$1" diff --name-only "$2" 2>/dev/null \
        | sed -n 's#^packages/\([^/]*\)/.*#\1#p' | sort -u
}

# Return 0 if any file changed since the ref should force a full rebuild: shared
# paths (lockfile, workspace config, root package.json, CI scripts & workflows)
# or any of the extra glob patterns passed as additional arguments.
# Arg1:  the repository root
# Arg2:  the target ref
# Arg3+: extra glob patterns forcing a full rebuild (optional)
should_rebuild_all_packages() {
    local REPO_DIR="$1"
    local TARGET_REF="$2"
    shift 2
    local FILE PATTERN
    while IFS= read -r FILE; do
        [ -n "$FILE" ] || continue
        case "$FILE" in
            pnpm-lock.yaml|pnpm-workspace.yaml|package.json) return 0 ;;
            scripts/*|.github/workflows/*)                   return 0 ;;
        esac
        for PATTERN in "$@"; do
            # shellcheck disable=SC2254
            case "$FILE" in
                $PATTERN) return 0 ;;
            esac
        done
    done < <(git -C "$REPO_DIR" diff --name-only "$TARGET_REF" 2>/dev/null)
    return 1
}

# Resolve, from the git context, WHICH packages to build (a pnpm --filter
# expression) and the short image tag. Echoes two lines: the filter, then the
# short tag. Logs to stderr and returns 1 on an invalid release tag / package.
#
# Cases (priority order):
#   INPUT non-empty       -> exactly those packages           (manual dispatch)
#   release tag           -> that one package, tag = <version> (@<scope>/<prefix>x@ver)
#   branch != main branch -> changed packages,  tag = <dev>-<custom>
#   main branch (default) -> changed packages,  tag = <dev>
#
# Args:
#   1. ROOT_DIR              2. package prefix (eg. service-)
#   3. base dev tag (eg. dev)
#   4. INPUT packages (space-separated dir names, may be empty)
#   5. GIT_TAG               6. GIT_BRANCH
#   7. main branch (eg. master): gets the plain <dev> tag; others get <dev>-<custom>
#   8+ extra globs forcing a full rebuild (optional)
resolve_build_filter_and_tag() {
    local ROOT="$1"
    local PREFIX="$2"
    local DEV_TAG="$3"
    local INPUT="$4"
    local GIT_TAG="$5"
    local GIT_BRANCH="$6"
    local MAIN_BRANCH="$7"
    shift 7
    local FILTER=""
    local SHORT_TAG="$DEV_TAG"

    if [ -n "$INPUT" ]; then
        local PKG
        # Accept comma- and/or space-separated package lists.
        for PKG in ${INPUT//,/ }; do
            if [ ! -d "$ROOT/packages/$PKG" ]; then
                echo "-> Error: package '$PKG' not found" >&2
                return 1
            fi
            FILTER="$FILTER --filter=./packages/$PKG"
        done
    elif [ -n "$GIT_TAG" ]; then
        if [[ ! "$GIT_TAG" =~ ^@([^/]+)/(${PREFIX}[^/@]+)@(.+)$ ]]; then
            echo "-> Error: tag '$GIT_TAG' does not match '@<scope>/${PREFIX}<name>@<version>'" >&2
            return 1
        fi
        local PKG="${BASH_REMATCH[2]}" VER="${BASH_REMATCH[3]}" PKG_VER
        PKG_VER=$(jq -r '.version' "$ROOT/packages/$PKG/package.json" 2>/dev/null || echo "")
        if [ "$PKG_VER" != "$VER" ]; then
            echo "-> Error: tag version '$VER' does not match packages/$PKG/package.json version '$PKG_VER'" >&2
            return 1
        fi
        FILTER="--filter=./packages/$PKG"
        SHORT_TAG="$VER"
    else
        local TARGET_REF
        TARGET_REF=$(get_diff_base_ref "$ROOT" "$MAIN_BRANCH")
        # Always scope to packages/<prefix>* so non-service workspace projects
        # (docs/, examples/, the root) which may also have a 'build' script are never built here.
        if [ -z "$TARGET_REF" ] || should_rebuild_all_packages "$ROOT" "$TARGET_REF" "$@"; then
            FILTER="--filter=./packages/${PREFIX}*"
        else
            # Only the <prefix> packages changed since TARGET_REF, as an explicit
            # per-package filter list. NB: pnpm's "path-glob[<since>]" form does NOT
            # work the [<ref>] is parsed as a glob character class, not a
            # changed-since selector, so change detection is silently bypassed.
            local PKG
            while IFS= read -r PKG; do
                case "$PKG" in
                    "$PREFIX"*) FILTER="$FILTER --filter=./packages/$PKG" ;;
                esac
            done < <(get_changed_packages "$ROOT" "$TARGET_REF")
            FILTER="${FILTER# }"
            # No matching package changed: select nothing (pnpm exits cleanly).
            [ -n "$FILTER" ] || FILTER="--filter=./packages/__none__"
        fi
    fi

    # Non-release builds: 'dev', or 'dev-<custom>' on any branch but the main one.
    if [ -z "$GIT_TAG" ] && [ -n "$GIT_BRANCH" ] && [ "$GIT_BRANCH" != "$MAIN_BRANCH" ]; then
        local CUSTOM
        CUSTOM=$(get_custom_from_git_ref "$GIT_BRANCH")
        [ -z "$CUSTOM" ] && CUSTOM="${GIT_BRANCH//\//-}"
        SHORT_TAG="$DEV_TAG-$CUSTOM"
    fi

    printf '%s\n%s\n' "$FILTER" "$SHORT_TAG"
}

# Push the images this run just built. For each package under packages/<prefix>*,
# if its <namespace>/<name>:<IMAGE_TAG> image exists locally (ie. it was built),
# push it  plus the short-tag alias on the default node/debian combo. Assumes
# the caller is already `docker login`-ed.
# Args:
#   1. ROOT_DIR       2. package prefix        3. registry URL
#   4. image namespace (eg. kalisio)
#   5. IMAGE_TAG      6. SHORT_TAG
#   7. node version   8. debian version
#   9. default node   10. default debian
#   11. image name prefix (optional; prepended to the stripped package name,
#       empty by default so behaviour is unchanged for existing callers)
#   12. true to also publish the image as 'latest' on the default node/debian
#       combo, for the highest stable release (optional, defaults to false)
publish_images() {
    local ROOT="$1"
    local PREFIX="$2"
    local REGISTRY="$3"
    local NAMESPACE="$4"
    local IMAGE_TAG="$5"
    local SHORT_TAG="$6"
    local NODE_VER="$7"
    local DEBIAN_VER="$8"
    local DEF_NODE="$9"
    local DEF_DEBIAN="${10}"
    local IMAGE_PREFIX="${11:-}"
    local LATEST="${12:-false}"
    local D PKG IMAGE_NAME
    for D in "$ROOT"/packages/"$PREFIX"*/; do
        [ -d "$D" ] || continue
        PKG=$(basename "$D")
        IMAGE_NAME="$REGISTRY/$NAMESPACE/${IMAGE_PREFIX}${PKG#"$PREFIX"}"

        # Only publish images that this run actually built.
        docker image inspect "$IMAGE_NAME:$IMAGE_TAG" > /dev/null 2>&1 || continue

        begin_group "Publishing $IMAGE_NAME:$IMAGE_TAG ..."
        docker push "$IMAGE_NAME:$IMAGE_TAG"
        if [ "$NODE_VER" = "$DEF_NODE" ] && [ "$DEBIAN_VER" = "$DEF_DEBIAN" ]; then
            docker tag "$IMAGE_NAME:$IMAGE_TAG" "$IMAGE_NAME:$SHORT_TAG"
            docker push "$IMAGE_NAME:$SHORT_TAG"
            if [ "$LATEST" = true ]; then
                docker tag "$IMAGE_NAME:$IMAGE_TAG" "$IMAGE_NAME:latest"
                docker push "$IMAGE_NAME:latest"
            fi
        fi
        end_group "Publishing $IMAGE_NAME:$IMAGE_TAG ..."
    done
}

## Override kash's generic run_package_tests: these repos are pnpm workspaces, so
## instead of testing the whole tree we only test the packages selected by the
## caller via the target ref, falling back to a full run when the ref is empty.
## Expected arguments:
## 1. Root directory
## 2. whether to run SonarQube analysis and publish code quality & coverage results
## 3. node version to be used
## 4. mongo version to be used if required by tests
## 5. whether to skip 'pnpm install' (defaults to false)
## 6. target ref to diff against (empty -> test every package)
run_package_tests() {
    local LOCAL_ROOT_DIR="$1"
    local RUN_SONAR="$2"
    local NODE_VER="$3"
    local MONGO_VER="$4"
    local SKIP_INSTALL="${5:-false}"
    local TARGET_REF="${6:-}"

    init_lib_infos "$LOCAL_ROOT_DIR"

    local LIB
    LIB=$(get_lib_name)
    echo "About to run tests for $LIB ..."

    if [ -n "$MONGO_VER" ]; then
        begin_group "Starting mongo $MONGO_VER ..."
        use_mongo "$MONGO_VER"
        k-mongo
        end_group "Starting mongo $MONGO_VER ..."
    fi

    use_node "$NODE_VER"
    ensure_pnpm
    cd "$LOCAL_ROOT_DIR"

    if [ "$SKIP_INSTALL" != "true" ]; then
        begin_group "Installing dependencies ..."
        pnpm install
        end_group "Installing dependencies ..."
    fi

    # All packages, or only those changed since the target ref
    local FILTER="-r"
    [ -n "$TARGET_REF" ] && FILTER="--filter=...[${TARGET_REF}]"

    # --if-present: only run the "test" script in packages that define one,
    # skipping the others (eg. examples, docs) without failing.
    begin_group "Running tests ..."
    pnpm "$FILTER" --workspace-concurrency=1 run --if-present test
    end_group "Running tests ..."

    cd ~-

    if [ "$RUN_SONAR" = true ]; then
        cd "$LOCAL_ROOT_DIR" && sonar-scanner
    fi
}

# Push every job image this run built. For each package under packages/<prefix>*,
# derive its image tags from the very `build*` scripts that `pnpm run "/^build/"`
# executed (single source of truth with the build):
#   build           -> <registry>/<namespace>/<image>:<IMAGE_TAG>
#   build:<variant> -> <registry>/<namespace>/<image>:<variant>-<IMAGE_TAG>
# where <image> = <IMAGE_PREFIX> + package name stripped of <prefix>, since the
# image name usually differs from the package name (eg. package krawler-meteofrance
# -> image k-meteofrance). Any variant naming (incl. a frequency suffix, eg.
# paquetobs-observations-6m) is preserved exactly. Only images that exist locally
# (ie. were built by the selected filter) are pushed. Assumes the caller is already
# `docker login`-ed.
# Args:
#   1. ROOT_DIR       2. package prefix (eg. krawler-)
#   3. registry URL   4. image namespace (eg. kalisio)
#   5. IMAGE_TAG      6. image name prefix (eg. k-)
#   7. true to also publish each image as 'latest' (or '<variant>-latest'),
#      for the highest stable release (optional, defaults to false)
publish_job_images() {
    local ROOT="$1"
    local PREFIX="$2"
    local REGISTRY="$3"
    local NAMESPACE="$4"
    local IMAGE_TAG="$5"
    local IMAGE_PREFIX="$6"
    local LATEST="${7:-false}"
    local D PKG IMAGE KEY ITAG LTAG
    for D in "$ROOT"/packages/"$PREFIX"*/; do
        [ -f "$D/package.json" ] || continue
        PKG=$(basename "$D")
        IMAGE="$REGISTRY/$NAMESPACE/${IMAGE_PREFIX}${PKG#"$PREFIX"}"
        while IFS= read -r KEY; do
            if [ "$KEY" = "build" ]; then
                ITAG="$IMAGE_TAG"
                LTAG="latest"
            else
                ITAG="${KEY#build:}-$IMAGE_TAG"
                LTAG="${KEY#build:}-latest"
            fi
            # Only publish images that this run actually built.
            docker image inspect "$IMAGE:$ITAG" > /dev/null 2>&1 || continue
            begin_group "Publishing $IMAGE:$ITAG ..."
            docker push "$IMAGE:$ITAG"
            if [ "$LATEST" = true ]; then
                docker tag "$IMAGE:$ITAG" "$IMAGE:$LTAG"
                docker push "$IMAGE:$LTAG"
            fi
            end_group "Publishing $IMAGE:$ITAG ..."
        done < <(jq -r '.scripts // {} | keys[] | select(. == "build" or startswith("build:"))' "$D/package.json")
    done
}

# =============================================================================
# e2e tests functions
# =============================================================================

# Build the e2e tests container
# Expected arguments
# 1. the app root directory
# 2. the subdomain where the app is deployed
# 3: true to publish built container on a registry
# 4. the registry url, eg. "docker.io"
# 5. the username to login the registry
# 6. a file where the password is stored in cleartext
# 7. the name to give to the built container image
# 8. the tag to give to the built container image
build_e2e_tests () {
    local ROOT_DIR="$1"
    local SUBDOMAIN="$2"
    local PUBLISH="$3"
    local REGISTRY_URL="$4"
    local REGISTRY_USERNAME="$5"
    local REGISTRY_PASSWORD_FILE="$6"
    local IMAGE_NAME="$7"
    local IMAGE_TAG="$8"

    local WORKSPACE_DIR
    WORKSPACE_DIR="$(dirname "$ROOT_DIR")"
    # NOTE: KLI_BASE parameter is irrelevant, we don't use kli so just leave it empty
    init_app_infos "$ROOT_DIR" ""

    local APP
    APP=$(get_app_name)
    # local VERSION
    # VERSION=$(get_app_version)
    local FLAVOR
    FLAVOR=$(get_app_flavor)

    begin_group "Building $REGISTRY_URL/$IMAGE_NAME:$IMAGE_TAG ..."

    docker login --username "$REGISTRY_USERNAME" --password-stdin "$REGISTRY_URL" < "$REGISTRY_PASSWORD_FILE"
    # DOCKER_BUILDKIT is here to be able to use Dockerfile specific dockerginore (e2e-tests.Dockerfile.dockerignore)
    DOCKER_BUILDKIT=1 docker build \
        --build-arg APP="$APP" \
        --build-arg NODE_APP_INSTANCE="$FLAVOR" \
        --build-arg SUBDOMAIN="$SUBDOMAIN" \
        -f "$ROOT_DIR/e2e-tests.Dockerfile" \
        -t "$REGISTRY_URL/$IMAGE_NAME:$IMAGE_TAG" \
        "$WORKSPACE_DIR"
    docker tag "$REGISTRY_URL/$IMAGE_NAME:$IMAGE_TAG" "$REGISTRY_URL/$IMAGE_NAME:$FLAVOR"

    if [ "$PUBLISH" = true ]; then
        docker push "$REGISTRY_URL/$IMAGE_NAME:$IMAGE_TAG"
        docker push "$REGISTRY_URL/$IMAGE_NAME:$FLAVOR"
    fi

    docker logout "$REGISTRY_URL"

    end_group "Building $REGISTRY_URL/$IMAGE_NAME:$IMAGE_TAG ..."
}

# Run e2e tests
# Expected arguments
# 1. the app root directory
# 2: the app name
run_e2e_tests () {
    local ROOT_DIR="$1"
    local APP="$2"
    local TESTS_RESULTS="$ROOT_DIR/test/run/chrome"

    # Chrome
    mkdir -p "$TESTS_RESULTS"
    yarn test:client 2>&1 | tee "$TESTS_RESULTS/logs.txt"
    local RET="${PIPESTATUS[0]}"

    # Firefox
    # PUPPETEER_PRODUCT=firefox yarn add puppeteer
    # yarn link "@kalisio/kdk" --link-folder /opt/kalisio/yarn-links
    # export BROWSER="firefox"bucket
    # mkdir -p "$ROOT_DIR/test/run/firefox"
    return "$RET" # return the exit code of the tests (= number of failed tests)
}

# Upload e2e tests artefacts to some s3 storage.
# Expected args:
# 1. the app root dir
# 2. the app name
# 3. the number of failed tests
# 4. the s3 bucket where to upload artefacts (with a rclone remote, like ovh:e2e-test/blabla)
# 5. the rclone.conf file to use to upload artefacts
# 6. the file where the upload report will be written (json)
upload_e2e_tests_artefacts() {
    local ROOT_DIR="$1"
    local APP="$2"
    local NUM_FAILED="$3"
    local S3_BUCKET="$4"
    local RCLONE_CONF="$5"
    local UPLOAD_REPORT_FILE="$6"

    local TIMESTAMP
    TIMESTAMP="$(date +"%d-%m-%Y")"
    local TESTS_RESULTS_DIR="$ROOT_DIR/test/run/chrome"
    local WORK_DIR="$TMP_DIR/artefacts/$APP/$TIMESTAMP/e2e"
    local REMOTE_DIR="$S3_BUCKET/$APP/$TIMESTAMP/e2e"

    mkdir -p "$WORK_DIR"

    # zip the whole tests results folder
    local ZIP_FILE="$WORK_DIR/e2e-artefacts.zip"
    cd "$TESTS_RESULTS_DIR"
    zip -r "$ZIP_FILE" .
    cd ~-

    # keep log file as is
    cp "$TESTS_RESULTS_DIR/logs.txt" "$WORK_DIR/logs.txt"

    # and keep captures and diffs for failed tests
    local TESTS_WITH_DIFF=()
    readarray -d '' DIFF_FILES < <(find "$TESTS_RESULTS_DIR" -type f -name 'diff.*.png' -print0)
    for DIFF_FILE in "${DIFF_FILES[@]}"; do
        local BASE_DIFF_FILE
        BASE_DIFF_FILE="$(basename "$DIFF_FILE")"
        local BASE_CAPTURE_FILE="${BASE_DIFF_FILE#diff.*}"
        local CAPTURE_FILE
        CAPTURE_FILE="$(dirname "$DIFF_FILE")/$BASE_CAPTURE_FILE"

        local TEST_DIR
        TEST_DIR="$(realpath -s --relative-to="$TESTS_RESULTS_DIR" "$DIFF_FILE")"
        TEST_DIR="$(dirname "$TEST_DIR")"
        TEST_DIR="$(dirname "$TEST_DIR")"

        local TEST_NAME
        TEST_NAME="$TEST_DIR/${BASE_CAPTURE_FILE%.*}"

        TESTS_WITH_DIFF+=("$TEST_NAME")

        mkdir -p "$WORK_DIR/$TEST_DIR"
        cp "$DIFF_FILE" "$WORK_DIR/$TEST_DIR"
        cp "$CAPTURE_FILE" "$WORK_DIR/$TEST_DIR"
    done

    rclone --config "$RCLONE_CONF" copy "$TMP_DIR/artefacts" "$S3_BUCKET"

    rm -fR "$WORK_DIR"

    # now generate public http links
    local ARTEFACTS_LINK
    ARTEFACTS_LINK="$(rclone --config "$RCLONE_CONF" link "$REMOTE_DIR/e2e-artefacts.zip")"
    local LOGS_LINK
    LOGS_LINK="$(rclone --config "$RCLONE_CONF" link "$REMOTE_DIR/logs.txt")"

    printf '{ "app": "%s", "timestamp": "%s", "num_failed": "%d", "artefacts": "%s", "logs": "%s", "num_diffs": "%d", "diffs": [' "$APP" "$TIMESTAMP" "$NUM_FAILED" "$ARTEFACTS_LINK" "$LOGS_LINK" "${#TESTS_WITH_DIFF[@]}" > "$UPLOAD_REPORT_FILE"

    local COMMA=""
    for TEST_NAME in "${TESTS_WITH_DIFF[@]}"; do
        local CAPTURE_LINK
        CAPTURE_LINK="$(rclone --config "$RCLONE_CONF" link "$REMOTE_DIR/$TEST_NAME.png")"
        local DIFF_FILE
        DIFF_FILE="$(dirname "$TEST_NAME")/diff.$(basename "$TEST_NAME").png"
        local DIFF_LINK
        DIFF_LINK="$(rclone --config "$RCLONE_CONF" link "$REMOTE_DIR/$DIFF_FILE")"
        printf '%s { "name": "%s", "capture": "%s", "diff": "%s" }' "$COMMA" "$TEST_NAME" "$CAPTURE_LINK" "$DIFF_LINK" >> "$UPLOAD_REPORT_FILE"
        COMMA=","
    done

    printf " ] }" >> "$UPLOAD_REPORT_FILE"
}

# Generates a markdown report file from the upload report file
# generated by the upload_e2e_tests_artefacts function.
# Expected args:
# 1. the same upload report file used in upload_e2e_tests_artefacts
# 2. the file where to write the markdown report
# 3. the flavor to use for the markdown (see normalize_markdown_anchor)
generate_e2e_tests_markdown_report() {
    local UPLOAD_REPORT_FILE="$1"
    local MD_REPORT_FILE="$2"
    local MD_FLAVOR="$3"

    local APP
    APP=$(get_json_value "$UPLOAD_REPORT_FILE" "app")
    local TIMESTAMP
    TIMESTAMP=$(get_json_value "$UPLOAD_REPORT_FILE" "timestamp")
    local NUM_FAILED
    NUM_FAILED=$(get_json_value "$UPLOAD_REPORT_FILE" "num_failed")
    local ARTEFACTS_LINK
    ARTEFACTS_LINK=$(get_json_value "$UPLOAD_REPORT_FILE" "artefacts")
    local LOGS_LINK
    LOGS_LINK=$(get_json_value "$UPLOAD_REPORT_FILE" "logs")
    local NUM_DIFFS
    NUM_DIFFS=$(get_json_value "$UPLOAD_REPORT_FILE" "num_diffs")

    printf "# [%s] (e2e run from %s)\n\n" "$(echo "$APP" | tr '[:lower:]' '[:upper:]')" "$TIMESTAMP" > "$MD_REPORT_FILE"
    printf "[All artefacts](%s), [logs](%s)\n\n" "$ARTEFACTS_LINK" "$LOGS_LINK" >> "$MD_REPORT_FILE"

    if (( NUM_FAILED == 0 )); then
        printf "> [!TIP]\n> All tests have passed\n" >> "$MD_REPORT_FILE"
    else
        printf "> [!CAUTION]\n> **%d** tests have failed\n" "$NUM_FAILED" >> "$MD_REPORT_FILE"

        local SECTIONS=()
        for (( i = 0; i < NUM_DIFFS; ++i )); do
            local TEST_NAME
            TEST_NAME=$(get_json_value "$UPLOAD_REPORT_FILE" "diffs[$i].name")
            printf ">   - [%s](#%s)\n" "$TEST_NAME" "$(normalize_markdown_anchor "$TEST_NAME" "$MD_FLAVOR")" >> "$MD_REPORT_FILE"

            local CAPTURE_LINK
            CAPTURE_LINK=$(get_json_value "$UPLOAD_REPORT_FILE" "diffs[$i].capture")
            local DIFF_LINK
            DIFF_LINK=$(get_json_value "$UPLOAD_REPORT_FILE" "diffs[$i].diff")

            read -r -d '' SECTION <<EOF
## $TEST_NAME
Captured file | Diff file
--------------|----------
![Captured file]($CAPTURE_LINK)         | ![Diff file]($DIFF_LINK)

EOF

            SECTIONS+=("$SECTION")
        done

        printf "\n" >> "$MD_REPORT_FILE"

        for SECTION in "${SECTIONS[@]}"; do
            printf "%s\n" "$SECTION" >> "$MD_REPORT_FILE"
        done
    fi
}

# Add and commit the e2e tests report in a git repository.
# Expected args:
# 1. the same upload report file as upload_e2e_tests_artefacts
# 2. the report file to add to the repo
# 3. the repository url to use to clone and push (must be able to push!)
# 4. a folder in which the report will be moved
push_e2e_tests_report_to_git_repo() {
    local UPLOAD_FILE="$1"
    local REPORT_FILE="$2"
    local REPOSITORY_URL="$3"
    local REPORTS_BASE="$4"

    local APP
    APP=$(get_json_value "$UPLOAD_FILE" "app")
    local TIMESTAMP
    TIMESTAMP=$(get_json_value "$UPLOAD_FILE" "timestamp")

    local WORK_DIR
    WORK_DIR="$(mktemp -d -p "$TMP_DIR" push.XXXXXX)"

    # Clone repo to a temp location
    git clone --depth 1 "$REPOSITORY_URL" "$WORK_DIR"
    # Copy report
    local REPORT_DIR="$WORK_DIR"
    [[ "$REPORTS_BASE" != "" ]] && REPORT_DIR="$REPORT_DIR/$REPORTS_BASE"
    REPORT_DIR="$REPORT_DIR/$APP/$TIMESTAMP"
    mkdir -p "$REPORT_DIR"

    cp "$REPORT_FILE" "$REPORT_DIR"

    # Try add link to 'latest' section
    local LATEST_REPORT
    LATEST_REPORT="$(realpath --relative-to="$WORK_DIR" "$REPORT_DIR")/$(basename "$REPORT_FILE")"

    sed -i 's#^\['"$APP"' e2e\](.*)$#\['"$APP"' e2e\]('"${LATEST_REPORT//./\\.}"')#' "$WORK_DIR/README.md"

    cd "$WORK_DIR"
    git add --all
    git -c user.name="CI bot" -c user.email="cibot@kalisio.com" commit --message "ci: e2e tests report from $TIMESTAMP"
    git push origin
    cd ~-

    rm -fR "$WORK_DIR"
}

# Send the e2e tests report to a slack channel.
# Expected args:
# 1. the same upload report file as upload_e2e_tests_artefacts
# 2. the slack channel webhook
push_e2e_tests_report_to_slack() {
    local UPLOAD_REPORT_FILE="$1"
    local SLACK_WEBHOOK="$2"

    local APP
    APP=$(get_json_value "$UPLOAD_REPORT_FILE" "app")
    local NUM_FAILED
    NUM_FAILED=$(get_json_value "$UPLOAD_REPORT_FILE" "num_failed")
    local ARTEFACTS_LINK
    ARTEFACTS_LINK=$(get_json_value "$UPLOAD_REPORT_FILE" "artefacts")
    local LOGS_LINK
    LOGS_LINK=$(get_json_value "$UPLOAD_REPORT_FILE" "logs")

    slack_e2e_report "$APP" "$NUM_FAILED" "$SLACK_WEBHOOK" "$LOGS_LINK" "$ARTEFACTS_LINK"
}

# Take all steps to run e2e test and push results to a git repository. Binary artefacts
# are uploaded on an s3 bucket.
# Expected args:
# 1. the app root dir
# 2. the app name
# 3. the s3 bucket where to upload binary artefacts
# 4. the rclone.conf file to use with rclone
# 5. the git repository url where we'll push the final report (must be able to push!)
# 6. a folder in which the report will be moved
run_and_publish_e2e_tests_to_git_repo() {
    local ROOT_DIR="$1"
    local APP="$2"
    local S3_BUCKET="$3"
    local RCLONE_CONF="$4"
    local REPOSITORY_URL="$5"
    local REPORTS_BASE="$6"

    run_e2e_tests "$ROOT_DIR" "$APP"
    local NUM_FAILED="$?"

    local MD_FLAVOR
    [[ "$REPOSITORY_URL" = *gitlab* ]] && MD_FLAVOR="gitlab"
    [[ "$REPOSITORY_URL" = *github* ]] && MD_FLAVOR="github"

    local UPLOAD_REPORT_FILE="$TMP_DIR/e2e-upload-report.json"
    local MD_REPORT_FILE="$TMP_DIR/e2e.md"

    upload_e2e_tests_artefacts \
        "$ROOT_DIR" "$APP" "$NUM_FAILED" \
        "$S3_BUCKET" "$RCLONE_CONF" \
        "$UPLOAD_REPORT_FILE"
    generate_e2e_tests_markdown_report \
        "$UPLOAD_REPORT_FILE" "$MD_REPORT_FILE" "$MD_FLAVOR"
    push_e2e_tests_report_to_git_repo \
        "$UPLOAD_REPORT_FILE" "$MD_REPORT_FILE" \
        "$REPOSITORY_URL" "$REPORTS_BASE"
}

# Take all steps to run e2e test and push results to a slack channel. Binary artefacts
# are uploaded on an s3 bucket.
# Expected args:
# 1. the app root dir
# 2. the app name
# 3. the s3 bucket where to upload binary artefacts
# 4. the rclone.conf file to use with rclone
# 5. the slack channel webhook
run_and_publish_e2e_tests_to_slack() {
    local ROOT_DIR="$1"
    local APP="$2"
    local S3_BUCKET="$3"
    local RCLONE_CONF="$4"
    local SLACK_WEBHOOK="$5"

    run_e2e_tests "$ROOT_DIR" "$APP"
    local NUM_FAILED="$?"

    local UPLOAD_REPORT_FILE="$TMP_DIR/e2e-upload-report.json"

    upload_e2e_tests_artefacts \
        "$ROOT_DIR" "$APP" "$NUM_FAILED" \
        "$S3_BUCKET" "$RCLONE_CONF" \
        "$UPLOAD_REPORT_FILE"
    push_e2e_tests_report_to_slack \
        "$UPLOAD_REPORT_FILE" "$SLACK_WEBHOOK"
}

# =============================================================================
# Python-specific functions
# =============================================================================

# Setup a micromamba environment and optionally activate it
# Expected args:
# 1. the environment name to create (will override environment name in environment file if any)
# 2. the environment file to use (default: environment.yml in current directory)
# 3. whether to automatically activate the environment (default: false)
setup_micromamba_env() {
    # Ensure root prefix is set for micromamba, even if CI has changed its shell
    export MAMBA_ROOT_PREFIX="${MAMBA_ROOT_PREFIX:-${HOME}/micromamba}"

    local env_name="$1"
    local env_file="${2:-environment.yml}"
    local auto_activate="${3:-false}"

    if [ -z "$env_name" ]; then
        echo "Error: Environment name is required."
        return 1
    fi

    if [ ! -f "$env_file" ]; then
        echo "Error: The file '$env_file' is not found."
        return 1
    fi

    echo "Creating environment '$env_name' from '$env_file'..."
    micromamba create -f "$env_file" -n "$env_name" -y

    if [ $? -eq 0 ]; then
        echo "Environment '$env_name' created and configured successfully !"

        if [ "$auto_activate" = "true" ] || [ "$auto_activate" = "1" ]; then
        echo "Automatic activation of the environment '$env_name'..."
        eval "$(micromamba shell hook --shell bash)"
        micromamba activate "$env_name"
        fi
    else
        echo "Error occurred while creating the environment."
        return 1
    fi
}

# Setup a Python environment using uv and optionally activate it
# Optional args:
# -a --auto-activate: whether to automatically activate the environment (default: false)
# -p --py-version PYTHON_VERSION: the Python version to pin (optional)
# -g --group GROUP_NAME: the dependency group to include. Can be "all" or a specific group name (optional)
setup_python_env() {
    local auto_activate="false"
    local py_version=""
    local group=""

    while [[ "$#" -gt 0 ]]; do
        case $1 in
            -a|--auto-activate)
                auto_activate="true"
                ;;

            -p|--py-version)
                py_version="$2"
                shift
                ;;

            -g|--group)
                group="$2"
                shift
                ;;

            *)
                ;;
        esac
        shift
    done

    if [ -n "$py_version" ]; then
        echo "Pinning Python version to $py_version..."
        uv python pin "$py_version"
    fi

    local sync_cmd=(uv sync)

    if [ "$group" = "all" ]; then
        echo "Including all dependency groups..."
        sync_cmd+=(--all-groups)
    elif [ -n "$group" ]; then
        echo "Including dependency group: '$group'..."
        sync_cmd+=(--group "$group")
    fi

    echo "Syncing environment with uv..."
    if "${sync_cmd[@]}"; then
        echo "Environment synced successfully!"

        if [ "$auto_activate" = "true" ] || [ "$auto_activate" = "1" ]; then
            echo "Automatic activation of the environment..."
            source .venv/bin/activate
        fi
    else
        echo "Error occurred while syncing the environment."
        return 1
    fi
}

# Run ruff checks and pytest with coverage for a python project
# Expected args:
# ... additional arguments to pass to pytest (eg. test file or folder, test markers ...)
# NOTE: this function should be run in the root directory of the python project to test
run_pytest() {
    local final_status=0

    echo "Running ruff checks..."
    if ! ruff check; then
        final_status=1
    fi

    echo "Running pytest with coverage..."
    if ! pytest --cov --cov-report=xml:coverage.xml "$@"; then
        final_status=1
    fi

    return $final_status
}

# Run tests for a python library module
# Expected arguments
# 1. Root directory
# 2. true to publish code coverage to sonar
run_python_lib_tests() {
    local ROOT_DIR="$1"
    local RUN_SONAR="${2:-false}"
    local WORKSPACE_DIR
    WORKSPACE_DIR="$(dirname "$ROOT_DIR")"

    local LIB
    LIB=$(get_toml_value "$ROOT_DIR/pyproject.toml" "project.name")
    local VERSION
    VERSION=$(get_toml_value "$ROOT_DIR/pyproject.toml" "project.version")

    ## Run tests
    ##

    echo "About to run tests for $LIB v$VERSION..."

    cd "$ROOT_DIR"
    export PYTHONPATH="$ROOT_DIR${PYTHONPATH:+:$PYTHONPATH}"
    run_pytest

    ## Publish code coverage
    ##

    if [ "$RUN_SONAR" = true ]; then
        cd "$ROOT_DIR" && sonar-scanner
    fi
}

# Build and publish a python library (uv must be installed)
# Expected arguments:
# 1. Root directory of the python project
# 2. true to publish the built artifacts to a repository (default: false)
# 3. Publish URL (e.g., Nexus repository URL) (Optional)
#
# NOTE: Authentication must be provided via CI environment variables:
# - For token auth: export UV_PUBLISH_TOKEN="your_token"
# - For basic auth: export UV_PUBLISH_USERNAME="user" and UV_PUBLISH_PASSWORD="password"
build_and_publish_python_lib() {
    local ROOT_DIR="$1"
    local PUBLISH="${2:-false}"
    local PUBLISH_URL="$3"

    cd "$ROOT_DIR" || return 1

    local LIB
    LIB=$(get_toml_value "$ROOT_DIR/pyproject.toml" "project.name")
    local VERSION
    VERSION=$(get_toml_value "$ROOT_DIR/pyproject.toml" "project.version")

    echo "Building $LIB v$VERSION"

    if ! uv build; then
        echo "Error: 'uv build' failed."
        return 1
    fi

    local publish_cmd=(uv publish)

    if [ -n "$PUBLISH_URL" ]; then
        publish_cmd+=(--publish-url "$PUBLISH_URL")
    fi

    if [ "$PUBLISH" = true ]; then
        echo "Publishing artifacts from dist/..."
        if ! "${publish_cmd[@]}"; then
            echo "Error: 'uv publish' failed."
            echo "Tip: Ensure UV_PUBLISH_TOKEN or UV_PUBLISH_USERNAME/PASSWORD are set."
            return 1
        fi
    fi

    echo "Success: $LIB v$VERSION has been published!"
    return 0
}
