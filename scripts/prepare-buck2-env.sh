#!/usr/bin/env bash

set -e

echo "Preparing buck2 setup"

if [ ! -d third-party ]; then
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

  # Add the usage of static zlib-c to haskell_prebuilt_library zlib
  sed -i "/name = 'zlib',/,/^)/ { /':bytestring',/a\        ':zlib-c',
}" third-party/haskell/BUCK
fi

echo "
Now you can use buck2:
  - buck2 build root//packages/cardano-node/cardano-node:cardano-node-exe -m static
  - buck2 build root//packages/ouroboros-consensus:diffusion -m static
"
