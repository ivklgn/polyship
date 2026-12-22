#!/bin/sh
# Install polyship on macOS or Linux:
#   sh install.sh  (download this file first, as shown in README.md)
# Run it again to update. POLYSHIP_VERSION=vX.Y.Z picks a release (default: latest), also to go back.
# POLYSHIP_INSTALL_DIR picks the directory of the command (default: ~/.local/bin).
# POLYSHIP_BASE_URL replaces the release download URL, for a fork or a local build (file:///path/to/dir).
# The release goes to ${XDG_DATA_HOME:-~/.local/share}/polyship/<version>/; nothing is written into a repository.
set -eu

# The whole script is one function, so a download cut in the middle runs nothing.
main() {
	repo=ivklgn/polyship
	dir=${POLYSHIP_INSTALL_DIR:-$HOME/.local/bin}
	data=${XDG_DATA_HOME:-$HOME/.local/share}/polyship
	version=${POLYSHIP_VERSION:-latest}
	for c in bash perl git curl tar cmp; do command -v "$c" >/dev/null 2>&1 || fail "$c is required"; done
	command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || fail "install sha256sum or shasum"

	if [ -n "${POLYSHIP_BASE_URL:-}" ]; then
		base=$POLYSHIP_BASE_URL
	elif [ "$version" = latest ]; then
		base=https://github.com/$repo/releases/latest/download
	else
		base=https://github.com/$repo/releases/download/$version
	fi
	file=polyship.tar.gz

	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	echo "Downloading $base/$file"
	curl -fsSL -o "$tmp/$file" "$base/$file" || fail "download failed; is there a release at https://github.com/$repo/releases?"
	curl -fsSL -o "$tmp/checksums.txt" "$base/checksums.txt" || fail "cannot download checksums.txt"

	want=$(awk -v f="$file" '$2 == f { print $1 }' "$tmp/checksums.txt")
	if command -v sha256sum >/dev/null 2>&1; then
		got=$(sha256sum "$tmp/$file" | cut -d' ' -f1)
	else
		got=$(shasum -a 256 "$tmp/$file" | cut -d' ' -f1)
	fi
	[ -n "$want" ] && [ "$want" = "$got" ] || fail "checksum mismatch for $file"

	mkdir "$tmp/release"
	tar -xzf "$tmp/$file" -C "$tmp/release"
	v=$(perl -0777 -ne 'print $1 if /\A((?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2})\n?\z/' < "$tmp/release/VERSION") ||
		fail "$file has no VERSION"
	[ -n "$v" ] ||
		fail "$file has a bad VERSION"
	[ "$version" = latest ] || [ "$version" = "v$v" ] || fail "expected $version, got v$v"
	case $data in /*) ;; *) fail "use an absolute XDG_DATA_HOME" ;; esac
	case $dir in /*) ;; *) fail "use an absolute POLYSHIP_INSTALL_DIR" ;; esac
	[ ! -d "$dir/polyship" ] || fail "$dir/polyship is a directory"
	[ ! -e "$dir/polyship" ] || [ -L "$dir/polyship" ] || fail "move the existing file $dir/polyship first"

	# Allow rollback to releases from before adapters, logs or skill checks.
	files='VERSION LICENSE README.md bin/polyship bin/ship.sh bin/merge.sh bin/lib.sh lab/recover.sh'
	case $v in
		0.1.*) ;;
		0.[234].*) files="$files bin/agents.sh" ;;
		0.[56].*) files="$files bin/agents.sh bin/logs.sh bin/logs.pl" ;;
		*) files="$files bin/agents.sh bin/logs.sh bin/logs.pl bin/review.pl" ;;
	esac
	validate "$tmp/release"
	[ ! -L "$data/$v" ] || fail "$data/$v is a symlink"
	mkdir -p "$data" "$dir"
	if [ ! -d "$data/$v" ]; then
		stage=$(mktemp -d "$data/.$v.XXXXXX")
		trap 'rm -rf "$tmp" "$stage"' EXIT
		cp -R "$tmp/release/." "$stage/"
		check_version "$stage"
		# A concurrent installer may have already published this version.
		perl -e 'exit !rename($ARGV[0],$ARGV[1])' "$stage" "$data/$v" ||
			[ -d "$data/$v" ] || fail "cannot install $v"
	fi
	# Never edit a version that a running ship may still use.
	validate "$data/$v"
	for item in $files; do
		cmp -s "$tmp/release/$item" "$data/$v/$item" || fail "$data/$v/$item differs from the release"
	done
	check_version "$data/$v"
	link="$dir/.polyship.tmp.$$"
	ln -s "$data/$v/bin/polyship" "$link"
	if ! perl -e 'exit !rename($ARGV[0],$ARGV[1])' "$link" "$dir/polyship"; then
		rm -f "$link"
		fail "cannot replace $dir/polyship"
	fi
	echo "Installed $reported to $dir/polyship"

	case ":$PATH:" in
	*":$dir:"*) ;;
	*) echo "Add $dir to PATH in this terminal and your shell profile (zsh: ~/.zshrc):"
	   echo "export PATH=\"$dir:\$PATH\"" ;;
	esac
	command -v wt >/dev/null 2>&1 || echo "polyship needs Worktrunk: brew install worktrunk && wt config shell install"
}

validate() {
	for item in bin lab $files; do
		[ ! -L "$1/$item" ] || fail "unexpected symlink: $1/$item"
	done
	for item in $files; do
		[ -f "$1/$item" ] && [ -r "$1/$item" ] || fail "missing or unreadable: $1/$item"
	done
	for item in bin/polyship bin/merge.sh bin/ship.sh lab/recover.sh; do
		[ -x "$1/$item" ] || fail "cannot execute $1/$item"
	done
}

check_version() {
	reported=$("$1/bin/polyship" --version) || fail "cannot run $1/bin/polyship"
	[ "$reported" = "polyship $v" ] || fail "unexpected version: $reported"
}

fail() {
	echo "polyship install: $1" >&2
	exit 1
}

main "$@"
