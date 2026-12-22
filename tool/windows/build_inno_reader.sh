#!/usr/bin/env bash
# CI only. Build the matching PR 210 reader with a bounded ordinary-file fix.
set -euo pipefail
[[ ${MSYSTEM:-} == UCRT64 && ${MINGW_PREFIX:-} == /ucrt64 ]]
work=$(mktemp -d)
output=$(cygpath -u "$GITHUB_OUTPUT")
cd "$work"
revision=376a13e7c41cc5528b6088d0dd16ec1b323a8d37
curl --fail --location --proto '=https' --proto-redir '=https' --max-time 60 \
  --retry 2 --retry-max-time 120 --output source.tar.gz \
  "https://codeload.github.com/dscharrer/innoextract/tar.gz/$revision"
printf '%s  source.tar.gz\n' d780adf8d9111b61100adbe7f136f2eb94af889e3add0123a51560134516588d | sha256sum --check -
tar -xzf source.tar.gz
cd "innoextract-$revision"
printf '%s  src/setup/file.cpp\n' e24a9e104434f59ebc04ec7b6815cce22105e02ff87edcbc841c60ecfbfb8d5a | sha256sum --check -
# MSYS2 package patch 0015: MinGW already supplies isatty.
# PR 210 sets a per-file digest even when Inno's optional verification
# kind is None. A normal entry has no multipart size. The extra verification
# then reads a write-only stream without reaching EOF. Keep the independent
# data-entry SHA-256 check in --test, and fail closed on other entry kinds.
/ucrt64/bin/python.exe - <<'PY'
from pathlib import Path

def replace(file, before, after):
    p = Path(file)
    data = p.read_bytes()
    if data.count(before) != 1:
        raise SystemExit('Inno patch source drift: ' + file)
    p.write_bytes(data.replace(before, after))

replace('src/util/windows.hpp', b'using util::isatty;',
        b'#ifndef __MINGW32__\nusing util::isatty;\n#endif')
replace('src/setup/file.cpp', b'#include "setup/file.hpp"',
        b'#include "setup/file.hpp"\n#include <stdexcept>')
replace('src/setup/file.cpp', b'additional_locations.clear();\n\tif(i.version < INNO_VERSION(6, 5, 0)) {',
        b'''additional_locations.clear();
    if(verification != FileVerificationNone) {
        throw std::runtime_error("Unsupported additional file verification policy");
    }
    {''')
replace('src/cli/extract.cpp', b'std::streamsize n = stream_.read(buffer, sizeof(buffer)).gcount();',
        b'''std::streamsize n = stream_.read(buffer, sizeof(buffer)).gcount();
            if(n == 0 && !stream_.eof()) {
                throw std::runtime_error("Output checksum stream made no progress");
            }''')
PY
export SOURCE_DATE_EPOCH=1770000000
/ucrt64/bin/cmake.exe -S . -B ../build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DUSE_STATIC_LIBS=OFF -DUSE_LZMA=ON -DUSE_LTO=OFF -DBUILD_TESTS=OFF \
  -DCMAKE_EXE_LINKER_FLAGS=-Wl,--no-insert-timestamp -DPYTHON_EXECUTABLE=/ucrt64/bin/python.exe
/ucrt64/bin/cmake.exe --build ../build --target innoextract --parallel 3
reader=/ucrt64/bin/xf-innoextract.exe
[[ ! -e "$reader" ]]
cp ../build/innoextract.exe "$reader"
digest=$(sha256sum "$reader" | cut -d' ' -f1)
[[ "$digest" =~ ^[0-9a-f]{64}$ ]]
printf 'sha256=%s\n' "$digest" >> "$output"
printf 'Verified reader source %s; built reader SHA-256 %s\n' "$revision" "$digest"
