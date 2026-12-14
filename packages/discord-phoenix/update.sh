set -euo pipefail

sources_file="packages/discord-phoenix/sources.json"
if [ ! -f "$sources_file" ]; then
  echo "run this from the root of the vicOS checkout" >&2
  exit 1
fi

current_version="$(jq -r '.version' "$sources_file")"
current_hash="$(jq -r '.hash' "$sources_file")"
current_patcher_rev="$(jq -r '.patcher.rev' "$sources_file")"
current_patcher_hash="$(jq -r '.patcher.hash' "$sources_file")"

manifest_url="https://updates.discord.com/distributions/phoenix/manifests/latest?platform=linux&arch=x64&channel=development"
manifest="$(curl -fsSL "$manifest_url")"

version="$(jq -er '.full.host_version | if type == "array" and length > 0 then map(tostring) | join(".") else error("invalid host_version") end' <<<"$manifest")"
sha256_hex="$(jq -er '.full.package_sha256 | if test("^[a-f0-9]{64}$") then . else error("invalid package_sha256") end' <<<"$manifest")"
pkg_url="$(jq -er '.full.url' <<<"$manifest")"

expected_url="https://development.dl2.discordapp.net/distro/phoenix/development/linux/x64/${version}/full.distro"
if [ "$pkg_url" != "$expected_url" ]; then
  echo "unexpected desktop package URL in Discord manifest: $pkg_url" >&2
  exit 1
fi

hash="$(nix hash convert --hash-algo sha256 --from base16 --to sri "$sha256_hex")"

patcher_rev="$(curl -fsSL -H 'Accept: application/vnd.github+json' \
  'https://api.github.com/repos/Vendicated/DiscordPhoenixPatcher/commits/main' | jq -er '.sha')"

if [ "$patcher_rev" = "$current_patcher_rev" ] && [ -n "$current_patcher_hash" ]; then
  patcher_hash="$current_patcher_hash"
else
  nix32_hash="$(nix-prefetch-url --quiet --unpack "https://github.com/Vendicated/DiscordPhoenixPatcher/archive/${patcher_rev}.tar.gz")"
  patcher_hash="$(nix hash convert --hash-algo sha256 --from nix32 --to sri "$nix32_hash")"
fi

if [ "$version" = "$current_version" ] && [ "$hash" = "$current_hash" ] && [ "$patcher_rev" = "$current_patcher_rev" ] && [ "$patcher_hash" = "$current_patcher_hash" ]; then
  echo "discord-phoenix is already up to date ($version, patcher ${patcher_rev:0:7})"
  exit 0
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

jq -n \
  --arg version "$version" \
  --arg hash "$hash" \
  --arg patcher_rev "$patcher_rev" \
  --arg patcher_hash "$patcher_hash" \
  '{
    version: $version,
    hash: $hash,
    patcher: {
      rev: $patcher_rev,
      hash: $patcher_hash
    }
  }' >"$tmp"

mv "$tmp" "$sources_file"

echo "updated discord-phoenix: $current_version -> $version (patcher ${current_patcher_rev:0:7} -> ${patcher_rev:0:7})"
