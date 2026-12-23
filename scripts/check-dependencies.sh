#!/bin/sh
# Reports how far the pinned Swift packages are behind upstream, as a Markdown table.
#
# Packages pinned to a revision (azooKey, FluidAudio) are compared with the upstream default
# branch; versioned ones with the newest release tag. Nothing is changed: updating a pin is a
# decision to make after reading the upstream changes.
#
# Needs git and jq. With the GitHub CLI and a token, it also counts the commits behind.
set -eu
cd "$(dirname "$0")/.."

resolved=LocalVoiceKeyboard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

echo "| Package | Pinned | Upstream | Status |"
echo "|---|---|---|---|"

jq -r '.pins[] | [.identity, .location, .state.revision, (.state.version // "")] | @tsv' "$resolved" |
while IFS="$(printf '\t')" read -r name location revision version; do
    repo=$(echo "$location" | sed -E 's#^https://github.com/##; s#\.git$##')
    if [ -n "$version" ]; then
        latest=$(git ls-remote --tags --refs "$location" 2>/dev/null |
            sed 's#.*refs/tags/##' | grep -E '^v?[0-9]+\.[0-9]+(\.[0-9]+)?$' | sort -V | tail -n 1 || true)
        if [ -z "$latest" ]; then
            status="could not read tags"
        elif [ "${latest#v}" = "$version" ]; then
            status="up to date"
        else
            status="**newer release**"
        fi
        echo "| [$name]($location) | $version | ${latest:-?} | $status |"
    else
        head=$(git ls-remote "$location" HEAD 2>/dev/null | cut -f1 || true)
        short=$(echo "$revision" | cut -c1-7)
        if [ -z "$head" ]; then
            echo "| [$name]($location) | \`$short\` | ? | could not read upstream |"
            continue
        fi
        if [ "$head" = "$revision" ]; then
            status="up to date"
        else
            status="**behind**"
            if command -v gh >/dev/null 2>&1 && [ -n "${GH_TOKEN:-}" ]; then
                behind=$(gh api "repos/$repo/compare/$revision...$head" --jq '.ahead_by' 2>/dev/null || true)
                case "$behind" in
                    ''|*[!0-9]*) ;;
                    *) status="**$behind commits behind** ([changes](https://github.com/$repo/compare/$revision...$head))" ;;
                esac
            fi
        fi
        echo "| [$name]($location) | \`$short\` | \`$(echo "$head" | cut -c1-7)\` | $status |"
    fi
done

echo
echo "Versioned packages are dependencies of azooKey and FluidAudio, resolved within the ranges those"
echo "packages allow; a newer release may need a newer azooKey or FluidAudio first."
