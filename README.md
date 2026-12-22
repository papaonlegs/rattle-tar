# rattle-tar

A ustar (tar) reader for [Rattle](https://github.com/anthropics/rattle), written
in **plain Rattle** under `#![total]` and `#![never_panics]`, with no
dependencies beyond `std`.

An archive parser reads data it did not write, from a source it cannot vouch
for. That is exactly the setting where "it cannot panic" is worth proving rather
than hoping, and Rattle will prove it: a build fails unless every obligation is
discharged, so the marks above are checked, not asserted.

> **Status: experimental.** The proofs say it cannot crash or loop forever. The
> tests say it reads real archives correctly. Neither has had outside review.

## Why another one

Reading one named file out of a tar is a small job that is easy to get subtly
wrong, and every way of getting it wrong shows up in real archives:

| | What happens | Who it breaks |
|---|---|---|
| A path over 100 bytes | split across the `prefix` and `name` fields | a reader that looks only at `name` silently cannot find files that are there |
| `git archive`, GNU tar | emit a `pax_global_header` with typeflag `g` | a reader that treats an unknown typeflag as an error rejects nearly every tarball GitHub serves |
| GNU long names | the real name is in a **preceding** `L` entry's data | the member appears under a truncated or placeholder name |
| PAX long names | the real name is in a preceding `x` record, as `path=` | same |
| The header checksum | specified as a sum of unsigned bytes, but historic writers summed signed bytes | archives from older tools fail verification |

This reader handles all five. That is not a hypothetical list: GNU tar encodes
the *same* 131-byte path three different ways depending on `--format`, so the
test suite builds all three and checks each.

## Use

```starlark
# MODULE.bazel
bazel_dep(name = "rattle_tar", version = "0.2.1")
```

```rattle
use rattle_tar::{contains, entries, find, is_contained, sole_prefix};

// Pull one member out by exact path.
match find(archive, b"rattle-crypto-0.3.0/MODULE.bazel") {
    Some((start, size)) => { /* archive[start .. start + size] */ }
    None => { /* not present */ }
}

// Or walk everything. Metadata entries are already consumed, and every name
// has its prefix rejoined and any long-name record applied.
for entry in entries(archive) { /* entry.name, entry.start, entry.size, entry.kind */ }
```

### API

```rattle
pub const BLOCK: usize = 512;

pub struct Entry { pub name: Vec<u8>, pub start: usize, pub size: usize, pub kind: u8 }

pub fn entries(archive: &[u8]) -> Vec<Entry>
pub fn read_file(archive: &[u8], path: &[u8]) -> Option<Vec<u8>>     // prefer this
pub fn find(archive: &[u8], path: &[u8]) -> Option<(usize, usize)>   // (start, size)
pub fn contains(archive: &[u8], path: &[u8]) -> bool
pub fn sole_prefix(archive: &[u8]) -> Option<Vec<u8>>
pub fn is_contained(path: &[u8]) -> bool
```

No exported function has a precondition. A `requires` clause on a library's
entry points pushes a proof obligation onto everyone who uses it, so the
preconditions here are all internal — `entries` establishes them from its own
loop condition.

`find` matches **regular files only**, so a directory entry named `a/b` does not
answer a lookup for the file `a/b`. `read_file` is the same lookup returning the
bytes, and is usually what you want: an `Option<(usize, usize)>` says nothing
about its contents, so a caller cannot prove the returned range lies inside the
archive. Copying the bytes out keeps that reasoning in `entries`, which already
establishes the bound from its own guard. The offset form stays for callers who
cannot afford the copy.

`sole_prefix` returns the archive's single top-level directory, when there is
exactly one. That is what a Bazel registry calls `strip_prefix`, and both GitHub
release tarballs and `git archive --prefix` produce exactly one.

`is_contained` is the zip-slip check: it rejects an absolute path and any `..`
that is a whole segment, while allowing a name that merely begins with dots. A
*reader* cannot be harmed by a hostile name, but anything that writes files has
to check before it writes, so the check lives next to the parser rather than
being left to each caller to remember.

## What is proven, and what is only tested

> **On the two marks.** Rattle's reference defines `#[total]` as "it doesn't
> panic, and it ends", so `#![total]` already subsumes `#![never_panics]`: there
> is one guarantee here, not two that add up. `#![never_panics]` is kept as
> explicit documentation of intent, and because it is the narrower claim a reader
> is most likely to be checking for.

**Proven by the compiler** (`#![total]`, `#![never_panics]`):

- Every function terminates — each loop supplies a measure that strictly
  decreases, in `proofs/Invariants.antt`.
- Nothing can panic on any input: no integer overflow, no index out of range, no
  shift past the word, no division by zero. For a parser fed arbitrary bytes
  this is the claim that matters.

Three of those obligations were real, and each one was a latent bug:

- **The overflow check that was itself the overflow.** The guard against a size
  field running past the end of the archive was written
  `if start + run > archive.len()`. That sum is precisely the thing that can
  overflow, so the check would have been the bug it was meant to catch. It is now
  a subtraction: `if run > archive.len() - start`, safe because `start` is known
  not to exceed the length.
- **The octal accumulator.** A corrupt size field of many digits overflows a
  `usize`. It is now capped at `MAX_SIZE`, and a field above it is refused rather
  than wrapped into a plausible small number.
- **The PAX record length.** Same shape, capped at a megabyte, which is also just
  sane.

**Not covered by `never_panics`:** heap exhaustion — `entries` builds a `Vec`,
and an allocation failure aborts; Rattle's contracts cover the heap's abort only
for code using the `try_` methods under a `limit`. Stack overflow likewise. So
"cannot panic" is the precise claim; "cannot fail" is not.

**Tested, not proven:** that it reads archives *correctly*. There is no proof
against a specification of the tar format. That is what the suite below is for.

## Tests

```bash
tests/make-fixtures.sh /tmp/rattle-tar-fixtures
bazel run //tests/cases:cases -- /tmp/rattle-tar-fixtures
```

38 cases, self-checking — it exits non-zero on any failure:

| Group | What it checks |
|---|---|
| ustar, GNU and PAX | the same 131-byte path read correctly out of all three encodings, plus a short path, a directory that must not match a file lookup, and a genuinely absent file |
| `git archive` tarball | finds `rattle-crypto-0.3.0/MODULE.bazel` in a real GitHub release asset, confirms its declared version, and recovers `sole_prefix` — this archive carries the `pax_global_header` that stricter readers reject |
| zip slip | absolute paths, leading `..`, interior `..`, trailing `..`, the empty path; and that `..a` is still accepted |
| malformed input | empty archive, truncated header, all-zero blocks, and 1 KiB of pseudorandom bytes — each must yield no members rather than inventing one |
| `read_file` | agrees with `find` byte-for-byte on both the short and the 131-byte path, and returns `None` where `find` does |

The malformed cases are where the proofs and the tests meet: the proofs say none
of that input can crash the reader, and the tests say it does not hallucinate
members either.

The harness is plain Rattle (since 0.2.1). Each check is a `#[total]` function
over the fixture's bytes, so the build proves the checks can't panic or hang on
any archive; only `main`, which reads the fixtures and prints, is
`#[unconfined] #[partial]`. These planted bugs were each caught (exit 1) and
then reverted:

- `is_contained` accepting a trailing `..`: `rejects a trailing ..` fails;
- ustar ignoring the `prefix` field: the 131-byte path fails for `find` and
  `read_file` in the ustar fixture.

## Licence

MIT.
