#!/usr/bin/env bash
set -euo pipefail

tools_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
prefix="${1:-$HOME/.local/share/godot-template/toolchain}"
link_dir="${2:-}"
expected=$(<"$tools_dir/godot-version")
archive=Godot_v4.7-stable_linux.x86_64.zip
archive_sha=0b1a6c54c2c619c12e169fe9241edda4b81080b519451cec2984bf0d2c6cb73c
pip_wheel=pip-26.3-py3-none-any.whl
pip_sha=f3b60b20ffaadd4415ed7957212a38ac63fa4c5fa375bd0f4a797777940fad13

if [[ "$(uname -s):$(uname -m)" != Linux:x86_64 ]]; then
  echo "This installer requires Linux x86_64. See AGENTS.md for other platforms." >&2
  exit 1
fi
for command in python3 flock curl unzip sha256sum; do
  command -v "$command" >/dev/null || { echo "Missing command: $command" >&2; exit 1; }
done
python3 -c 'import sys; sys.exit(0 if sys.implementation.name == "cpython" and sys.version_info[:2] in ((3, 12), (3, 13)) else "CPython 3.12 or 3.13 is required")'

mkdir -p -- "$(dirname -- "$prefix")"
prefix="$(cd -- "$(dirname -- "$prefix")" && pwd)/$(basename -- "$prefix")"
exec 9>"$prefix.lock"
flock -w 180 9
manifest="$(python3 -c 'import sys; print(sys.implementation.cache_tag)') $(sha256sum "$tools_dir/requirements-linux.txt" "$tools_dir/godot-version" | cut -d ' ' -f 1 | tr '\n' ' ')"
if [[ ! -e "$prefix" ]]; then
  stage=$(mktemp -d -- "$prefix.tmp.XXXXXXXX")
  trap 'rm -rf -- "$stage"' EXIT
  chmod 755 "$stage"
  curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --retry 2 --max-time 180 \
    --output "$stage/$archive" "https://github.com/godotengine/godot/releases/download/4.7-stable/$archive"
  curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --retry 2 --max-time 60 \
    --output "$stage/$pip_wheel" "https://files.pythonhosted.org/packages/07/25/ee8c38ae72d66b844ce8eb9711ba905dba21ca1a8a0c960057c41cd23337/$pip_wheel"
  (cd -- "$stage" && printf '%s  %s\n' "$archive_sha" "$archive" "$pip_sha" "$pip_wheel" | sha256sum -c)
  mkdir -- "$stage/bin"
  unzip -q "$stage/$archive" -d "$stage"
  mv -- "$stage/${archive%.zip}" "$stage/bin/godot"
  chmod +x "$stage/bin/godot"
  [[ "$("$stage/bin/godot" --version)" == "$expected" ]]
  python3 -m venv --without-pip "$stage/venv"
  PYTHONPATH="$stage/$pip_wheel" "$stage/venv/bin/python" -m pip --isolated install \
    --disable-pip-version-check --timeout 20 --index-url https://pypi.org/simple \
    --require-hashes --only-binary=:all: -r "$tools_dir/requirements-linux.txt"
  for pair in gdlint:linter gdformat:formatter; do
    cat > "$stage/bin/${pair%:*}" <<WRAPPER
#!/usr/bin/env bash
set -euo pipefail
bin_dir=\$(dirname -- "\$(readlink -f -- "\$0")")
exec "\$bin_dir/../venv/bin/python" -I -m gdtoolkit.${pair#*:} "\$@"
WRAPPER
    chmod +x "$stage/bin/${pair%:*}"
    "$stage/bin/${pair%:*}" --version
  done
  rm -- "$stage/$archive" "$stage/$pip_wheel"
  printf '%s\n' "$manifest" > "$stage/manifest"
  mv -T -- "$stage" "$prefix"
  trap - EXIT
fi
if [[ ! -f "$prefix/manifest" || "$(<"$prefix/manifest")" != "$manifest" ]]; then
  echo "Existing installation does not match this toolchain. Choose a new prefix: $prefix" >&2
  exit 1
fi
[[ "$("$prefix/bin/godot" --version)" == "$expected" ]]
for command in gdlint gdformat; do
  [[ "$("$prefix/bin/$command" --version)" == "$command 4.5.0" ]]
done

if [[ -n "$link_dir" ]]; then
  mkdir -p -- "$link_dir"
  for command in godot gdlint gdformat; do
    target="$link_dir/$command"
    if [[ -e "$target" || -L "$target" ]]; then
      if [[ "$(readlink -- "$target" || true)" != "$prefix/bin/$command" ]]; then
        echo "Existing command is owned by another installation: $target" >&2
        exit 1
      fi
    fi
  done
  for command in godot gdlint gdformat; do
    target="$link_dir/$command"
    [[ -L "$target" ]] || ln -sT -- "$prefix/bin/$command" "$target"
  done
fi

printf 'Toolchain ready. Add this directory to PATH if needed: %s/bin\n' "$prefix"
