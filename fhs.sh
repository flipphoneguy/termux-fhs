#!/data/data/com.termux/files/usr/bin/bash
# Adds standard Linux paths (/lib, /usr, /tmp, ...) to Android's root fs, pointing into Termux.
# Usage: fhs.sh [status|apply|undo]   (apply and undo need root)
set -euo pipefail

P=/data/data/com.termux/files/usr

# Every change this repo makes to / or /system lives here, nowhere else.
# Format: type path target label-from
#   link: symlink path -> target
#   dir:  plain directory (target is -), only removed by undo if empty
#   label-from: existing path whose SELinux label gets copied
ENTRIES="
# glibc loader and libs, so downloaded glibc binaries run without patching
link /lib $P/glibc/lib /bin
# #!/usr/bin/env and other /usr paths without termux-exec
link /usr $P /bin
# tools that hardcode /tmp
link /tmp $P/tmp /bin
# #!/bin/bash without termux-exec
link /system/bin/bash $P/bin/bash /system/bin/env
# DNS for anything not using Android's resolver (Bun, static Go, glibc)
link /system/etc/resolv.conf $P/etc/resolv.conf /system/etc
# CA bundle where glibc, Go and Rust tools look for it
dir  /system/etc/ssl - /system/etc
dir  /system/etc/ssl/certs - /system/etc
link /system/etc/ssl/certs/ca-certificates.crt $P/etc/tls/cert.pem /system/etc
"

entries() { grep -Ev '^[[:space:]]*(#|$)' <<<"$ENTRIES"; }

state() {
	local type=$1 path=$2 target=$3
	if [ "$type" = dir ] && [ -d "$path" ] && [ ! -L "$path" ]; then
		echo ok
	elif [ "$type" = link ] && [ -L "$path" ] && [ "$(readlink "$path")" = "$target" ]; then
		echo ok
	elif [ -e "$path" ] || [ -L "$path" ]; then
		echo conflict
	else
		echo missing
	fi
}

need_root() {
	[ "$(id -u)" = 0 ] || { echo "run as root: sudo $0 $1" >&2; exit 1; }
}

remount_rw() {
	/system/bin/mount -o remount,rw /
	trap '/system/bin/mount -o remount,ro / || echo "warning: / is still mounted rw" >&2' EXIT
}

status() {
	local type path target ref s
	while read -r type path target ref; do
		s=$(state "$type" "$path" "$target")
		printf '%-9s %s' "$s" "$path"
		[ "$type" = link ] && printf ' -> %s' "$target"
		[ "$s" = conflict ] && printf '  (something else is there: %s)' "$(ls -ldZ "$path" 2>&1)"
		[ "$type" = link ] && [ ! -e "$target" ] && printf '  (target does not exist)'
		echo
	done < <(entries)
}

apply() {
	need_root apply
	remount_rw
	local type path target ref
	while read -r type path target ref; do
		case $(state "$type" "$path" "$target") in
		ok) echo "ok        $path" ;;
		conflict) echo "skipped   $path (something else is there)" >&2 ;;
		missing)
			if [ "$type" = dir ]; then
				mkdir -m 755 "$path"
			else
				ln -s "$target" "$path"
			fi
			chcon -h "$(stat -c %C "$ref")" "$path"
			echo "created   $path"
			;;
		esac
	done < <(entries)
}

undo() {
	need_root undo
	remount_rw
	local type path target ref
	while read -r type path target ref; do
		if [ "$(state "$type" "$path" "$target")" != ok ]; then
			echo "not ours  $path"
		elif [ "$type" = link ]; then
			rm "$path" && echo "removed   $path"
		elif rmdir "$path" 2>/dev/null; then
			echo "removed   $path"
		else
			echo "kept      $path (not empty)"
		fi
	done < <(entries | tac)
}

case ${1:-status} in
status) status ;;
apply) apply ;;
undo) undo ;;
*) echo "usage: $0 [status|apply|undo]" >&2; exit 1 ;;
esac
