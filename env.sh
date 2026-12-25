# Source this file before a build: . ./env.sh
# Uses the toolchains in .tools/ if the project has them, else the ones installed on
# this Mac.
if [ -n "${ZSH_VERSION:-}" ]; then _root="${${(%):-%x}:A:h}"; else _root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; fi
export LANDOFBOOKS_ROOT="$_root"
if [ -d "$_root/.tools" ]; then
  export CARGO_HOME="$_root/.tools/cargo"
  export RUSTUP_HOME="$_root/.tools/rustup"
  export PUB_CACHE="$_root/.tools/pub-cache"
  export PATH="$_root/.tools/flutter/bin:$_root/.tools/cargo/bin:$PATH"
else
  export CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}"
  export RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}"
fi
unset _root
