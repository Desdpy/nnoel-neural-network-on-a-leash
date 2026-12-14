#!/usr/bin/env bash
# Start Nnoel with Docker Compose — pulls the prebuilt image (docker-compose.yml)
set -e

RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Check that Docker is installed
if ! command -v docker &>/dev/null; then
  echo -e "${RED}Error: Docker is not installed.${NC}"
  echo ""
  echo "Install it for your distribution:"
  echo ""
  echo "  Ubuntu / Debian:"
  echo "    sudo apt update && sudo apt install -y docker.io"
  echo "    sudo systemctl enable --now docker"
  echo ""
  echo "  Fedora:"
  echo "    sudo dnf install -y docker"
  echo "    sudo systemctl enable --now docker"
  echo ""
  echo "  Arch Linux:"
  echo "    sudo pacman -S docker"
  echo "    sudo systemctl enable --now docker"
  echo ""
  echo "  openSUSE:"
  echo "    sudo zypper install -y docker"
  echo "    sudo systemctl enable --now docker"
  echo ""
  echo "Then re-run this script."
  exit 1
fi

# Check that the Docker daemon is running and accessible
if ! docker info &>/dev/null; then
  echo -e "${RED}Error: Cannot connect to Docker daemon.${NC}"
  echo ""
  echo "If the daemon is not running, start it:"
  echo "  sudo systemctl start docker"
  echo ""
  echo "If you lack permissions, add your user to the docker group:"
  echo "  sudo usermod -aG docker $USER"
  echo "  (then log out and back in)"
  exit 1
fi

# Detect Docker Compose v2 (plugin) vs v1 (standalone binary)
if docker compose version &>/dev/null; then
  COMPOSE="docker compose"
elif command -v docker-compose &>/dev/null; then
  echo -e "${YELLOW}Using 'docker-compose' (consider upgrading to Compose v2).${NC}"
  COMPOSE="docker-compose"
else
  echo -e "${RED}Error: Docker Compose not found.${NC}"
  echo "Install it: https://docs.docker.com/compose/install/"
  exit 1
fi

# --- Config pre-flight -------------------------------------------------
# The compose files bind-mount ./config.toml onto /app/config.toml, and
# Docker creates a missing bind source as a *root-owned directory* — while
# the image has a regular FILE at that path, so the mount is rejected before
# the container's entrypoint ever runs (measured 2026-12-14, Docker 29.8.1 /
# Compose v5.5.1):
#
#   Error response from daemon: ... error mounting ".../config.toml" to
#   rootfs at "/app/config.toml": not a directory: Are you trying to mount a
#   directory onto a file (or vice-versa)?
#
# The raw daemon error is what a first-time user sees, so handle it here:
# ./data and ./plugins are directories on both sides and Docker creating
# them is harmless, but config.toml has to be a file.
if [ -d config.toml ]; then
  echo -e "${RED}Error: ./config.toml is a directory, not a file.${NC}"
  echo ""
  echo "That is what Docker auto-creates when the file was missing on the"
  echo "first run, and a bind mount cannot shadow a file with a directory."
  echo "Remove it, then create the real file:"
  echo ""
  echo "  rmdir config.toml && cp config.example.toml config.toml"
  echo ""
  echo "(rmdir only succeeds on an empty dir. If it is not empty, look inside"
  echo "before deleting — a plain 'cp x config.toml' with the directory present"
  echo "lands a copy at config.toml/x rather than creating the file.)"
  exit 1
fi
if [ ! -f config.toml ]; then
  echo "No ./config.toml — creating one from config.example.toml."
  echo "It holds defaults (no websites, llama at localhost:11434); edit it and"
  echo "run 'docker compose restart' to apply — no rebuild needed."
  cp config.example.toml config.toml
fi

echo "Starting Nnoel..."
$COMPOSE up
