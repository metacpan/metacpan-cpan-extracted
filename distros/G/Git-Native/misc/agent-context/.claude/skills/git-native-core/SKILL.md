---
name: git-native-core
description: Load on any Git::Native wrapper edit — the stack, memory ownership, error handling, and the libgit2 quirks that are not negotiable.
---

# Git::Native — project-specific architecture

The conventions in `CLAUDE.md` are the source of truth. This skill encodes the load-bearing
invariants an implementer must respect when editing the Moo wrappers under `lib/Git/Native/`.
The CLAUDE.md content is non-negotiable — apply silently, do not restate.

## Stack (CLAUDE.md → "Stack")

`Git::Native` (Moo) → `Git::Libgit2` (FFI) → `Alien::Libgit2` (libgit2 C lib).
Touching any of those layers requires going up or down through the same path; never bypass
`Git::Libgit2` to call libgit2 directly from a wrapper.

The one accepted exception: a function `Git::Libgit2` does not bind may be looked up locally
through `Git::Libgit2::FFI::ffi()->function`. Current cases: `git_odb_hash`
(`Oid->from_buffer`), `git_config_delete_entry` (`Config->delete`) and the level /
multivar-iterator / `delete_multivar` functions behind `Config->delete_all`. Conditions,
as they do it:

- **Same handle** — `Git::Libgit2::FFI::ffi()`, the instance `Git::Libgit2` binds on, so the
  library and its opaque type names (`git_remote`, `git_config`) are the same. Never a second
  `FFI::Platypus`.
- **One place per function** — a file-scoped `my $..._fn` (or the `_fn` cache in
  `Config.pm`), built with `//=` on first use, under a comment saying `Git::Libgit2` does
  not bind it. A function object, not `->attach`: nothing goes into the
  `Git::Libgit2::FFI` namespace.
- **`int` returns go through `check_rc`** (`Config->delete` maps `GIT_ENOTFOUND` to success
  first).

A binding in `Git::Libgit2` pays off only once a second distribution needs the same function;
once it is bound there (`git_remote_pushurl`), call the binding and drop the local lookup.

## Memory ownership (CLAUDE.md → "Memory Ownership")

Each Moo wrapper holds exactly one opaque libgit2 handle. `DESTROY` calls the matching
`git_*_free`. **Child objects** (a `Tree` returned from a `Commit`, a `Reference` returned
from `Repository->head`, etc.) hold a **strong ref to their parent in `_owner`** so the
parent outlives the child — no use-after-free. Pattern to follow when adding a child:

```perl
has _owner => ( is => 'ro', weak_ref => 0 );   # strong — child keeps parent alive
```

`weak_ref => 1` is for the *parent* holding a child when lifetime is shared; the **child**
holding the parent must be a strong ref, otherwise the parent can be freed mid-method and
the child's `git_*_owner` calls segfault.

## Error handling (CLAUDE.md → "Error Handling")

Every FFI call with an `int` return code goes through `check_rc($rc)` from
`Git::Native::Error`. Negative rc → `Git::Libgit2::Error->last` → re-throw as
`Git::Native::Error` (Throwable). Three rules:

1. **Never leak `Git::Libgit2::Error` above this layer.** `t/46-error-paths.t` asserts
   this. A new wrapper method that swallows or rethrows raw libgit2 errors is a regression.
2. **`code` is the primary discriminator** — use the curated `is_*` predicates on
   `Git::Native::Error` (`is_not_found`, `is_auth`, `is_certificate`, …) or compare
   `->code` to the `GIT_E*` constants from `Git::Libgit2`. `klass` (the `git_error_t`
   category) is a secondary signal only.
3. **`check_rc` is exported by `Git::Native::Error`**, not by `Git::Libgit2`. Wrong
   import path = wrong exception type escaping.

## libgit2 quirks that are not negotiable

The following are libgit2 behaviors that other languages (shell-git, JGit, libgit2
older versions) do differently. Each is a footgun for an unwary contributor — read this
list before touching the matching code.

- **Push wildcards are not expanded by libgit2.** `git_remote_push` rejects
  `+refs/karr/*:refs/karr/*` with "not a valid reference". `Git::Native::Remote::push`
  expands patterns client-side via `_owner->reference_names(glob => ...)` and emits one
  concrete refspec per matching local ref. Fetch is unaffected (server-side enumeration).
- **No native `--prune` on push.** Implemented by `_connect(GIT_DIRECTION_FETCH)` +
  `git_remote_ls` + diffing remote heads against the expanded local set, then prepending
  `:refs/...` delete refspecs to the push call. `_connect` uses the credential callback,
  so prune works against authenticated remotes. The direction is FETCH even on the push
  path: `git_remote_ls` needs the ref advertisement, which upload-pack serves.
- **Clone bare is not exposed.** `git_clone_options` embeds two large structs
  (`git_checkout_options`, `git_fetch_options`) before the `bare` field; the offset shifts
  across libgit2 versions. The wrapper errors on `bare => 1` and points users at
  `init(bare=>1) + remote + fetch`. Don't try to add this without a probe of the offsets
  on the supported libgit2 floor (1.5).
- **Clone auth callback not yet plumbed.** Same offset story for the embedded
  `fetch_options.callbacks` pointer. Public HTTPS / git:// / file:// works today.
- **`tag()` returns undef for lightweight tags** — they're plain refs under `refs/tags/*`
  with no annotated object to wrap; use `reference()` instead. Document, don't "fix".
- **`status` uses `git_status_foreach` with a Perl closure** rather than walking
  `git_status_entry` structs by index. Avoids depending on `git_diff_file` layout, which
  grew an extra field in libgit2 1.7.
- **`tag_names()` walks a `git_strarray` via `unpack`** (16 bytes: pointer + count). Stable
  since 1.0 — keep it that way.

## Closure lifetime for the credential callback

`git_credential_acquire_cb` is a `FFI::Platypus::Closure`. The C signature has a
`git_credential **out` out-param — FFI::Platypus closures only accept native types +
strings, so it's declared as plain `opaque` (the pointer value). The Perl closure:

1. Calls the user's coderef.
2. Calls `_disown` on the returned `Git::Native::Credential` to hand ownership to libgit2.
3. `memcpy`s the pointer into the out address.
4. Returning `undef` from the user coderef maps to `GIT_PASSTHROUGH (-30)`, letting libgit2
   try the next auth type.

The closure **must outlive the C call** — `Remote` stashes it in
`$self->{_fetch_keep}` / `_push_keep` / `_connect_keep` for the duration of the operation.
Out-of-scope mid-call = segfault. If you add a new operation that takes credentials,
allocate a `_op_keep` slot.

## Struct size safety margins

For `git_remote_callbacks` / `git_fetch_options` / `git_push_options`, the FFI struct
declarations over-allocate (256 / 384 / 384) vs probed sizes on libgit2 1.5
(120 / 208 / 192). This leaves headroom for newer libgit2 versions that grow the struct
tail. **Field offsets up through `payload` are stable across 1.5 → 1.9.** If you add a
field beyond `payload`, you must probe the offset on every supported libgit2 version
before pinning the layout.

## Test hygiene (CLAUDE.md → "Test Hygiene")

- Every test runs with `GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null`. Enforced
  in `t/lib/TestRepo.pm`. Do not let a test write to the user's real `~/.gitconfig`.
- Run with `prove -lr t/` (recursive — `prove -l t/` alone skips subdir tests).
- `dzil test` is also recursive.
- Pure-logic helpers (e.g. `Remote::_expand_push_refspecs`, known_hosts host-field
  matching) get their own network-free unit test — `t/43-known-hosts.t`,
  `t/44-push-refspec-expand.t`, `t/45-oid.t`, `t/46-error-paths.t`. Add new pure-logic
  helpers with a matching network-free test alongside.
- Live network tests (`t/40-remote-ssh.t`, `t/41-remote-https.t`) skip unless the matching
  env var is set. Don't make them required.

## The wrapper surface and the lane that owns it

The rules file names the lanes; this is the detailed split. When a change touches two lanes,
it is handed off to the owning worker — the delegation lock says the same in short form.

| Lane | Surface |
|---|---|
| `git-native-worker` (default) | General local-repo wrappers: `Repository` (commit_create / object / tree / tree_builder / blob_create_frombuffer / config / signature_default), `Reference` (resolve / set_target / symbolic_set_target), `Branch`, `Tag`, `Tree`, `TreeBuilder`, `Blob`, `Commit`, `Revwalker`, `Config`, `Oid`, `Signature`, `Error` |
| `git-native-network-worker` | Phase 4 + FFI struct margins: `Remote`, `Credential`, `Git::Native->clone`, fetch / push / list_refs, the credential-callback closure lifetime, the push-wildcard expansion, `--prune`-on-push, `git_remote_callbacks` / `git_fetch_options` / `git_push_options` struct layouts, known_hosts parsing, live network tests |
| `git-native-phase5-worker` | General-purpose surface: clone (no-bare / no-auth-callback quirks), status / status_for_path (`git_status_foreach` with closure), `tag()` undef-on-lightweight, `tag_names()` walker, refname validation, head_detached / set_head, branch listings |
| `git-native-test-writer` | Writes and extends the tests for all of the above |
| `git-native-release-manager` | Pre-release audit. Advisory only, never `dzil release` |

The libgit2 quirks of each surface are listed under *libgit2 quirks that are not negotiable*
above — read the matching entry before touching the matching code.

## Conventions not in CLAUDE.md (project-local)

- **Moo, not Moose.** `has ... => ( is => 'ro', lazy => 1, builder => '_build_x' )` is
  the dominant pattern; `lazy_build => 1` from `getty-perl-core` applies.
- **`namespace::clean`** is in the cpanfile but is used by exactly one module
  (`Remote/Result.pm`); the other 16 do without. Don't add it to a single file — that
  forks the convention. Either leave it alone or sweep the whole `lib/` at once.
- **`# ABSTRACT:`** as the first comment line of every `.pm` (matches house style for
  PodWeaver).
- **Inline `=attr` / `=method` / `=seealso`** PodWeaver directives under the `[@Author::GETTY]`
  bundle. Use the `pod-writer` agent for new modules.
- **No `make_immutable`.** That is Moose language; `getty-perl-core` mandates it for Moose
  classes, and it does not carry over. Under plain Moo, `->meta` returns a
  `Moo::HandleMoose::FakeMetaClass` and `make_immutable` on it is a silent no-op —
  it neither dies nor does anything (verified against this distribution's Moo). No
  module here has it. Don't add it.
