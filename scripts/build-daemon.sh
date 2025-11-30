#!/bin/bash
# Build and install complere-proxy daemon
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROXY_DIR="$(dirname "$SCRIPT_DIR")/proxy"
INSTALL_DIR="${HOME}/.local/bin"
BINARY_NAME="complere-proxy"

# Check Go is installed
if ! command -v go &> /dev/null; then
    echo "error: go is not installed" >&2
    echo "install Go 1.21+ from https://go.dev/dl/" >&2
    exit 1
fi

# Check Go version
GO_VERSION=$(go version | grep -oP 'go\d+\.\d+' | head -1)
GO_MAJOR=$(echo "$GO_VERSION" | cut -d. -f1 | tr -d 'go')
GO_MINOR=$(echo "$GO_VERSION" | cut -d. -f2)
if [[ "$GO_MAJOR" -lt 1 ]] || [[ "$GO_MAJOR" -eq 1 && "$GO_MINOR" -lt 21 ]]; then
    echo "error: go 1.21+ required, found $GO_VERSION" >&2
    exit 1
fi

# Create install directory
mkdir -p "$INSTALL_DIR"

# Build
echo "building ${BINARY_NAME}..."
cd "$PROXY_DIR"
go build -trimpath -ldflags="-s -w" -o "${INSTALL_DIR}/${BINARY_NAME}" .

# Verify
if [[ ! -x "${INSTALL_DIR}/${BINARY_NAME}" ]]; then
    echo "error: build failed, binary not found" >&2
    exit 1
fi

echo "installed: ${INSTALL_DIR}/${BINARY_NAME}"
echo "ensure ${INSTALL_DIR} is in your PATH"
