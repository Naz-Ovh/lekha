#!/usr/bin/env bash
# Verify that VERSION is valid SemVer and >= the highest SemVer git tag.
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

repo_root="$(git rev-parse --show-toplevel)"
version_file="$repo_root/VERSION"

if [ ! -f "$version_file" ]; then
	printf 'error: VERSION file not found at %s\n' "$version_file" >&2
	exit 1
fi

version="$(tr -d '[:space:]' < "$version_file")"
if ! [[ "$version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
	printf 'error: invalid VERSION %q (expected MAJOR.MINOR.PATCH)\n' "$version" >&2
	exit 1
fi
ver_maj=$((10#${BASH_REMATCH[1]}))
ver_min=$((10#${BASH_REMATCH[2]}))
ver_pat=$((10#${BASH_REMATCH[3]}))

semver_gt() {
	local a_maj=$1 a_min=$2 a_pat=$3 b_maj=$4 b_min=$5 b_pat=$6
	if [ "$a_maj" -ne "$b_maj" ]; then
		[ "$a_maj" -gt "$b_maj" ]
		return
	fi
	if [ "$a_min" -ne "$b_min" ]; then
		[ "$a_min" -gt "$b_min" ]
		return
	fi
	[ "$a_pat" -gt "$b_pat" ]
}

if [ -n "$match_tag" ]; then
	norm_tag="${match_tag#v}"
	if ! [[ "$norm_tag" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
		printf 'error: invalid tag %q (expected [v]MAJOR.MINOR.PATCH)\n' "$match_tag" >&2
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

while IFS= read -r tag; do
	[ -n "$tag" ] || continue
	norm="${tag#v}"
	if [[ "$norm" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
		t_maj=$((10#${BASH_REMATCH[1]}))
		t_min=$((10#${BASH_REMATCH[2]}))
		t_pat=$((10#${BASH_REMATCH[3]}))
		if [ -z "$highest_tag" ] || semver_gt "$t_maj" "$t_min" "$t_pat" "$hi_maj" "$hi_min" "$hi_pat"; then
			highest_tag="$tag"
			hi_maj=$t_maj
			hi_min=$t_min
			hi_pat=$t_pat
		fi
	fi
done < <(git tag -l)

if [ -z "$highest_tag" ]; then
	printf 'version ok: VERSION=%s (no SemVer git tags)\n' "$version"
	exit 0
fi

if semver_gt "$hi_maj" "$hi_min" "$hi_pat" "$ver_maj" "$ver_min" "$ver_pat"; then
	printf 'error: highest git tag %s is ahead of VERSION %s; bump VERSION\n' "$highest_tag" "$version" >&2
	exit 1
fi

printf 'version ok: VERSION=%s >= highest tag %s\n' "$version" "$highest_tag"
