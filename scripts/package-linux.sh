#!/bin/bash
# Builds the Linux release tarball from a compiled binary and the libraries it links against.
# Usage (from the repository root): scripts/package-linux.sh path/to/ringracerse [output-dir]
set -e
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$(readlink -f "$1")"
OUT="$(mkdir -p "${2:-dist}" && cd "${2:-dist}" && pwd)"
STAGE="$(mktemp -d)"
P="$STAGE/RingRacersE"
mkdir -p "$P/lib" "$P/licenses"
cp "$BIN" "$P/ringracerse" && chmod +x "$P/ringracerse"

# NOT bundled: glibc, video drivers (GL/EGL/drm/gbm), system X11/wayland/xcb, libstdc++/libgcc_s
# (new video drivers need the system one, which is always newer), ALSA, D-Bus, zlib.
SKIP_LIBS='^(libc|libm|libdl|libpthread|librt|libresolv|libutil|ld-linux.*|linux-vdso|libstdc\+\+|libgcc_s|libGL.*|libEGL|libGLX|libGLdispatch|libOpenGL|libdrm|libgbm|libX.*|libxcb.*|libwayland.*|libxkbcommon|libasound|libdbus-1|libsystemd|libudev|libexpat|libz)\.so'
ldd "$P/ringracerse" | awk '/=> \//{print $1" "$3}' | while read -r NAME LIBPATH; do
	echo "$NAME" | grep -Eq "$SKIP_LIBS" && continue
	cp -L "$LIBPATH" "$P/lib/"
	# license of the Debian package that ships it
	PKG=$(dpkg -S "$(readlink -f "$LIBPATH")" 2>/dev/null | head -1 | cut -d: -f1)
	[ -z "$PKG" ] && PKG=$(dpkg -S "$LIBPATH" 2>/dev/null | head -1 | cut -d: -f1)
	[ -n "$PKG" ] && [ -f "/usr/share/doc/$PKG/copyright" ] && cp "/usr/share/doc/$PKG/copyright" "$P/licenses/$PKG.txt"
done
mkdir -p "$P/licenses/RingRacers"
cp "$REPO/LICENSE" "$REPO/LICENSE-3RD-PARTY.txt" "$P/licenses/RingRacers/"
cp "$REPO/srb2.png" "$P/icon.png"   # official game icon (256x256)

# ---------- shared part: where the official game data is ----------
FINDDATA='find_data() {
	# 1) bios.pk3 next to Ring Racers E  2) the official Flatpak (user or system install)
	if [ -f "$D/bios.pk3" ]; then echo "$D"; return; fi
	B=$(find -L "$HOME/.local/share/flatpak/app/org.kartkrew.RingRacers" /var/lib/flatpak/app/org.kartkrew.RingRacers \
		-maxdepth 9 -name bios.pk3 2>/dev/null | sort | head -1)
	[ -n "$B" ] && dirname "$B"
}'

cat > "$P/RingRacersE.sh" <<EOF
#!/bin/sh
# Ring Racers E 2.4E (Linux). Double-click it or run: ./RingRacersE.sh
D="\$(dirname "\$(readlink -f "\$0")")"
export LD_LIBRARY_PATH="\$D/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
$FINDDATA
if [ -z "\$RINGRACERSWADDIR" ]; then
	W=\$(find_data)
	if [ -z "\$W" ]; then
		M="Ring Racers 2.4 (the official game) was not found. Double-click '1 - Install Ring Racers E': it can download it for you."
		echo "\$M"
		if command -v zenity >/dev/null 2>&1; then zenity --error --text="\$M" 2>/dev/null
		elif command -v kdialog >/dev/null 2>&1; then kdialog --error "\$M" 2>/dev/null
		elif command -v xmessage >/dev/null 2>&1; then xmessage "\$M" 2>/dev/null
		fi
		exit 1
	fi
	export RINGRACERSWADDIR="\$W"
fi
cd "\$D" && exec "\$D/ringracerse" "\$@"
EOF

cat > "$P/OpenGameFolder.sh" <<'EOF'
#!/bin/sh
# Opens the Ring Racers E folder: addons (mods), logs, settings and replays.
H="$HOME/.ringracers"
mkdir -p "$H/addons" "$H/logs"
for a in xdg-open kfmclient dolphin nautilus thunar pcmanfm nemo caja konqueror; do
	if command -v $a >/dev/null 2>&1; then
		[ $a = kfmclient ] && exec kfmclient openURL "$H"
		exec $a "$H"
	fi
done
echo "Open this folder by hand: $H  (it is hidden: press Ctrl+H in the file manager)"
EOF

cat > "$P/update.sh" <<'EOF'
#!/bin/sh
# Automatic updates for Ring Racers E (Linux). The installer turns them on.
# Checks the GitHub release; if the Linux package changed, downloads it and runs its install.sh.
# Your settings, replays and mods in ~/.ringracers are kept. If the game is open, it waits for the next check.
#   sh update.sh        check now
#   sh update.sh --off  turn automatic updates off (running the installer again turns them back on)
REPO=EmmaCoded/RingRacersE
TAG=v2.4E
ASSET=RingRacersE-2.4E-linux-x86_64.tar.gz
DEST="$HOME/Games/RingRacersE"
STAMP="$HOME/.ringracers/.rre_updated"
LOG="$HOME/.ringracers/update.log"
mkdir -p "$HOME/.ringracers"
log() { echo "[$(date '+%Y-%m-%d %H:%M')] $*" >> "$LOG"; }

if [ "$1" = "--off" ]; then
	systemctl --user disable --now ringracerse-update.timer >/dev/null 2>&1
	rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ringracerse-update.timer" \
	      "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ringracerse-update.service" \
	      "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/ringracerse-update.desktop"
	systemctl --user daemon-reload >/dev/null 2>&1
	echo "Automatic updates of Ring Racers E: OFF"
	exit 0
fi

get() { # url, output file ("-" = stdout)
	if command -v curl >/dev/null 2>&1; then curl -fsSL --max-time 1800 -o "$2" "$1"
	else wget -q -T 1800 -O "$2" "$1"; fi
}
# The date of the Linux package in the release (a plain download, no API limits).
URL="https://github.com/$REPO/releases/download/$TAG/$ASSET"
if command -v curl >/dev/null 2>&1; then HEAD=$(curl -fsIL --max-time 60 "$URL" 2>/dev/null)
else HEAD=$(wget -q -S --spider -T 60 "$URL" 2>&1); fi
WHEN=$(printf '%s\n' "$HEAD" | tr -d '\r' | grep -i '^ *last-modified:' | tail -1 | sed 's/^ *[Ll]ast-[Mm]odified: *//')
[ -z "$WHEN" ] && { log "no internet or GitHub did not answer"; exit 0; }
[ "$(cat "$STAMP" 2>/dev/null)" = "$WHEN" ] && exit 0
# is the game running? (compares the real executable of every process, not its command line)
for PR in /proc/[0-9]*; do
	[ "$(readlink "$PR/exe" 2>/dev/null)" = "$DEST/ringracerse" ] && { log "new version ($WHEN) but the game is open: next time"; exit 0; }
done

# every file of the new package is already installed, byte for byte?
same_as_installed() {
	( cd "$1" && find . -type f ) | while IFS= read -r F; do
		cmp -s "$1/$F" "$DEST/$F" || { echo no; break; }
	done | grep -q no && return 1
	return 0
}

T=$(mktemp -d)
if get "$URL" "$T/rre.tar.gz" && tar -xzf "$T/rre.tar.gz" -C "$T"; then
	I=$(find "$T" -name install.sh | head -1)
	if [ -n "$I" ] && same_as_installed "$(dirname "$I")"; then
		echo "$WHEN" > "$STAMP"; log "already up to date ($WHEN)"
	else
		[ -n "$I" ] && RRE_FROM_UPDATER=1 sh "$I" < /dev/null >> "$LOG" 2>&1
		if [ -n "$I" ] && same_as_installed "$(dirname "$I")"; then
			echo "$WHEN" > "$STAMP"; log "UPDATED to the version of $WHEN"
		else
			log "the installer failed"
		fi
	fi
else
	log "the download failed"
fi
rm -rf "$T"
EOF

cat > "$P/install.sh" <<EOF
#!/bin/sh
# Installs Ring Racers E for this user (no password needed). In a terminal:  sh install.sh
O="\$(dirname "\$(readlink -f "\$0")")"
DEST="\$HOME/Games/RingRacersE"
D="\$DEST"
$FINDDATA
if [ -x "\$DEST/ringracerse" ]; then
	echo "Already installed: UPDATING \$DEST (your settings, replays, mods and logs in ~/.ringracers are kept)..."
else
	echo "Installing Ring Racers E to \$DEST ..."
fi
mkdir -p "\$DEST" || exit 1
[ "\$O" = "\$DEST" ] || cp -r "\$O"/. "\$DEST"/ || { echo "ERROR: could not copy the files"; exit 1; }
chmod +x "\$DEST/ringracerse" "\$DEST"/*.sh
APPS="\${XDG_DATA_HOME:-\$HOME/.local/share}/applications"
mkdir -p "\$APPS"
# Desktop folders of this user: the one the system reports plus any Desktop/Escritorio in any capitalization
# (desktop, Desktop, Escritorio...). Never the home folder itself.
rre_desktops() {
	{ xdg-user-dir DESKTOP 2>/dev/null; find "\$HOME" -maxdepth 1 -type d \( -iname desktop -o -iname escritorio \) 2>/dev/null; } | sort -u | while IFS= read -r X; do
		[ -n "\$X" ] && [ "\$X" != "\$HOME" ] && [ -d "\$X" ] && echo "\$X"
	done
}
# Removes EVERY Ring Racers E shortcut (any name, made by any version) from the menu and the desktop folders.
# The numbered launchers of the package ("1 - ...", "2 - ...") are never touched.
rre_clean_shortcuts() {
	for DIR in "\$APPS" "\$HOME/.local/share/applications" \$(rre_desktops); do
		[ -n "\$DIR" ] && [ -d "\$DIR" ] || continue
		for F in "\$DIR"/*.desktop; do
			[ -f "\$F" ] || continue
			case "\$(basename "\$F")" in [0-9]\ -\ *) continue ;; esac
			if grep -qi "ringracerse\|RingRacersE" "\$F" 2>/dev/null; then
				rm -f "\$F" && echo "Removed old shortcut: \$F"
			fi
		done
	done
}
rre_clean_shortcuts
cat > "\$APPS/ringracerse.desktop" <<DESKTOP_END
[Desktop Entry]
Type=Application
Name=Ring Racers E
Comment=Ring Racers E 2.4E
Exec="\$DEST/RingRacersE.sh"
Path=\$DEST
Icon=\$DEST/icon.png
Terminal=false
Categories=Game;ArcadeGame;
DESKTOP_END
# only the "Ring Racers E" shortcut is created (menu + every desktop folder that exists)
chmod +x "\$APPS/ringracerse.desktop"
echo "Created shortcut: \$APPS/ringracerse.desktop"
for DESK in \$(rre_desktops); do
	[ -n "\$DESK" ] && [ -d "\$DESK" ] || continue
	[ -f "\$DESK/ringracerse.desktop" ] && continue
	cp "\$APPS/ringracerse.desktop" "\$DESK/" && chmod +x "\$DESK/ringracerse.desktop" && echo "Created shortcut: \$DESK/ringracerse.desktop"
	gio set "\$DESK/ringracerse.desktop" metadata::trusted true 2>/dev/null
done
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "\$APPS" 2>/dev/null
for k in kbuildsycoca6 kbuildsycoca5 tdebuildsycoca; do command -v \$k >/dev/null 2>&1 && \$k >/dev/null 2>&1; done

# The official game data (bios.pk3 and the rest)
if [ -z "\$(find_data)" ]; then
	echo
	echo "Ring Racers 2.4 (the official game) was not found. Ring Racers E needs its data files."
	if command -v flatpak >/dev/null 2>&1; then
		A=y
		if [ -t 0 ]; then
			printf "Download the official Ring Racers from Flathub now? (about 700 MB, no password needed) [Y/n] "
			read A
		fi
		case "\$A" in
			[nN]*) echo "Skipped. Later you can run:  flatpak install --user flathub org.kartkrew.RingRacers" ;;
			*)
				flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo \\
				&& flatpak install --user -y flathub org.kartkrew.RingRacers \\
				|| echo "ERROR: the download failed. Try again later, or copy bios.pk3 and the data folder to \$DEST" ;;
		esac
	else
		echo "Flatpak is not installed. Either:"
		echo "  - install Flatpak (Debian/Ubuntu/Mint: sudo apt install flatpak) and run this installer again, or"
		echo "  - copy bios.pk3 and the data folder of Ring Racers 2.4 to \$DEST"
	fi
fi
# Automatic updates: check GitHub when the PC starts and every hour (systemd user timer; if there is none, at login)
CFG="\${XDG_CONFIG_HOME:-\$HOME/.config}"
if [ -z "\$RRE_FROM_UPDATER" ]; then
	if systemctl --user show-environment >/dev/null 2>&1; then
		mkdir -p "\$CFG/systemd/user"
		printf '[Unit]\nDescription=Update Ring Racers E\n[Service]\nType=oneshot\nExecStart=/bin/sh %%h/Games/RingRacersE/update.sh\n' > "\$CFG/systemd/user/ringracerse-update.service"
		printf '[Unit]\nDescription=Check for Ring Racers E updates (at start and every hour)\n[Timer]\nOnStartupSec=3min\nOnUnitActiveSec=1h\nPersistent=true\n[Install]\nWantedBy=timers.target\n' > "\$CFG/systemd/user/ringracerse-update.timer"
		systemctl --user daemon-reload && systemctl --user enable --now ringracerse-update.timer >/dev/null 2>&1 \\
			&& AUTO="ON (when the PC starts and every hour)"
	fi
	if [ -z "\$AUTO" ]; then
		mkdir -p "\$CFG/autostart"
		printf '[Desktop Entry]\nType=Application\nName=Ring Racers E updates\nExec=sh -c "sleep 180; sh \\\\"\$DEST/update.sh\\\\""\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n' > "\$CFG/autostart/ringracerse-update.desktop"
		AUTO="ON (every time you log in)"
	fi
	echo
	echo "Automatic updates: \$AUTO. New versions are downloaded and installed by themselves (settings, replays and mods are kept)."
	echo "To turn them off:  sh \$DEST/update.sh --off"
fi
echo
echo "Done. Look for 'Ring Racers E' in the menu (Games) or on the desktop. To remove it later or open the mods folder, use the launchers in \$DEST (\"3 - Open Mods Folder\", \"4 - Uninstall Ring Racers E\")."
echo "If it is not in the menu yet, log out and log in again."
[ -n "\$RRE_PAUSE" ] && { printf "Press Enter to close this window... "; read X; }
EOF

cat > "$P/uninstall.sh" <<'EOF'
#!/bin/sh
# Removes Ring Racers E. Your replays and settings in ~/.ringracers are NOT deleted.
# Double-click "4 - Uninstall Ring Racers E" (in the package folder or in ~/Games/RingRacersE), or in a terminal:  sh uninstall.sh
if [ -t 0 ]; then
	printf "Remove Ring Racers E? Your replays and settings (~/.ringracers) are kept. [y/N] "
	read A
	case "$A" in [yY]*) ;; *) echo "Cancelled."; exit 0 ;; esac
fi
APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
# Desktop folders of this user: the one the system reports plus any Desktop/Escritorio in any capitalization
# (desktop, Desktop, Escritorio...). Never the home folder itself.
rre_desktops() {
	{ xdg-user-dir DESKTOP 2>/dev/null; find "$HOME" -maxdepth 1 -type d \( -iname desktop -o -iname escritorio \) 2>/dev/null; } | sort -u | while IFS= read -r X; do
		[ -n "$X" ] && [ "$X" != "$HOME" ] && [ -d "$X" ] && echo "$X"
	done
}
# Removes EVERY Ring Racers E shortcut (any name, made by any version) from the menu and the desktop folders.
# The numbered launchers of the package ("1 - ...", "2 - ...") are never touched.
rre_clean_shortcuts() {
	for DIR in "$APPS" "$HOME/.local/share/applications" $(rre_desktops); do
		[ -n "$DIR" ] && [ -d "$DIR" ] || continue
		for F in "$DIR"/*.desktop; do
			[ -f "$F" ] || continue
			case "$(basename "$F")" in [0-9]\ -\ *) continue ;; esac
			if grep -qi "ringracerse\|RingRacersE" "$F" 2>/dev/null; then
				rm -f "$F" && echo "Removed old shortcut: $F"
			fi
		done
	done
}
rre_clean_shortcuts
[ -f "$HOME/Games/RingRacersE/update.sh" ] && sh "$HOME/Games/RingRacersE/update.sh" --off
rm -rf "$HOME/Games/RingRacersE"
echo "Ring Racers E was removed. Your replays and settings are still in ~/.ringracers"
echo "The official Ring Racers (Flatpak) was not touched. To remove it too:  flatpak uninstall --user org.kartkrew.RingRacers"
[ -n "$RRE_PAUSE" ] && { printf "Press Enter to close this window... "; read X; }
EOF
chmod +x "$P"/*.sh

# Double-click launchers (no terminal commands needed). %k = where this .desktop file is; if the file manager does not fill it in, they look for the folder under ~ (depth 4).
cat > "$P/1 - Install Ring Racers E.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=1 - Install Ring Racers E
Comment=Installs Ring Racers E (menu and desktop icons) and downloads the official game if you do not have it
Exec=sh -c "d=\\$(dirname \\"\\$0\\"); [ -f \\"\\$d/install.sh\\" ] || d=\\$(dirname \\"\\$(find \\"\\$HOME\\" -maxdepth 4 -name install.sh -path \\"*RingRacersE*\\" 2>/dev/null | head -n 1)\\"); cd \\"\\$d\\" && RRE_PAUSE=1 exec sh ./install.sh" %k
Terminal=true
Icon=system-software-install
Categories=Game;
EOF
cat > "$P/2 - Play Ring Racers E.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=2 - Play Ring Racers E
Comment=Runs Ring Racers E from this folder, without installing
Exec=sh -c "d=\\$(dirname \\"\\$0\\"); [ -f \\"\\$d/install.sh\\" ] || d=\\$(dirname \\"\\$(find \\"\\$HOME\\" -maxdepth 4 -name install.sh -path \\"*RingRacersE*\\" 2>/dev/null | head -n 1)\\"); cd \\"\\$d\\" && exec sh ./RingRacersE.sh" %k
Terminal=false
Icon=applications-games
Categories=Game;
EOF
cat > "$P/3 - Open Mods Folder.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=3 - Open Mods Folder
Comment=Opens ~/.ringracers: addons (mods), logs and settings
Exec=sh -c "d=\\$(dirname \\"\\$0\\"); [ -f \\"\\$d/OpenGameFolder.sh\\" ] || d=\\$(dirname \\"\\$(find \\"\\$HOME\\" -maxdepth 4 -name OpenGameFolder.sh -path \\"*RingRacersE*\\" 2>/dev/null | head -n 1)\\"); cd \\"\\$d\\" && exec sh ./OpenGameFolder.sh" %k
Terminal=false
Icon=folder
Categories=Game;
EOF
cat > "$P/4 - Uninstall Ring Racers E.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=4 - Uninstall Ring Racers E
Comment=Removes Ring Racers E (your settings and replays are kept)
Exec=sh -c "d=\\$(dirname \\"\\$0\\"); [ -f \\"\\$d/uninstall.sh\\" ] || d=\\$(dirname \\"\\$(find \\"\\$HOME\\" -maxdepth 4 -name uninstall.sh -path \\"*RingRacersE*\\" 2>/dev/null | head -n 1)\\"); cd \\"\\$d\\" && RRE_PAUSE=1 exec sh ./uninstall.sh" %k
Terminal=true
Icon=user-trash
Categories=Game;
EOF
chmod +x "$P"/*.desktop

# The same four launchers as plain .sh files (for file managers that do not run .desktop files, e.g. Trinity in Q4OS).
# Install and uninstall reopen themselves inside a terminal window when started by double-click without one.
mkshl() { # name, script, needs-terminal(1/0), extra env
	cat > "$P/$1.sh" <<LAUNCH
#!/bin/sh
# Double-click launcher: $1
D="\$(dirname "\$(readlink -f "\$0")")"
if [ "$3" = 1 ] && [ ! -t 0 ]; then
	for T in x-terminal-emulator konsole gnome-terminal xfce4-terminal mate-terminal lxterminal xterm; do
		command -v \$T >/dev/null 2>&1 || continue
		case \$T in
			gnome-terminal) exec \$T -- sh "\$0" ;;
			xfce4-terminal|mate-terminal) exec \$T -x sh "\$0" ;;
			lxterminal) exec \$T -e "sh '\$0'" ;;
			*) exec \$T -e sh "\$0" ;;
		esac
	done
fi
cd "\$D" && $4 exec sh ./$2
LAUNCH
}
mkshl "1 - Install Ring Racers E" install.sh 1 "RRE_PAUSE=1"
mkshl "2 - Play Ring Racers E" RingRacersE.sh 0 ""
mkshl "3 - Open Mods Folder" OpenGameFolder.sh 0 ""
mkshl "4 - Uninstall Ring Racers E" uninstall.sh 1 "RRE_PAUSE=1"
chmod +x "$P"/*.sh

cat > "$P/README.txt" <<'EOF'
Ring Racers E 2.4E - Linux (x86-64)
===================================
Unofficial PC edition of Dr. Robotnik's Ring Racers 2.4. NOT an official Kart Krew Dev release.
Source code and wiki: https://github.com/EmmaCoded/RingRacersE

Works on: Debian 11+, Ubuntu 20.04+, Linux Mint 20+, Fedora, Q4OS and other distributions
with glibc 2.31 or newer. Renderers on Linux: Software and OpenGL (Legacy GL).

You need the official game data (Ring Racers 2.4). Either:
  - have the official Ring Racers Flatpak installed (its files are used), or
  - copy bios.pk3 and the data folder of Ring Racers 2.4 into this folder.
If neither is found, install.sh offers to download the official Flatpak (no password needed).

Every launcher comes twice: a ".desktop" file and a ".sh" file with the same name. Use whichever your file
manager runs with a double-click (if one is rejected or opens as text, try the other).

INSTALL:    double-click "1 - Install Ring Racers E". It goes to ~/Games/RingRacersE, the menu (Games)
            and the desktop, and downloads the official game if you do not have it.
PLAY:       double-click "2 - Play Ring Racers E" (works from this folder, without installing),
            or use the "Ring Racers E" icon in the menu after installing.
            The first time, the file manager may ask if you trust the launcher: choose "Trust and Launch" / "Run".
            (If double-click does nothing: right-click the file > Properties > Permissions > allow executing.)
Terminal alternative:  sh install.sh   |   ./RingRacersE.sh
MODS FOLDER: double-click "3 - Open Mods Folder".
UNINSTALL:  double-click "4 - Uninstall Ring Racers E" (it asks first), or  sh ~/Games/RingRacersE/uninstall.sh
            Installing creates only the "Ring Racers E" shortcut (menu and desktop); these launchers stay in
            this folder and in ~/Games/RingRacersE.

Settings and replays: ~/.ringracers  (hidden folder: Ctrl+H in the file manager)
GAME FOLDER: "3 - Open Mods Folder" or ./OpenGameFolder.sh
  Mods (.pk3):  ~/.ringracers/addons
  Logs:         ~/.ringracers/logs  (the last one is also ~/.ringracers/latest-log.txt)
Licenses of the bundled libraries: licenses/
EOF

tar -C "$STAGE" -czf "$OUT/RingRacersE-2.4E-linux-x86_64.tar.gz" RingRacersE
echo "Libraries: $(ls "$P/lib" | wc -l) | licenses: $(ls "$P/licenses" | wc -l)"
ls "$P/lib" | tr '\n' ' '; echo
rm -rf "$STAGE"
