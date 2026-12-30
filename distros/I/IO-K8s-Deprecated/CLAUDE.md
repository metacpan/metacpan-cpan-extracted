# CLAUDE.md — IO::K8s::Deprecated

**MANDATORY: load the `getty-perl-core` skill via the Skill tool before editing any
Perl code in this repo.** It encodes Getty's house rules; the
`io-k8s-deprecated` skill (`.claude/skills/io-k8s-deprecated/SKILL.md`)
layers the tombstone-specific procedure on top and is auto-loaded into the
sharedir at build time.

## Core concept: PAUSE-takeover tombstones

`IO::K8s::Deprecated` has no runtime behaviour of its own. It exists purely
so an IO::K8s class that is genuinely gone does not leave its old CPAN name
permanently resolving to stale, superseded code — PAUSE has no delete.

PAUSE indexes per **module name**, not per distribution: it resolves a
module name to whichever shipped release — of any distribution, including a
later release of the *same* one — carries the highest `$VERSION` for that
name. IO::K8s ships ~700 classes from a single distribution, so a genuine
removal orphans a name in-distribution: PAUSE does not know or care that the
dist is still actively released, so the old name orphans the same way a
cross-distribution rename would.

**Not every internally-deprecated class needs a tombstone here.** Three
false starts worth knowing about -- the first two discovered while building
this dist, the third after its first release:

1. IO::K8s shipped ~76 `*List` classes (`PodList`, `ServiceList`, ...) as
   soft-deprecated warning stubs (`warn`, not `die`) since its very first
   `1.00` release, pointing callers at the unified `IO::K8s::List`. As long
   as they kept shipping under their own name in every release, there was
   no PAUSE orphan and no tombstone was warranted — only once `IO-K8s`
   actually stopped shipping them (after `1.100`) did they become genuine
   tombstone candidates. That removal, and this dist's 76 tombstones for
   it, are the "Consolidated into IO::K8s::List" entries below.
2. The Cilium v1.19.2 upgrade in `IO-K8s` `1.100` initially looked like it
   orphaned 8 `cilium.io/v2alpha1` class names (6 renamed to `v2`, 2 dropped
   outright) — tombstones were drafted for all 8. But `io-k8s-p5` already
   has an established convention of keeping multiple API versions of a
   resource side by side rather than deleting old ones (Autoscaling V1/V2,
   Cilium V2alpha1/V2). The Cilium classes were restored in
   `IO-K8s` to match that convention instead of being tombstoned — always
   check whether "renamed/removed" should instead be "restored for
   backward compat" before drafting a tombstone.
3. Release `1.105` tombstoned `Apimachinery::Pkg::Apis::Meta::V1::APIGroupList`
   and `::APIResourceList` along with the `*List` sweep. They are the
   `meta.v1` discovery Kinds, not lists of resources, and `IO-K8s` `1.106`
   shipped both again as real classes. Both dists install the same file, so
   installing this one after `IO-K8s` overwrote the working classes with
   die-stubs. Both tombstones were removed. A name `IO-K8s` ships — still
   or again — is never a tombstone here; `t/02-name-guard.t` fails when one
   is. A tombstone can go wrong *after* it was right: check the guard
   against a current `io-k8s-p5` checkout before every release.

Each *genuinely* orphaned class gets a stub package here under the OLD
name, versioned above the last `IO-K8s` release that shipped that name,
taking the PAUSE index entry over. The stub `die`s immediately on load,
naming the replacement. Full mechanism and the step-by-step "add a new
tombstone" procedure (including the audit method, and how to distinguish a
genuine orphan from the false-start patterns above) are in the
`io-k8s-deprecated` skill, not duplicated here.

## Version policy — normal dzil versioning, no per-file overrides

`dist.ini` has **no** `version_finder` restriction. Every file -- the main
module and all 290 tombstones alike -- versions normally and uniformly with
the rest of the distribution (`RewriteVersion::Transitional` /
`BumpVersionAfterRelease`), same as `IO-K8s` itself. The starting version,
`1.105`, was chosen for one reason: it's safely past every `IO-K8s` release
that shipped one of these module names (`1.100` for the `*List` and DRA
classes, `0.03` for the 2018 classes). This dist's version only ever
increases, so it stays ahead of those targets for good.
That rests on `IO-K8s` not shipping these names again — an assumption that
has failed once (false start #3 above) and is therefore checked by
`t/02-name-guard.t`; a name that comes back in `IO-K8s` loses its
tombstone here, it does not get a higher version. Full reasoning:
`lib/IO/K8s/Deprecated.pm`'s "VERSION POLICY" section.

If a future tombstone needs a name whose last-shipped version exceeds
whatever version this dist has reached by then, that's an ordinary
version-ordering check before release -- not a reason to reintroduce
per-file version overrides.

## Current tombstones

290 modules total, in four groups, all versioned with the dist (safely
past `IO-K8s` `1.100` and `0.03`, the last releases that shipped these
names):

- **74 "consolidated" tombstones** — the old per-resource `*List` classes
  IO-K8s consolidated into the generic `IO::K8s::List` (76 were dropped
  there; two are back, see false start #3 above). Full list:
  `lib/IO/K8s/Deprecated.pm`'s POD, or `t/01-tombstones.t`'s
  `@old_list_classes` array.
- **4 "removed, no successor" tombstones** — the classic
  `resource.k8s.io/v1alpha3` DRA control-plane-controller allocation
  classes (`PodSchedulingContext` + its `Spec`/`Status`,
  `ResourceClaimSchedulingStatus`), dropped when DRA graduated to GA at
  `resource.k8s.io/v1` with an architecturally different model. Unlike the
  List classes, these never had a soft-deprecation warning period — they
  were genuinely removed outright. List: `lib/IO/K8s/Deprecated.pm`'s POD,
  or `t/01-tombstones.t`'s `@classic_dra_removed` array.
- **180 "retired API version" tombstones** — classes only `IO-K8s` `0.01`
  to `0.03` (2018) shipped, for alpha/beta API versions Kubernetes has
  retired; the PAUSE index resolved them to `IO-K8s` `0.03`. Each names its
  successor in the current IO-K8s. `t/01-tombstones.t`'s
  `%retired_api_successor` (old => successor).
- **32 "dropped by Kubernetes" tombstones** — also only in `0.01` to
  `0.03`, no successor: PodSecurityPolicy, Initializers, Deployment
  rollback, PodPreset, RawExtension. `t/01-tombstones.t`'s
  `%retired_api_removed` (old => reason).

No Cilium tombstones, and no tombstones for the admission/auth/flowcontrol
classes flagged in a later upstream sync either — see "Version policy"
false-start #2 above and `lib/IO/K8s/Deprecated.pm`'s "CONSIDERED BUT NOT
TOMBSTONED" section for both.

## Adding a new tombstone

Do not improvise this — follow the procedure in the `io-k8s-deprecated`
skill (`.claude/skills/io-k8s-deprecated/SKILL.md`): find the old module's
last released version, confirm it's a genuine orphan (not soft-deprecated
in place, not restored for backward compat, not shipped by `IO-K8s`
again), create the stub, add it to
`t/01-tombstones.t`, update this dist's main-module POD table and this
file's summary above, add a `Changes` entry.

## Boundary / dependencies

No IO::K8s runtime code, no dependency on IO::K8s core — every tombstone is
self-contained (no `use IO::K8s`, no `use IO::K8s::APIObject`, no `use
Moo`). Keep it that way; a tombstone's only job is to load fast and die
with a clear message.

## Testing

```bash
prove -lr t/
```

`t/00-load.t` loads the real main module (`IO::K8s::Deprecated`) and must
load cleanly. `t/01-tombstones.t` asserts every tombstone dies on load —
the 74 List-consolidation ones with a message pointing at `IO::K8s::List`,
the 4 classic-DRA ones with a "removed, no successor" message pointing at
the current `resource.k8s.io/v1` API. `t/02-name-guard.t` asserts that no
package shipped here is shipped by the current `IO-K8s`: it reads the
`io-k8s-p5` checkout next to this one (found from a dzil build directory
too), else an installed `IO::K8s` at least as new as this dist (what it
ships is what its `.packlist` lists and still carries its `$VERSION` — an
upgrade keeps the older release's entries; without a `.packlist` it skips),
or the lib directory in `IO_K8S_LIB`. Without any of them it **skips** — a
skip is not a pass, make sure the checkout is there and current before a
release.
