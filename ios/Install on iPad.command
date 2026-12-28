#!/bin/zsh
# Run from Finder as well as Terminal. Use the same project on each refresh.
cd -- "${0:A:h}" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
exec python3 -E -s ./install.py
