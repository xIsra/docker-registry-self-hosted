#!/bin/bash
# Local install - runs install.sh directly
# For remote install use: curl -sSL https://raw.githubusercontent.com/YOUR_USER/docker-registry-self-hosted-vm/main/install.sh | sudo bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec sudo bash "$SCRIPT_DIR/install.sh"
