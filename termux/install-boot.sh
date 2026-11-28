#!/data/data/com.termux/files/usr/bin/bash
set -eu
# Upgrade the old boot command on existing installations, including after git pull.
hook="$HOME/.termux/boot/15-places"
runner="$HOME/.local/bin/places"
mkdir -p "$(dirname "$hook")"
temp="$(mktemp "$hook.XXXXXX")"
printf '#!/data/data/com.termux/files/usr/bin/bash\nexec bash %q boot\n' "$runner" > "$temp"
chmod 700 "$temp"
mv "$temp" "$hook"
