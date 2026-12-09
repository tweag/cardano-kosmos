#!/usr/bin/env bash

set -e

echo "Preparing buck2 setup"

# The revision of the haskell-buck2 rules that cabal-buck2 sets up the build
# with. It must be for the same release of cabal-buck2 as the one in the
# shell, because the rules refuse files that another release generated.
HASKELL_BUCK2_REPO=https://github.com/tweag-ev-ak/haskell-buck2.git
HASKELL_BUCK2_REV=00c94f7441c307a18f466463b6a6096fe7214b81

# Put a git checkout of the rules at ./buck2. cabal-buck2 replaces ./buck2
# with its own copy of the rules only when the directory holds the marker
# file .cabal-buck2-unpacked, which a git checkout doesn't have.
checkout_haskell_buck2() {
  if [ -e buck2 ] && [ ! -d buck2/.git ]; then
    if [ -f buck2/.cabal-buck2-unpacked ]; then
      # cabal-buck2 unpacked this copy itself, so nothing is lost by
      # deleting it.
      rm -rf buck2
    else
      echo "buck2/ is neither a git checkout nor a copy that cabal-buck2 unpacked; move it away and try again" >&2
      exit 1
    fi
  fi
  if [ ! -d buck2 ]; then
    git init -q buck2
    git -C buck2 remote add origin "$HASKELL_BUCK2_REPO"
  fi
  if [ "$(git -C buck2 rev-parse -q --verify HEAD)" != "$HASKELL_BUCK2_REV" ]; then
    git -C buck2 fetch -q --depth 1 origin "$HASKELL_BUCK2_REV"
    git -C buck2 checkout -q --detach "$HASKELL_BUCK2_REV"
  fi
}

if [ ! -d third-party ]; then
  checkout_haskell_buck2
  cabal update
  cabal-buck2 --enable-tests --source-deps

  # Create local buck config to link zlib and set 01 otherwise cardano-node fails to start
  cat << EOF > .buckconfig.local
[haskell]
  compiler_flags = -O1
  linker_flags = -L$1/lib
  compile_granularity = module

[project]
  ignore = .git, .jj, dist-newstyle/build

[buck2]
  digest_algorithms = SHA256

[buck2_re_client]
  engine_address = remote.buildbuddy.io
  action_cache_address = remote.buildbuddy.io
  cas_address = remote.buildbuddy.io
  tls = true
  instance_name = reapi/buck2/cardano-kosmos

[cabal_buck2]
  cache = true
EOF
  
  if [ $BUILDBUDDY_API_KEY ]; then
    cat << EOF >> .buckconfig.local
[buck2_re_client]
  http_headers = x-buildbuddy-api-key:\$BUILDBUDDY_API_KEY
EOF
  else
    cat << EOF >> .buckconfig.local
[buck2_re_client]
  http_headers = x-buildbuddy-api-key:EA0Vfe2HT7nWqTByQm1R
EOF
  fi

  if [ "$UPLOAD_CACHE" = "true" ]; then
    cat << EOF >> .buckconfig.local
[buck2]
  default_allow_cache_upload = true

[ci]
  allow_cache_uploads = true
EOF
  fi

  # Add zlib-c lib to BUCK
  cat << EOF >> third-party/haskell/BUCK
prebuilt_cxx_library(
    name = "zlib-c",
    exported_linker_flags = [
        "-L$1/lib",
        "-lz",
    ],
    header_only = True,
)
EOF

  # Add the usage of static zlib-c to the haskell_prebuilt_library of zlib and
  # of digest, which calls zlib's crc32 too
  for lib in zlib digest; do
    sed -i "/name = '$lib',/,/^)/ { /':bytestring',/a\        ':zlib-c',
}" third-party/haskell/BUCK
  done
fi

echo "
Now you can use buck2:
  - buck2 build root//packages/cardano-node/cardano-node:cardano-node-exe -m static
  - buck2 build root//packages/ouroboros-consensus:diffusion -m static
"
