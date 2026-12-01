BiliMusic for Linux

Requirements: a graphical desktop, Java 17+, FFmpeg, and a Chinese font.
Ubuntu/Debian:
  sudo apt install openjdk-17-jre ffmpeg fonts-noto-cjk libsecret-tools

Start:
  ./bilimusic.sh

Add to the applications menu:
  ./install.sh

Login credentials use Secret Service (GNOME Keyring or another compatible desktop keyring).
Without secret-tool or an unlocked keyring, login works for the current session.
Library and preferences: ~/.bilimusic
Override the data folder with BILIMUSIC_DATA_DIR.
A desktop-lyrics window needs a compositor that supports transparency.

Linux GUI and keyring behavior need testing on a real Linux desktop.
