#!/usr/bin/env bash
# GitHub CLI, Docker (rootless, with Compose and Buildx) and the Google Cloud CLI. On Debian, Ubuntu
# and Fedora they come from each vendor's own repository, since the distro's are old or incomplete;
# on Arch, from ./packages. Rootless, because the docker group is root without a password.
# Enable with "+dev-host" in ~/.config/dotconfig/modules.
source "${DOTCONFIG:-$HOME/dotconfig}/lib/dot.sh"
[[ $(dot_os) == linux ]] || exit 0
# shellcheck disable=SC1091
source /etc/os-release
failed=0
manager=$(dot_pkg_manager)
docker_pkgs=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras)

# apt_repo <name> <key url> <repo line after the options>
apt_repo() {
  local key="/etc/apt/keyrings/$1.asc" list="/etc/apt/sources.list.d/$1.list"
  [[ -s $key && -s $list ]] && return 0
  dot_log "add the $1 apt repository"
  [[ $DOT_DRY_RUN == 1 ]] && return 0
  local tmp
  tmp=$(mktemp)
  curl -fsSL "$2" -o "$tmp" && sudo install -D -m 644 "$tmp" "$key" &&
    echo "deb [arch=$(dpkg --print-architecture) signed-by=$key] $3" | sudo tee "$list" >/dev/null
  local rc=$?
  rm -f "$tmp"
  return $rc
}

if [[ $manager == apt ]]; then
  # Derivatives (Mint, Pop!_OS) name the Ubuntu or Debian release they are built on.
  if [[ -n ${UBUNTU_CODENAME:-} ]]; then base=ubuntu suite=$UBUNTU_CODENAME
  else base=debian suite=${DEBIAN_CODENAME:-$VERSION_CODENAME}; fi
  want=(gh google-cloud-cli)
  # An existing Docker (docker.io, Desktop) is left alone: replacing it is a person's decision.
  if ! dot_have docker || dpkg -s docker-ce >/dev/null 2>&1; then want+=("${docker_pkgs[@]}"); fi
  missing=()
  for p in "${want[@]}"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
  if [[ ${#missing[@]} -gt 0 ]]; then
    { apt_repo github-cli https://cli.github.com/packages/githubcli-archive-keyring.asc "https://cli.github.com/packages stable main" &&
      apt_repo docker "https://download.docker.com/linux/$base/gpg" "https://download.docker.com/linux/$base $suite stable" &&
      apt_repo google-cloud https://packages.cloud.google.com/apt/doc/apt-key.gpg "https://packages.cloud.google.com/apt cloud-sdk main" &&
      dot_run sudo apt-get update -q &&
      dot_run sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}"; } || failed=1
  fi
elif [[ $manager == dnf ]]; then
  want=(gh google-cloud-cli)
  if ! dot_have docker || rpm -q docker-ce >/dev/null 2>&1; then want+=("${docker_pkgs[@]}"); fi
  missing=()
  for p in "${want[@]}"; do rpm -q "$p" >/dev/null 2>&1 || missing+=("$p"); done
  if [[ ${#missing[@]} -gt 0 && $DOT_DRY_RUN != 1 ]]; then
    { sudo curl -fsSL https://cli.github.com/packages/rpm/gh-cli.repo -o /etc/yum.repos.d/gh-cli.repo &&
      sudo curl -fsSL https://download.docker.com/linux/fedora/docker-ce.repo -o /etc/yum.repos.d/docker-ce.repo &&
      sudo tee /etc/yum.repos.d/google-cloud-cli.repo >/dev/null <<REPO &&
[google-cloud-cli]
name=Google Cloud CLI
baseurl=https://packages.cloud.google.com/yum/repos/cloud-sdk-el9-$(uname -m)
enabled=1
gpgcheck=1
repo_gpgcheck=0
gpgkey=https://packages.cloud.google.com/yum/doc/rpm-package-key.gpg
REPO
      sudo dnf install -y "${missing[@]}"; } || failed=1
  elif [[ ${#missing[@]} -gt 0 ]]; then
    dot_log "would install from vendor repositories: ${missing[*]}"
  fi
fi

# Docker's build cache otherwise scales with the disk, up to terabytes. An existing file is kept.
daemon="${XDG_CONFIG_HOME:-$HOME/.config}/docker/daemon.json"
if [[ ! -e $daemon ]]; then
  dot_log "cap Docker's build cache at 20GB"
  if [[ $DOT_DRY_RUN != 1 ]]; then
    mkdir -p "$(dirname "$daemon")"
    echo '{ "builder": { "gc": { "enabled": true, "defaultMaxUsedSpace": "20GB" } } }' >"$daemon"
    # Running containers would stop with the daemon, so then it waits for the next restart.
    if systemctl --user is-active --quiet docker.service; then
      if [[ -z $(docker ps -q 2>/dev/null) ]]; then systemctl --user restart docker.service || failed=1
      else dot_warn "restart Docker to apply the build cache cap"; fi
    fi
  fi
fi

# Rootless Docker for this user. A Docker that already answers is left as it is.
if ! docker info >/dev/null 2>&1; then
  if [[ $DOT_DRY_RUN == 1 ]]; then
    dot_log "would set up rootless Docker"
  elif ! dot_have dockerd-rootless.sh; then
    dot_warn "dockerd-rootless.sh is missing; Docker is not set up"
    failed=1
  else
    me=$(id -un)
    for f in /etc/subuid /etc/subgid; do
      grep -q "^$me:" "$f" 2>/dev/null || {
        flag=--add-subuids; [[ $f == */subgid ]] && flag=--add-subgids
        sudo usermod "$flag" 100000-165535 "$me"
      }
    done
    # Let containers have CPU and IO limits, not only memory.
    # https://rootlesscontaine.rs/getting-started/common/cgroup2/
    if [[ ! -f /etc/systemd/system/user@.service.d/delegate.conf ]]; then
      printf '[Service]\nDelegate=cpu cpuset io memory pids\n' |
        sudo install -D -m 644 /dev/stdin /etc/systemd/system/user@.service.d/delegate.conf
      sudo systemctl daemon-reload
    fi
    sudo systemctl disable --now docker.service docker.socket >/dev/null 2>&1
    dot_log "set up rootless Docker"
    # Docker's own packages set up the user service with this tool; Arch's ships the service itself.
    if dot_have dockerd-rootless-setuptool.sh; then
      dockerd-rootless-setuptool.sh install --force || failed=1
    fi
    systemctl --user daemon-reload
    systemctl --user enable --now docker.service || failed=1
    docker context inspect rootless >/dev/null 2>&1 ||
      docker context create rootless --docker "host=unix:///run/user/$(id -u)/docker.sock" >/dev/null
    docker context use rootless >/dev/null || failed=1
  fi
fi
dot_have gh && ! gh auth status >/dev/null 2>&1 && dot_warn "sign in to GitHub: gh auth login"
exit "$failed"
