cd /Users/michael/git/VolumeControl
osascript -e 'tell application "VolumeControl" to quit' 2>/dev/null || true
sudo mkdir -p /Applications/Utilities
sudo rm -rf /Applications/Utilities/VolumeControl.app
sudo ditto build/VolumeControl.app /Applications/Utilities/VolumeControl.app
sudo chown -R "$(id -un)" /Applications/Utilities/VolumeControl.app
rm -rf /Applications/VolumeControl.app
open /Applications/Utilities/VolumeControl.app