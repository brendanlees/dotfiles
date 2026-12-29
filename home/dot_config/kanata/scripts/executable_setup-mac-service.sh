#!/bin/bash
# Kanata Auto-Start Setup Script

set -euo pipefail

echo "🔧 Setting up Kanata auto-start service..."
echo ""

# kanata sends keys through the VirtualHIDDevice daemon that Karabiner-Elements 17
# runs. This script does not start Karabiner's daemons; it only checks that one is up.
echo "0. Checking Karabiner VirtualHIDDevice daemon (prerequisite)..."
VHID_DAEMON="/Library/Application Support/org.pqrs/Karabiner-DriverKit-VirtualHIDDevice/Applications/Karabiner-VirtualHIDDevice-Daemon.app/Contents/MacOS/Karabiner-VirtualHIDDevice-Daemon"
if ! pgrep -f "$VHID_DAEMON" > /dev/null 2>&1; then
    echo "   ⚠️  Karabiner VirtualHIDDevice daemon is not running."
    echo "      Install Karabiner-Elements 17 or later: brew install --cask karabiner-elements"
    echo "      If it is already installed and older than 17, upgrade it as described in the README."
    echo "      Then enable \"Karabiner-Elements Privileged Daemons v3\" under Background App Activity"
    echo "      in System Settings, and run this script again."
    exit 1
fi
echo "   ✓ Karabiner VirtualHIDDevice daemon is running"
echo ""

# Stop any running kanata instances
echo "1. Stopping any running kanata instances..."
sudo pkill kanata 2>/dev/null || echo "   No running instances found"
echo ""

# Unload existing service if it exists
echo "2. Unloading existing service (if any)..."
sudo launchctl bootout system/xbxd.kanata 2>/dev/null || echo "   No existing service found"
echo ""

# Remove old symlink if it exists
echo "3. Cleaning up old symlinks..."
sudo rm -f /Library/LaunchDaemons/xbxd.kanata.plist
echo ""

# Create log directory
echo "4. Creating log directory..."
sudo mkdir -p /Library/Logs/Kanata
echo "   ✓ Created /Library/Logs/Kanata"
echo ""

# Create symlink
echo "5. Creating symlink to LaunchDaemons..."
sudo ln -sf "$HOME/.config/kanata/xbxd.kanata.plist" /Library/LaunchDaemons/xbxd.kanata.plist
echo "   ✓ Symlinked plist file"
echo ""

# Set proper ownership
echo "6. Setting proper ownership..."
sudo chown root:wheel /Library/LaunchDaemons/xbxd.kanata.plist
echo "   ✓ Ownership set to root:wheel"
echo ""

# Bootstrap the service (modern way)
echo "7. Loading service with launchctl bootstrap..."
sudo launchctl bootstrap system /Library/LaunchDaemons/xbxd.kanata.plist
echo "   ✓ Service loaded"
echo ""

# Enable the service
echo "8. Enabling service..."
sudo launchctl enable system/xbxd.kanata
echo "   ✓ Service enabled"
echo ""

# Start the service
echo "9. Starting service..."
sudo launchctl kickstart -k system/xbxd.kanata
echo "   ✓ Service started"
echo ""

# Verify it's running
echo "10. Verifying service status..."
if grep -q xbxd.kanata <<<"$(sudo launchctl list)"; then
    echo "   ✓ Service is running!"
    echo ""
    sudo launchctl list | grep xbxd.kanata
else
    echo "   ⚠️  Service not found in list"
    echo "   Check logs: sudo tail -f /Library/Logs/Kanata/kanata.err.log"
fi

echo ""
echo "✅ Setup complete!"
echo ""
kanata_bin=$(readlink -f /opt/homebrew/bin/kanata 2>/dev/null || echo /opt/homebrew/bin/kanata)
echo "📝 Next steps:"
echo "   1. Grant kanata both Input Monitoring and Accessibility in System Settings"
echo "      Settings > Privacy & Security > Input Monitoring, and > Accessibility"
echo "      Add this resolved path, not the /opt/homebrew/bin symlink:"
echo "        $kanata_bin"
echo "      Grant both again after every kanata upgrade."
echo "      Do not give Accessibility to Karabiner-Core-Service: it takes over the keyboard."
echo ""
echo "   2. Restart kanata after granting: sudo launchctl kickstart -k system/xbxd.kanata"
echo ""
echo "   3. Test your homerow mods and function keys"
echo ""
echo "   4. Check logs if something doesn't work:"
echo "      sudo tail -f /Library/Logs/Kanata/kanata.err.log"
echo ""
