#!/bin/sh
set -eu

revision=e0ef84ad615f8348f451ee29b1d220cb93f6946c
destination=.deps/mini.test
if [ ! -d "$destination/.git" ]; then
  git clone https://github.com/nvim-mini/mini.test "$destination"
fi
if [ "$(git -C "$destination" rev-parse HEAD)" != "$revision" ]; then
  git -C "$destination" fetch origin "$revision"
  git -C "$destination" checkout --detach "$revision"
fi
