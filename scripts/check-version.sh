#!/usr/bin/env bash
# Verify that VERSION is valid SemVer (with optional alpha/beta/pre/canary suffix)
# and >= the highest SemVer git tag.
set -euo pipefail

match_tag=""
while [ $# -gt 0 ]; do
	case "$1" in
		--match-tag)
			if [ $# -lt 2 ]; then
				printf 'error: --match-tag requires an argument\n' >&2
				exit 2
			fi
			match_tag="$2"
			shift 2
			;;
		-h|--help)
			printf 'usage: %s [--match-tag <tag>]\n' "$0"
			exit 0
			;;
		*)
			printf 'error: unknown argument: %s\n' "$1" >&2
			exit 2
			;;
	esac
done

SEMVER_RE='^([0-9]+)\.([0-9]+)\.([0-9]+)(-(alpha|beta|pre|canary)(\.[0-9A-Za-z-]+)?)?$'

repo_root="$(git rev-parse --show-toplevel)"
version_file="$repo_root/VERSION"

if [ ! -f "$version_file" ]; then
	printf 'error: VERSION file not found at %s\n' "$version_file" >&2
	exit 1
fi

version="$(tr -d '[:space:]' < "$version_file")"
if ! [[ "$version" =~ $SEMVER_RE ]]; then
	printf 'error: invalid VERSION %q (expected MAJOR.MINOR.PATCH[-(alpha|beta|pre|canary)[.<id>]])\n' "$version" >&2
	exit 1
fi
ver_maj=$((10#${BASH_REMATCH[1]}))
ver_min=$((10#${BASH_REMATCH[2]}))
ver_pat=$((10#${BASH_REMATCH[3]}))
ver_pre="${BASH_REMATCH[4]:-}"
ver_pre="${ver_pre#-}"

changelog_file="$repo_root/docs/changelog/$version.md"
if [ ! -f "$changelog_file" ] || [ -z "$(tr -d '[:space:]' < "$changelog_file")" ]; then
	printf 'error: missing or empty changelog file: docs/changelog/%s.md\n' "$version" >&2
	exit 1
fi

# Returns 0 if prerelease string A > B under SemVer 2.0.0 rules.
prerelease_gt() {
	local a="$1" b="$2"
	if [ "$a" = "$b" ]; then
		return 1
	fi
	if [ -z "$a" ]; then
		return 0
	fi
	if [ -z "$b" ]; then
		return 1
	fi
	local -a pa pb
	IFS='.' read -r -a pa <<< "$a"
	IFS='.' read -r -a pb <<< "$b"
	local len=${#pa[@]}
	if [ ${#pb[@]} -lt "$len" ]; then
		len=${#pb[@]}
	fi
	local i ia ib a_num b_num
	for ((i = 0; i < len; i++)); do
		ia="${pa[$i]}"
		ib="${pb[$i]}"
		if [ "$ia" = "$ib" ]; then
			continue
		fi
		a_num=0
		b_num=0
		[[ "$ia" =~ ^[0-9]+$ ]] && a_num=1
		[[ "$ib" =~ ^[0-9]+$ ]] && b_num=1
		if [ "$a_num" -eq 1 ] && [ "$b_num" -eq 1 ]; then
			[ $((10#$ia)) -gt $((10#$ib)) ]
			return
		fi
		if [ "$a_num" -eq 1 ]; then
			return 1
		fi
		if [ "$b_num" -eq 1 ]; then
			return 0
		fi
		[[ "$ia" > "$ib" ]]
		return
	done
	[ ${#pa[@]} -gt ${#pb[@]} ]
}

# Returns 0 if version A > version B under SemVer 2.0.0 rules.
semver_gt() {
	local a_maj=$1 a_min=$2 a_pat=$3 a_pre=$4
	local b_maj=$5 b_min=$6 b_pat=$7 b_pre=$8
	if [ "$a_maj" -ne "$b_maj" ]; then
		[ "$a_maj" -gt "$b_maj" ]
		return
	fi
	if [ "$a_min" -ne "$b_min" ]; then
		[ "$a_min" -gt "$b_min" ]
		return
	fi
	if [ "$a_pat" -ne "$b_pat" ]; then
		[ "$a_pat" -gt "$b_pat" ]
		return
	fi
	prerelease_gt "$a_pre" "$b_pre"
}

if [ -n "$match_tag" ]; then
	norm_tag="${match_tag#v}"
	if ! [[ "$norm_tag" =~ $SEMVER_RE ]]; then
		printf 'error: invalid tag %q (expected [v]MAJOR.MINOR.PATCH[-(alpha|beta|pre|canary)[.<id>]])\n' "$match_tag" >&2
		exit 1
	fi
	if [ "$norm_tag" != "$version" ]; then
		printf 'error: tag %q does not match VERSION %q\n' "$match_tag" "$version" >&2
		exit 1
	fi
fi

highest_tag=""
hi_maj=0
hi_min=0
hi_pat=0
hi_pre=""

while IFS= read -r tag; do
	[ -n "$tag" ] || continue
	norm="${tag#v}"
	if [[ "$norm" =~ $SEMVER_RE ]]; then
		t_maj=$((10#${BASH_REMATCH[1]}))
		t_min=$((10#${BASH_REMATCH[2]}))
		t_pat=$((10#${BASH_REMATCH[3]}))
		t_pre="${BASH_REMATCH[4]:-}"
		t_pre="${t_pre#-}"
		if [ -z "$highest_tag" ] || semver_gt "$t_maj" "$t_min" "$t_pat" "$t_pre" "$hi_maj" "$hi_min" "$hi_pat" "$hi_pre"; then
			highest_tag="$tag"
			hi_maj=$t_maj
			hi_min=$t_min
			hi_pat=$t_pat
			hi_pre="$t_pre"
		fi
	fi
done < <(git tag -l)

if [ -z "$highest_tag" ]; then
	printf 'version ok: VERSION=%s (no SemVer git tags)\n' "$version"
	exit 0
fi

if semver_gt "$hi_maj" "$hi_min" "$hi_pat" "$hi_pre" "$ver_maj" "$ver_min" "$ver_pat" "$ver_pre"; then
	printf 'error: highest git tag %s is ahead of VERSION %s; bump VERSION\n' "$highest_tag" "$version" >&2
	exit 1
fi

printf 'version ok: VERSION=%s >= highest tag %s\n' "$version" "$highest_tag"
