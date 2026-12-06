#!/bin/bash
# Double-click to install. Asks for the Mac password once.
SRC="$(cd "$(dirname "$0")" && pwd)"
FLAGDIR="$HOME/Library/Application Support/ClaudeLidAwake"
mkdir -p "$FLAGDIR"
echo "Installing the Latte Night background helper (needs your Mac password)..."
sudo mkdir -p /usr/local/libexec
sed "s|__FLAGDIR__|$FLAGDIR|" "$SRC/watch.sh" > /tmp/claude-lid-awake.sh
sudo install -o root -g wheel -m 755 /tmp/claude-lid-awake.sh /usr/local/libexec/claude-lid-awake.sh
rm -f /tmp/claude-lid-awake.sh
[ -f "$FLAGDIR/enabled" ] && mv "$FLAGDIR/enabled" "$FLAGDIR/claude"
[ -f "$FLAGDIR/gpt" ] || [ -f "$FLAGDIR/claude" ] || touch "$FLAGDIR/claude"
sudo tee /Library/LaunchDaemons/com.elyagol.claude-lid-awake.plist >/dev/null <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.elyagol.claude-lid-awake</string>
  <key>ProgramArguments</key><array><string>/usr/local/libexec/claude-lid-awake.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict></plist>
PL
sudo chown root:wheel /Library/LaunchDaemons/com.elyagol.claude-lid-awake.plist
sudo chmod 644 /Library/LaunchDaemons/com.elyagol.claude-lid-awake.plist
sudo launchctl bootout system/com.elyagol.claude-lid-awake 2>/dev/null
sudo launchctl bootstrap system /Library/LaunchDaemons/com.elyagol.claude-lid-awake.plist
echo "Done. You can close this window."
