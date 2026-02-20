#!/bin/bash
# Goombies Installation Script
# Installs goombies CLI to ~/.local/bin/

set -e

INSTALL_DIR="${HOME}/.local/bin/goombies"
BIN_DIR="${HOME}/.local/bin"

echo "=== Installing Goombies ==="
echo ""

# Check dependencies
echo "Checking dependencies..."
MISSING=()

for cmd in git tmux jq curl; do
    if ! command -v "$cmd" &> /dev/null; then
        MISSING+=("$cmd")
    fi
done

if ! command -v yq &> /dev/null; then
    MISSING+=("yq")
fi

if [ ${#MISSING[@]} -gt 0 ]; then
    echo ""
    echo "WARNING: Missing dependencies: ${MISSING[*]}"
    echo ""
    echo "Install with:"
    echo "  brew install ${MISSING[*]}"
    echo ""
    read -p "Continue installation anyway? [y/N] " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Installation cancelled."
        exit 1
    fi
fi

# Optional: docker
if ! command -v docker &> /dev/null; then
    echo "NOTE: Docker not found. Database features will not work."
fi

echo ""

# Create directories
echo "Creating directories..."
mkdir -p "$INSTALL_DIR"/{bin,lib/{core,integrations,database},templates}
mkdir -p "$BIN_DIR"

# Determine source directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Copy files
echo "Copying files..."
cp -r "$SCRIPT_DIR/bin/"* "$INSTALL_DIR/bin/"
cp -r "$SCRIPT_DIR/lib/"* "$INSTALL_DIR/lib/"
cp -r "$SCRIPT_DIR/templates/"* "$INSTALL_DIR/templates/"

# Make executable
chmod +x "$INSTALL_DIR/bin/goombies"

# Create symlink
echo "Creating symlink..."
ln -sf "$INSTALL_DIR/bin/goombies" "$BIN_DIR/goombies"

echo ""
echo "=== Installation Complete ==="
echo ""
echo "Goombies installed to: $INSTALL_DIR"
echo "Symlink created at: $BIN_DIR/goombies"
echo ""

# Check if ~/.local/bin is in PATH
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    echo "WARNING: $BIN_DIR is not in your PATH"
    echo ""
    echo "Add to your shell profile (~/.bashrc or ~/.zshrc):"
    echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
    echo ""
fi

echo "Usage:"
echo "  goombies --help           # Show help"
echo "  goombies init             # Create config in current directory"
echo "  goombies run <TASK_ID>    # Run workers for a task"
echo ""
echo "See: https://github.com/rberg27/goombies"
