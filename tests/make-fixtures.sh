#!/bin/sh
# Build the archives the test suite reads. GNU tar writes a long path three
# different ways depending on --format, and that difference is the point: a
# reader that handles only one of them passes a naive test and then fails on a
# real archive from another writer.
set -e
dir="${1:-/tmp/rattle-tar-fixtures}"
rm -rf "$dir" && mkdir -p "$dir/work/deep"
long="$dir/work/deep/aaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbb/cccccccccccccccccccc/dddddddddddddddddddd/eeeeeeeeeeeeeeeeeeee"
mkdir -p "$long"
printf 'deep file contents\n' > "$long/target.txt"
printf 'hello tar\n' > "$dir/work/plain.txt"
printf 'module(\n    name = "rattle_crypto",\n    version = "0.3.0",\n)\n' > "$dir/work/MODULE.bazel"
( cd "$dir/work" && tar --format=ustar -cf ../ustar.tar . )
( cd "$dir/work" && tar --format=gnu   -cf ../gnu.tar . )
( cd "$dir/work" && tar --format=pax   -cf ../pax.tar . )
# A GitHub-shaped archive: one top-level prefix, plus the pax_global_header that
# a stricter reader rejects outright.
curl -fsSL https://github.com/papaonlegs/rattle-crypto/releases/download/v0.3.0/rattle-crypto-0.3.0.tar.gz \
    | gzip -dc > "$dir/release.tar"
echo "fixtures in $dir"
