# GRUB configuration interpreter design

## Purpose and boundary

Implement `GRUB::Config::Runtime` in Perl 5.38 or newer, consuming GRUB-IR
version 5 as defined in `OPCODES.md`. The runtime executes instructions,
maintains environment and menu state, expands words, and delegates commands and
menu interaction to explicitly supplied callbacks.

This is not execution of Perl or host shell code. Configuration input cannot
install callbacks. Persistent GRUB effects are represented in memory; no live
boot state is modified. A separate integration layer supplies simulated devices,
files, environment-block contents, command behavior, and boot observations.
The interpreter alone does not claim to predict a kernel.

`bin/grub-next-boot` provides a read-only, conditional Debian-style assessment:
it reads installed `grub.cfg` and `grubenv`, evaluates a supported command subset,
and reports the selected kernel/initrd arguments. Run it with
`perl bin/grub-next-boot --json`. It compares the candidate's Debian kernel
filename release against `uname`, not image contents. Unknown commands or
selection stop with exit 2; same/different releases exit 0/1. The loaded initrd
is unknown: the conventional `/boot/initrd.img-$(uname -r)` file is not evidence
of what was loaded, particularly after regeneration. Module/visual behavior is
simulated and the script is not verified against Debian 13 boot firmware.
Source and file-test paths under `/boot/grub` are mapped to the configuration
directory; other filesystem paths are rejected. No generator scripts, GRUB
commands, boot operations, or persistent writes are executed.

This document defines the intended runtime under the restricted opcode
contract in `OPCODES.md`. The current implementation is partial; the status
below describes its actual boundary.

## Implementation status

`lib/GRUB/Config/Runtime.pm` implements a subset of this design, not a
GRUB 2.12-compatible boot predictor. It has not been validated against Debian
13's GRUB. In particular:

* Execution supports command callbacks, functions, source children, loop
  control, state snapshots, and basic menu registration and selection.
  `shift` and `setparams` update positional scopes; `return` sets a shared flag
  checked by compiler-emitted instructions in function, source, and menu frames.
  `boot_menu` resolves unique indexes, IDs, and titles, including `>`-separated
  submenu paths. Missing or ambiguous candidates are offered as unresolved;
  no GRUB fallback policy is assumed. Menu headers support titles, positional
  arguments, `--id`, `--class`, `--users`, `--unrestricted`, `--hotkey`, and
  `--source`. `--users`, `--unrestricted`, and `--hotkey` are exposed as
  metadata to the host selection callback and are not enforced by the runtime.
  `--source` compiles inline body source and is distinct from `source FILE`.
  Menu bodies receive the expanded non-option arguments, including the title,
  as positional parameters. Sourced children inherit them.
  General command block arguments can be retained or scheduled by handlers with
  explicit continuations; ordinary functions receive the block's source string.
* Selector replacement input is supported. Script replacement input requires an
  explicit `compile_input => sub ($source) { ... }` callback returning a
  complete GRUB-IR program. It is not enabled by default.
* Word handling is incomplete. The zero positional parameter and
  arithmetic and command substitutions fail explicitly. The current quote and
  variable rules are not verified against the target GRUB. Case patterns
  support literals, `*`, and `?`; character classes and variable expansions
  in patterns fail explicitly. Menu bodies support `$#`, numbered parameters,
  and positional-list expansion.
* Wildcard expansion (original item 7) is implemented through the optional
  `glob_expand` callback. Quoting protection, argument replacement, and literal
  no-match fallback are runtime responsibilities; the host supplies GRUB-compatible
  device/filesystem matching. No real filesystem is accessed implicitly.
* Pipeline opcode 15 and redirection operands are rejected during IR
  validation, even in unreachable instructions. The compiler rejects the
  corresponding AST constructs. Upstream GRUB 2.12 declares `|`, `<`, and
  `>` tokens but has no pipeline or redirection grammar productions. Quoted
  and escaped characters remain ordinary word content. Debian-specific
  patches have not been verified. See `OPCODES.md` for the compatibility impact
  and other known grammar differences.
* Virtual channels and captured output are not implemented. There is currently
  no arithmetic or substitution evaluator integration.
* IR validation rejects non-plain/cyclic data and checks opcode operands,
  supported constant shapes, word consistency, and instruction ranges. It
  does not yet provide every validation or error detail described below and
  must not be treated as a security boundary for untrusted programs.

The compiler emits function registrations at the start of each represented
parse unit, preserving the incoming status. The runtime validates unit
metadata but otherwise executes the resulting instructions normally. Parsing
and compilation still happen for the whole input before execution, so parse
errors do not occur incrementally.

This timing difference is an accepted boundary, not outstanding implementation
work. For example, if a later unit has a syntax error, earlier units in that
input have not executed here; GRUB may already have executed them. The emulator
is not intended to validate configuration syntax against GRUB or reproduce its
loader-specific syntax-error recovery. Parser/compiler errors remain explicit,
and previously executed inputs retain their state. Parse-unit preservation and
function-registration timing (original item 10) require no further work for this
implementation.

The remaining sections describe the intended design, including features not yet
implemented. Use `$runtime->snapshot` to inspect copied environment state after
an error. Neither the interpreter nor its current menu resolution should be used
to predict a boot kernel until the gaps are resolved and target compatibility is
verified.

## Public interface

```perl
my $runtime = GRUB::Config::Runtime->new(
    variables   => { default => '0', prefix => '/boot/grub' },
    persistent  => { saved_entry => 'debian' },
    translations => { 'Advanced options' => 'Advanced settings' },
    dispatch_command => \&dispatch_command,
    source_command   => \&handle_source,
    glob_expand      => \&glob_expand,
    select_menu => \&select_menu,
    limits      => {
        instructions => 100_000,
        frames       => 64,
        input_rounds => 100,
    },
);

my $result = $runtime->run($program);
my $boot_result = $runtime->boot_menu;
```

The constructor requires a generic `dispatch_command` callback rather than a
fixed command registry. `source_command` is a separate, optional callback used
for the expanded command name `source`.

An additional constructor binds a child program to an existing interpreter:

```perl
my $child = GRUB::Config::Runtime->new_child(
    opcodes => $program,
    parent  => $runtime,
);
```

`opcodes` is a complete GRUB-IR program, not only its `code` array. Construction
validates the program but executes nothing. The child shares the parent's actual
environment object, including variables, persistent state, function bindings,
translations, menu contexts and observations; it does not copy or merge that environment.
It inherits the same callback references, integration capabilities, current
menu context and run-wide limits. It has its own program, PC and slots.
This constructor implements source semantics, not substitution isolation.

Outside an active run, `$child->run` executes its bound program. During a
callback, return the child in an `execute_child` action instead of calling
`run` recursively. The engine suspends the parent and schedules the child's
frame, preserving the shared loop scope and the parent's positional arguments
for source execution. A child cannot override callbacks or reset resource limits.

`run` executes a configuration and returns its status and a state snapshot.
`boot_menu` resolves a default, invokes the selection callback, and enters the
chosen body; it is a distinct operation, not an automatic consequence of every
`HALT`. Sourced scripts and substitutions must not accidentally trigger menus.

Both return:

```perl
{
    status       => 0,
    outcome      => 'completed', # or 'boot_requested'
    selected_key => undef,       # runtime menu key, when applicable
    observations => [...],
    state        => SNAPSHOT,
}
```

An ordinary nonzero GRUB command status is a valid completed result. Invalid IR,
unsupported semantics, exhausted limits, and callback failures raise structured
runtime exceptions instead of returning success-shaped results.

## State ownership

Functions and menu bodies own mutable positional scopes; source children
share the caller's scope. Positional expansion,
translated `$#`, and positional loops read that scope.

The runtime owns:

* A variable map of strings, with unset values distinguishable from empty
  strings, an in-memory persistent-environment map, and a translation map.
* Runtime function bindings, menu contexts, registered items, selected-item
  history, and boot observations.
* Execution frames, active loop contexts, transient channels, instruction
  counters, and callbacks configured by the host.

The root interpreter copies the caller's initial maps into an environment
object. A source child shares that same object by identity. Programs are validated and retained as
immutable runtime-owned data; callbacks receive snapshots, not writable internal
hashes. State changes go through a restricted context API.

Each execution frame contains its owning program, PC, slots, positional
scope reference, return continuation, channel context, menu context, and
loop-scope identity. Continuations carry both a program reference and an address.

Functions get fresh slots and positional arguments, share variables and
function bindings, and start a fresh loop-control scope. Sourced configurations
share variables and the caller's loop scope but have their own program and
slots. Command substitutions require isolated state contexts; changes there
must not merge into their parent. The integration must reject unsupported
isolation behavior rather than approximate it.

The status is interpreter state exposed as the special variable `?`; updates
from opcode execution and command completion keep it consistent. Positional
variables, `#`, `*`, and `@` derive from the current positional scope, not
ordinary map entries. Without a scope, supported positional expansions are
empty. Protected special variables cannot be overwritten through `set_var`.

## Instruction engine

Validate format/version, opcode arity, constant schemas, address and slot bounds,
deferred-body entries, and source-map shape before execution. Reject unknown
opcodes and malformed records. Validation must include the loop and registration
records, not only instruction operands. Reject reserved opcode 15 and
redirection operands in any instruction before execution.

Use an iterative PC loop and an explicit frame stack. Numeric opcode dispatch
uses a fixed implementation table or direct dispatch; it never uses string
`eval`. Branches use instruction indexes. Suspended operations retain a
continuation and resume only after the child operation completes.

Implement all non-reserved opcodes in `OPCODES.md`, including status
preservation, deferred registration, and frame-local slots. `HALT` finishes a configuration frame;
`RETURN` finishes a deferred body. Finishing a frame removes its loop contexts
and transient resources. Function/menu bindings retain owning programs as long
as their bodies remain callable.

`LOOP_ENTER`, `LOOP_LEAVE`, and `LOOP_CONTROL` follow the version 5 contract.
Transfers clear exited temporary state and unwind sourced-script frames when
necessary. They never cross a function loop scope. Dynamic or
quoted commands resolving to `break` or `continue` use the same mechanism.

Instruction and frame limits apply across child programs, callback-requested
execution, substitutions, and menus, not separately to each nested run.
Callbacks are synchronous in the initial implementation. Host callback time
limits are a separate responsibility; instruction budgets cannot interrupt
arbitrary Perl code.

## Word expansion

One shared word evaluator handles command names, arguments, menu headers,
iterator words, case selectors, and patterns. Its modes are:

* `arguments`: return zero or more argument strings with correct quoting and
  field boundaries.
* `single`: require exactly one value, for command names and selectors; zero
  or multiple values are explicit errors.
* `pattern`: retain quote/escape information required by the pattern matcher.

Raw spelling is authoritative because some IR positions carry only text parts.
The evaluator scans quoting and escapes uniformly; it must not evaluate the
same expansion again from both `raw` and `parts`. Structured parts provide
validated boundaries where available, not pre-expanded values.

Support literal text, single/double quotes, escaped characters and line
continuations, `$name`/`${name}`, positional parameters, and special variables.
Unquoted ordinary and numbered variables split on GRUB whitespace: space, tab,
carriage return and newline. Leading, trailing, and repeated delimiters produce
no empty fields. GRUB does not use `IFS`; vertical tab, form feed, and Unicode
whitespace do not split. Quoted values remain one field, including when empty.

Unquoted `$@` and `$*` split each positional parameter using those same rules.
`"$@"` preserves each parameter as a separate field, including empty parameters;
`"$*"` joins parameters with literal spaces into one field. With no parameters
or no positional scope, each quoted form produces one empty field, and each
unquoted form produces none. These rules also apply to braced forms. Adjacent
word segments append to the first and last produced fields respectively; repeated
expansions concatenate at their shared boundary rather than forming a Cartesian
product. Each field is independently wildcard-expanded afterwards. Functions and
menus read their current positional scope, including mutations by `shift` and
`setparams`; sourced children share it. Implicit positional `for` iteration
instead snapshots the parameters without splitting them.

Device-qualified paths such as `(hd0,gpt1)/vmlinuz` remain strings. Device lookup
is a command/integration concern, not word evaluation.

Arithmetic and command substitutions require explicit evaluators:

* An arithmetic evaluator receives the expression and restricted variable
  access, returns a string, and never uses Perl `eval` on input.
* A substitution evaluator parses and compiles the stored source through the
  supplied compilation capability, executes it with captured transient output,
  and returns the resulting text using documented target-language newline and
  quoting rules.

Missing evaluators produce unsupported-operation errors when encountered.
Parser acceptance of opaque substitution syntax is not proof that the target
GRUB version supports it. The implementation must document its supported
language profile and verify its rules against that target.

Case matching uses a dedicated pattern matcher on expanded, quote-aware
patterns, not direct interpolation into Perl regexes. Case patterns do not
invoke filesystem wildcard expansion; case selectors do.

### Wildcard expansion callback

```perl
sub glob_expand ($env, $pattern, $context) {
    # Query the integration's simulated GRUB devices/filesystem.
    return @complete_matching_paths;
}
```

The optional constructor callback is invoked in **list context**, once for each
expanded word containing an active `*` or `?`. It receives the shared environment,
the complete pattern, and a runtime context supporting `interpreter` and
`record_observation`, with the current instruction location. Source children
inherit the same callback. Command names, arguments, explicit loop words,
menu headers, and case selectors use this expansion path. Positions requiring
one value reject zero or multiple expanded values.

The pattern has already undergone variable expansion and quote removal.
Literal backslashes are encoded as `\\`; quoted, escaped, and translated
`*` and `?` are encoded as `\*` and `\?`. Unquoted variable values can introduce
active wildcards, but a backslash before `*` or `?` in an unquoted variable
protects that wildcard while retaining the literal backslash, as in GRUB.
The callback must honor this protection, including words
mixing literal and active wildcards. Fully protected words do not invoke it.
Field splitting precedes wildcard matching; quoted positional values and
translated segments retain their wildcard protection.

Return zero or more **complete replacement arguments**, each a defined
non-reference string. They are inserted in callback order without splitting,
sorting, deduplication, or further expansion; empty strings are valid matches.
An empty list means no match: retain the original expanded word, without the
pattern's protection escapes. An absent callback has the same literal behavior.
Returning `undef` or an array reference is invalid, not a no-match response.
Exceptions abort with a location-bearing callback error preserving the cause.

This fallback agrees with the standard upstream GRUB 2.12 wildcard translator.
Matching policy belongs to the callback: that translator only considers patterns
beginning with `/`, `(`, or `*`, and supports `*` and `?`, not character classes
or brace expansion. For example, `/boot/vmlinuz-*` can expand, but `vmlinuz-*`
must return no matches under that policy. The runtime passes either pattern
to the callback rather than assuming host-shell semantics. Device and path
components are matched separately; bare leading `*` device matching excludes
partitions, whereas leading `(` can include them. File matching excludes `.`
and `..`, not all dotfiles, and results follow device/filesystem enumeration
order rather than a mandatory sort. An integration claiming upstream
compatibility must implement these rules using its virtual device/filesystem
model. See upstream `grub-core/commands/wildcard.c` and
`grub-core/script/execute.c` at commit
`5ca9db22e8ed0dbebb2aec53722972de0680a463`.

## Generic command dispatch

The host supplies one callback invoked for each non-reserved command using its
expanded name. The interpreter does not cache handler availability or copy a
command registry. No host process execution or shell fallback is provided.

```perl
sub dispatch_command ($environment, $request, $context) {
    # $request is an immutable snapshot:
    # { name => STRING, argv => [STRING, ...],
    #   redirections => [], phase => STRING, location => LOCATION }
    return { status => 0 };
}
```

`$environment` is a restricted mutable handle to the current environment, not
a snapshot; the request is a snapshot. `$context` supplies channel operations,
the current interpreter, location and permitted scheduling capabilities.
Children use the same dispatch callback reference.

The callback may maintain its own dynamic handler map or another resolution
mechanism. For example, handling `insmod` may add simulated module commands to
that map; subsequent dispatch calls, including calls from source children,
immediately see them. Loading a simulated module does not load arbitrary host
code or let configuration text create Perl callbacks.

The runtime expands word operands before calling the handler. The request's
`redirections` array is retained for API compatibility but is always empty:
redirection operands are rejected during validation. No target is opened on
the host. Output channels are not currently implemented.

Resolve interpreter-reserved control operations first, then the explicit
`source` handler, then call generic dispatch. The generic callback returns
`{ type => 'unhandled' }` only when it does not recognize the name; the runtime
then checks runtime function bindings. A recognized command's nonzero status
does not trigger function fallback. If neither mechanism handles the name,
raise an unsupported-operation error. This keeps functions from overriding
interpreter controls or source semantics. Any further target-specific command-name behavior,
such as assignment commands, must be explicitly implemented, not silently
inferred for unknown names.

`shift` and `setparams` are reserved runtime commands resolved after expansion.
`shift` removes one positional argument by default, or the specified count; an
excess count or invalid argument returns status 18 without changing parameters.
Outside a positional scope it succeeds without inspecting arguments. `setparams`
replaces all arguments (including with an empty list), or returns status 17
outside a scope. Source children and their callers see the same changes.
Numeric parsing uses the upstream GRUB 2.12 unsigned 64-bit model; empty
`shift` counts follow upstream's zero-count behavior.

`return` is a reserved runtime command. In a positional scope, no argument
returns the preceding status; one unsigned numeric argument sets the return
status. Invalid arguments produce an error status without transferring control.
Valid commands set the shared return flag and apply command negation.
Compiler-emitted checks direct control through cleanup and frame completion,
which applies caller negation. Outside a positional scope it returns status
18. Invalid numbers return status 10, overflow returns 11, and extra arguments
or trailing characters return 18. Values beyond signed 32-bit range raise an
unsupported-operation error rather than assuming a target-specific C conversion.

**Return execution scope:** `run` and `boot_menu` establish
`local $environment->{return_pending} = 0` for their execution lifetime.
Source children share that flag; normal completion and exceptions release the
binding automatically. Function entry inherits the current flag. Function
completion clears it, even if the function did not execute a `return`.
That reset is explicit: a nested `local` binding would restore the incoming
flag, which differs from upstream GRUB's clearing rule. Source/menu frame
completion does not clear it within the enclosing execution.

**Source and menu boundary:** Compiler-emitted `JUMP_RETURN` instructions check
the flag after statements and at control-flow checkpoints. A return skips the
remaining statements in its current unit, but source/menu loaders proceed to
later units. The first statement of each later unit still executes; its
post-statement check can skip the rest. Called functions inherit the flag and
clear it on completion, allowing subsequent commands to resume. The runtime
does not infer these checkpoints from frame kinds or unit metadata.

Source-child completion still propagates its status through the existing
callback API. Upstream GRUB's `source` command returns zero after loading;
this intentional API difference remains. Parsing and compilation errors still
occur before execution, not incrementally.

An expanded first command word equal to `!` consumes the next expanded word
as the command name. On command completion, success becomes status 1 and any
nonzero GRUB status becomes zero; a missing command returns bad-argument status
18. This also applies when a function or source child completes and to
interpreter loop controls. A `boot` action terminates emulation rather than
returning a status to invert. Callback exceptions and unsupported operations
remain interpreter errors, not GRUB statuses. No diagnostic channel for GRUB
errors is implemented.

The environment handle offers `get_var`, `has_var`, `set_var`, `unset_var`,
`get_persistent`, `set_persistent`, `unset_persistent`, `get_translation`,
`has_translation`, `set_translation`, and `unset_translation`. The context offers
`write_output`, `record_observation`, and access to the current interpreter.
Values and names are validated. Handles must refer to the current runtime
context so any future isolated substitution cannot mutate its parent's maps.

### Translatable strings

The optional `translations` constructor argument is a hash reference mapping
original message keys to translated templates; the runtime copies it. Keys and
values may be arbitrary defined non-reference strings, including empty strings.
If a key is absent, its original message is the template; an explicitly empty
translation is not treated as absent. `get_translation($key)` returns the
stored value or `undef`, `has_translation($key)` tests presence,
`set_translation($key, $value)` adds or replaces a value, and
`unset_translation($key)` removes it. Environment snapshots contain a copied
`translations` hash. Mutating a caller's initial hash or a snapshot has no
effect on the runtime.

A source handler may compile its input, inspect
`$child_program->{translatable_strings}`, then use its environment handle to
register translations before returning an `execute_child` action. Updates are
visible to both child and parent, including after the child returns. Catalog
loading and selecting a locale are the host's responsibility; metadata does
not automatically install translations.

`$"message"` expands as a quoted segment in commands, loop words and menu
headers. Adjacent segments concatenate, spaces stay in one word, and an empty
segment still supplies a word. Translation segments in case patterns are
matched literally, including `*` and `?`. Other case-pattern expansion
restrictions remain in force.

Following upstream GRUB 2.12's `gettext_append`, variable references in the
original message form an allowlist. Only those names can be interpolated in
the translated template; other recognized references are replaced by the empty
string. Interpolated values are not scanned again. Recognized unbraced names
are ASCII identifiers, digit sequences, `?`, and `#`; `${...}` uses the text
up to the next `}`. A dollar sign not beginning one of these forms is literal.
Backslash pairs yield a literal backslash, an odd backslash escapes a dollar
sign, and a backslash before an ordinary character is retained. An unterminated
`${` stops template processing, as in the upstream parser. The source message
is scanned by the same rules, so an escaped reference does not authorize that
variable. An unfinished trailing backslash produces no character.

For translated strings, `#` gives the positional argument count inside a
function or menu scope (also inherited by source children); otherwise it is
looked up in the environment. Other names, including numeric names, use the
environment rather than positional parameters. This differs from normal word
expansion. The current environment API restricts variable names, so numeric and
`#` environment entries cannot be set through that API. These rules describe
the implemented upstream model, not verified Debian-specific behavior.

Callbacks return a validated tagged response:

```perl
{ status => NONNEGATIVE_INTEGER }
{ type => 'unhandled' } # generic dispatch only
{ action => {
    type => 'execute_child', child => CHILD_INTERPRETER,
} }
{ action => {
    type => 'execute_block', block => BLOCK_CAPABILITY, resume => RESUME_CALLBACK,
} }
{ status => NONNEGATIVE_INTEGER, action => {
    type => 'boot', observation => BOOT_RECORD,
} }
```

`execute_child` suspends the caller and schedules a validated child interpreter;
its completion status becomes the command's status. Validate that the child was
constructed for the current interpreter, shares its environment and callbacks,
and has not already been scheduled. No preliminary status is returned for this
action. `boot` terminates the
emulation with a boot observation, without booting anything. It is distinct
from recording a `linux` command: loading a kernel need not terminate a body.

### Command block arguments

The parser accepts one trailing block on a command. Its exact source, including
braces, is appended as the last literal argument without expansion. It also
compiles a deferred body. Generic dispatch receives an opaque capability as
`$request->{block}` and `$context->block`; the separate source handler can use
`$context->block`. Without a block the method returns `undef`. Function
fallback and ordinary reserved commands receive only the source string.
Literal `menuentry` and `submenu` retain their existing specialized handling.

The handler may ignore or retain the capability, or request execution:

```perl
return { action => {
    type => 'execute_block',
    block => $request->{block},
    resume => sub ($environment, $result, $context) {
        return { status => $result->{status} };
    },
} };
```

The runtime suspends the command and runs the body before invoking `resume`.
The result is `{ status => NONNEGATIVE_INTEGER }`; the continuation returns the
same response shapes as a handler except `unhandled`. It may schedule the same
or another block again, return a final status, schedule a source child, or
request boot. A handler can retain the capability and schedule it from a later
callback or run in the same environment. Capabilities are opaque and
environment-bound: forged handles or handles from another environment cause a
callback error. They retain their validated program while referenced and cannot
be serialized into IR.

Execution uses the scheduling frame's current positional, menu, and loop scopes,
shared environment and run-wide limits, with fresh instruction slots. It does not
reparse the source or capture a previous caller's scope. An instruction or frame
limit error, invalid response, or continuation exception aborts explicitly.
`return` propagates through compiler-emitted checks after the continuation;
loop transfers crossing blocks resume intervening handlers before reaching the
target loop. Boot terminates without resuming suspended handlers. Command
negation applies to the handler's final status, not each block invocation.

Invalid callback results and callback exceptions abort with location-bearing
errors. A handler's reported command failure remains an ordinary nonzero
status. Missing command handlers are unsupported-operation errors, never
successful no-ops.

Environment commands such as `set`, `load_env`, and `save_env` are generic-dispatch
implementations using this API. `save_env` updates the in-memory persistent map;
it does not write the system's environment block.

## Explicit source command handler

The runtime invokes the configured source callback after expanding `source`
arguments:

```perl
sub handle_source ($environment, $argv, $context) {
    # $argv is an immutable array of expanded source arguments.
    # The path is normally $argv->[0]; validate arity for the target profile.
    my $text = $virtual_files->read_source($environment, $argv);
    my $ast = GRUB::Config::Parser->parse($text);
    my $program = GRUB::Config::Compiler->compile($ast);
    my $child = GRUB::Config::Runtime->new_child(
        opcodes => $program,
        parent  => $context->interpreter,
    );
    return { action => { type => 'execute_child', child => $child } };
}
```

The callback receives the current shared environment and all expanded source
arguments, not a path guessed by the interpreter. The integration supplies
`$virtual_files`; it resolves paths using that environment and never reads host
files implicitly. Parsing and compilation occur only in the explicit handler,
not while compiling the containing configuration.

On child completion, its variable changes, saved-state updates, functions and
menu registrations are already visible in the parent because the environment
is shared. Only the child's execution frame is removed; shared registrations
retain their owning program. Resume the parent with the child's status.

A loop transfer from a source child may unwind back into the parent using the
version 5 loop context; it must not resume the suspended source command after
that transfer. Exceptions unwind frames without rolling back already-applied
shared state. Missing source capability is an explicit
unsupported-operation error, not generic-dispatch fallback. A source handler
may report an ordinary nonzero status for a modeled command failure, but must
not conceal parsing, compilation or unexpected I/O failures.

## Menu registration and identity

`REGISTER_MENU` evaluates header words when reached, validates the supported
header options, and appends an item to the active menu context. It records:

```perl
{
    key       => 'menu-17',       # opaque runtime identity, not a GRUB ID
    kind      => 'menuentry',    # or 'submenu'
    title     => 'Debian',
    grub_id   => 'debian',       # undef if absent
    index     => 0,              # index within this menu context
    parent    => undef,          # parent submenu runtime key
    options   => {
        class => [...],
        users => 'admin,operator', # only when --users is present
        hotkey => 'a',             # only when --hotkey is present
        unrestricted => 1,         # only when --unrestricted is present
    },
    location  => LOCATION,
    # owning program/body address are private execution bindings
}
```

Stable runtime keys distinguish duplicate titles and GRUB IDs. Registration
order determines indexes. `--source STRING` supplies an inline GRUB script for
the deferred body and is mutually exclusive with a brace-delimited body.
It is not the `source FILE` command and does not invoke `source_command`.
`--users`, `--unrestricted`, and `--hotkey` are retained as metadata for the
host selection callback. They do not enforce authentication or implement
keyboard interaction; a host that needs those behaviors must apply them in its
callback. Unknown header options affecting behavior are errors, not ignored.
Selecting a submenu enters its deferred body in a child menu
context; only then are its items registered. Retain the context for navigating
back without executing its body twice. The runtime captures expanded non-option
header words, including the title, for each entry's positional parameters at
registration. Support for other selection variables and menu options remains
incomplete.

## Default resolution and selection callback

Resolve the current context's active `default` variable, not
`/etc/default/grub`. Configuration execution is responsible for loading
`next_entry`, consulting `saved_entry`, and assigning `default`; the menu
resolver must not apply those precedence rules a second time.

The resolver accepts numeric indexes, exact GRUB IDs, titles, and submenu
selector paths according to the target profile. A path may require entering
submenu bodies to resolve its next component. Missing/stale selectors and
duplicates must follow an explicitly documented fallback policy. Until that
policy is verified against GRUB, report an unresolved selection instead of
guessing. Record whether the candidate came from an explicit selector or a
verified fallback.

```perl
sub select_menu ($items, $selected, $context) {
    # $items: immutable array of public item snapshots for the current menu.
    # $selected: candidate item snapshot, or undef if unresolved.
    return { type => 'item', key => $selected->{key} };
}
```

The first two callback arguments are the menu list and configured selection.
The restricted third argument gives menu path, resolution diagnostics, and
read-only environment access. The callback may return either an actual item or
replacement input:

```perl
{ type => 'item', key => RUNTIME_KEY }
{ type => 'input', input => { type => 'selector', value => STRING } }
{ type => 'input', input => { type => 'script', source => STRING } }
```

For `item`, validate that the key belongs to the offered current menu snapshot.
Never accept a caller-supplied body address. For selector input, resolve it and
offer the resulting selection in the next callback round. For script input,
parse and compile the replacement configuration commands through an explicit
capability, execute them in the current menu/runtime context, then recompute
the candidate and call the callback again. Script input is GRUB input, not host
shell or Perl code. The replacement-input compilation capability is disabled
unless supplied by the host.

Count each replacement-input round against `input_rounds`. Invalid responses,
unresolved item references, and exhausted limits are explicit errors.
When the callback accepts an item, enter its private body binding; for a
submenu, build/offer its child menu. Do not consult timeout or poll real user
input in unattended mode. An unattended callback simply accepts a resolved
candidate or raises an unresolved-selection error.

## Errors, observations, and verification

Structured errors contain `kind`, `message`, program/frame identity, PC,
opcode, and AST path where available. Preserve callback exception causes.
Runtime state snapshots and observations remain available for diagnosis after
failure; exceptions do not claim a successful boot prediction.

Test2 tests should cover instruction/status behavior, frame and loop unwinding,
shared versus isolated state, quoting and expansion boundaries, rejection of
pipeline and redirection IR, callback errors and missing capabilities, runtime menu
registration, duplicate identities, submenu paths, replacement input, and
limits. Use inert callbacks and virtual files, never the machine's boot state.
Also verify shared-environment identity in source children, nested source
execution, source-to-parent loop transfers, retained child function bindings,
and newly available commands after simulated `insmod` dispatch.

Compatibility tests against the target GRUB version and representative Debian
configurations are required before asserting next-kernel correctness. In
particular, verify word semantics, menu fallback, header parsing, persistent
state behavior, and command precedence rather than relying solely on the
compiler's control-flow runner.

Opcode 15 remains reserved and is rejected.
Menu selection is orchestration after configuration execution, while variables,
callbacks and virtual capabilities are interpreter state, not constants in
compiled programs.
