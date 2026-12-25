# Compiler/interpreter contract: GRUB-IR version 5

**Status: GRUB-IR version 5 contract with a restricted compiler/runtime profile.**

## Completeness assessment

The earlier design established linear instructions and absolute addresses but
did not define instruction operands, command-status propagation, temporary
storage, runtime registration, or calls across compiled
programs. Those details are necessary for independent compiler and interpreter
implementations. This document defines the approved contract below.

The AST can represent more syntax than the compiler accepts. In upstream
[GRUB 2.12's grammar](https://github.com/rhboot/grub2/blob/grub-2.12/grub-core/script/parser.y),
`|`, `<`, and `>` are declared as tokens but have no pipeline or redirection
productions. The compiler rejects pipeline nodes and redirection operands,
including in deferred bodies and loop-control commands. Quoted and escaped
operator characters remain word content. The parser is unchanged and can
still represent these constructs; its acceptance is not evidence that GRUB
accepts them.

The parser also recognizes `$(...)` as an opaque command-substitution word
part, but upstream GRUB 2.12's lexer does not recognize command substitution.
This is a parser extension, not a missing GRUB runtime feature. The runtime
rejects it explicitly; no command-substitution evaluator is required for
upstream GRUB 2.12 conformance.

The runtime rejects programs containing opcode 15 or redirection operands
during validation, even in unreachable code, before dispatching commands.
The numerical opcode remains reserved. Version 3 programs are no longer
accepted. Debian-specific patches have not been verified.

This restriction alone does not establish GRUB 2.12 conformance. The existing
compiler also accepts constructs such as `&&`, `||`, and `case` that the
upstream 2.12 grammar does not provide as operators or statements. They remain
supported as existing non-GRUB extensions pending a separate conformance
change.

The parser changes previously made for this contract are:

* `for` nodes include `explicit_in => 0|1`, distinguishing an omitted `in`
  clause from an explicit list, including an empty list. The compiler rejects
  older ASTs without that field rather than guessing.
* The parser rejects redirections on `menuentry` and `submenu` headers instead
  of discarding them. Such headers remain unsupported.
* `!` is a word, including in command-name and argument positions. The runtime
  recognizes it as a modifier only after expansion of the command words.

Source locations are currently absent from AST nodes. Compiler errors must
identify an AST path; source-located diagnostics require a later parser change.
Likewise, correct bytecode cannot recover syntax that the parser already
misinterpreted. Parser conformance to the upstream GRUB grammar remains a
separate prerequisite for claiming compatibility with GRUB.

## Representation

Requires Perl 5.38 or newer. Programs and operands contain only plain scalars,
arrays, and hashes, with no callbacks, blessed objects, or executable Perl.

```perl
{
    format     => 'GRUB-IR',
    version    => 5,
    entry      => 0,
    slots      => 3,
    constants  => [...],
    translatable_strings => ['message', ...],
    parse_units => [{ start => 0, end => 2 }, ...],
    code       => [
        [opcode_id, operand, ...],
        ...
    ],
    source_map => [...],
}
```

Instruction addresses are zero-based indexes into `code`, not byte offsets.
Constant references and temporary-slot references are also zero-based indexes.
Branch targets must designate existing instructions in the same program.
`slots` is the number of frame-local temporary slots required.
`source_map` is parallel to `code`; each element contains an AST path and may
contain a source location if supplied by the caller.

`parse_units` is a mandatory ordered array of half-open instruction ranges.
Ranges partition the main code before `HALT` and each menu/submenu body before
its `RETURN`; function bodies do not have independent units. Blank and
comment-only lines are represented by zero-length ranges. Empty input or an
empty menu body also has a synthetic unit containing the emitted `SET_STATUS`.
GRUB's config-file loader skips some comment lines before parsing; this parser
retains them as empty units.
Ranges are metadata: normal execution follows the instructions, including
compiler-emitted return checks, without interpreting unit boundaries. The runtime
validates their coverage and rejects older program versions.

`translatable_strings` is a deduplicated array of literal message keys extracted
from executable words, including deferred function and menu bodies, loop words,
and case words. Order is deterministic for the compiled program, but is not
guaranteed to match source order. Keys may be empty. The compiler extracts each
unquoted `$"..."` segment, not similar text in single or ordinary double quotes
or an escaped dollar sign. Within a segment `\"` becomes `"`, backslash-newline
is removed, and pairs of backslashes remain pairs in the key; other backslashes
are retained. Substitution bodies are opaque and are not scanned. Arithmetic
substitution is currently unsupported. `$(...)` is accepted by this parser as
an extension but is not part of upstream GRUB 2.12 syntax. Compilation does
not load `source` files; compile them separately to obtain their keys.

The array is advisory metadata, not a translation catalog or a runtime
dependency; the runtime expands words from their preserved raw spelling.
The array may be omitted. If present, it must be an array of
distinct defined non-reference strings. IR consumers should not infer that a
message has a translation merely because its key appears here.

Constants are immutable strings or operand records. The compiler copies AST
data so subsequent caller mutation cannot alter the program. Equal constant
records may be interned. The IR has no promises about a serialized binary
layout; a disassembler should display symbolic opcode names.

The main instruction range ends with `HALT`. Deferred function and menu bodies
are appended after it and end with `RETURN`. They cannot be
entered by ordinary main-program fall-through. They share the program's
constant pool but execute with fresh temporary slots.

## Operand records

### Words and commands

A word record retains its raw spelling and any parsed arithmetic parts:

```perl
{ type => 'word', raw => '"$prefix"/file', parts => [...] }
```

Words are not unquoted or expanded during compilation. The interpreter's word
evaluator is responsible for GRUB quoting, variable expansion, and any other
supported word semantics. Word `parts` may contain `text`,
`arithmetic_expression`, and `command_substitution` nodes. A command substitution
has `source` containing the text inside `$(...)`; nested syntax remains opaque
and is never executed by the compiler. This parser-only extension is not
accepted by upstream GRUB 2.12, so the interpreter reports it unsupported.
Opaque arithmetic parts remain expressions for that evaluator; lack of an
arithmetic evaluator is an explicit runtime error. Device-qualified paths such
as `(hd0,gpt1)/vmlinuz` remain raw word text.

Field splitting and positional-list expansion are runtime word semantics and
require no additional opcode or IR metadata. The runtime builds fields before
wildcard expansion, preserving quote protection and empty quoted arguments.
See `RUNTIME.md` for GRUB whitespace, `$@`/`$*`, and scope rules.

Version 2 added the `command_substitution` word-part type. Version 3 added
runtime loop tracking and loop-control instructions, retaining earlier opcode
IDs. Version 4 requires parse-unit metadata and unit-entry function registration.
Version 5 adds deferred command block operands; older versions are rejected.
The raw spelling is authoritative for quoting and expansions; some word
positions, including loop words and case patterns, are
currently represented only as raw text.

Filesystem wildcard expansion requires no new opcode or IR version. Preserved
raw spelling lets the runtime distinguish active `*`/`?` from quoted, escaped,
and translated literals after variable expansion. The optional `glob_expand`
callback receives a complete protected pattern and returns an ordered list of
complete replacement arguments. Empty results (or an absent callback) retain
the original expanded word; successful results are not re-expanded. Callback
failures and invalid results are explicit runtime errors. The compiler performs
no matching or filesystem I/O. See `RUNTIME.md` for protection encoding,
single-value constraints, and the host's GRUB matching responsibilities.

A command record has one name word and one ordered operand stream:

```perl
{
    name => WORD,
    operands => [WORD, WORD, ...],
    block => { source => '{ ... }', address => BODY_ADDRESS }, # optional
}
```

The optional block source includes the original braces; its address starts a
deferred body ending in `RETURN`. Nested block bodies are separate deferred
ranges. The runtime validates these entries just like other deferred bodies,
and does not execute them at command dispatch unless requested by the handler.
The source is passed as the last literal argument; a host handler also receives
an opaque executable capability. Blocks do not introduce independent parse
units. See `RUNTIME.md` for scheduling and continuation semantics.

The command name is not an argument. The raw `arguments` array and parsed
`argument_nodes` must agree in length and spelling. Inconsistent AST views
are compile errors, not grounds for guessing. Prefix, interleaved, and
here-document redirections are rejected rather than discarded.

### Registration records

A function registration record contains a raw function name and a body address.
A menu registration record contains its kind (`menuentry` or `submenu`), header
word records, and, for a brace-delimited body, a body address. Headers are
evaluated at registration time, not compile time; bodies are deferred. A record
without an address is valid only when its evaluated header supplies `--source`;
the runtime parses and compiles that option's string as inline body source.
Providing both `--source` and a brace-delimited body is an error.

Neither function nor menu declarations are installed in static global tables.
For each top-level or menu-body unit, the compiler emits its direct function
registrations before any executable statements in that unit, preserving their
definition order and the incoming status. Later units register only when reached.
Menu declarations and function definitions nested in existing non-GRUB
extensions remain registered when reached. Runtime bindings refer to both the
owning program and body address.

### Patterns

A case-pattern record contains ordered alternative raw word patterns. The
compiler removes an optional opening `(` and separates alternatives on
unquoted pattern-separator tokens supplied by the AST. Malformed pattern token
sequences are compile errors. Pattern evaluation and matching belong to the
interpreter, not Perl's regex engine.

## Opcode table

`C` denotes a constant index, `A` an instruction address, and `S` a temporary
slot index. Opcode IDs are fixed for format version 5.

| ID | Instruction | Effect |
| --- | --- | --- |
| 0 | `HALT` | Finish the main program, returning current status. |
| 1 | `COMMAND C` | Evaluate and dispatch a command record; set status. |
| 2 | `JUMP A` | Set PC to `A`; preserve status. |
| 3 | `JUMP_SUCCESS A` | Jump if status is zero; otherwise advance. |
| 4 | `JUMP_FAILURE A` | Jump if status is nonzero; otherwise advance. |
| 5 | `SET_STATUS N` | Set status to the specified nonnegative integer. |
| 6 | `NOT_STATUS` | Set status to 1 if it was zero, otherwise to 0. |
| 7 | `REGISTER_FUNCTION C` | Install a runtime function binding; set status to zero. |
| 8 | `RETURN` | Complete a deferred body and resume its caller with current status. |
| 9 | `REGISTER_MENU C` | Register a menu entry/submenu and deferred body; set status to zero. |
| 10 | `ITER_INIT S C MODE` | Create an iterator in slot `S`; preserve status. |
| 11 | `ITER_NEXT S C A` | Assign next value to variable named by `C`; jump to `A` on exhaustion; preserve status. |
| 12 | `EXPAND_ONE S C` | Evaluate one case selector word into `S`; preserve status. |
| 13 | `CASE_NO_MATCH S C A` | Jump to `A` if patterns `C` do not match slot `S`; preserve status. |
| 14 | `CLEAR_SLOT S` | Release temporary data in `S`; preserve status. |
| 15 | Reserved (formerly `PIPELINE C`) | Rejected during runtime validation; never emitted by the compiler. |
| 16 | `SAVE_STATUS S` | Copy status into slot `S`; preserve status. |
| 17 | `RESTORE_STATUS S` | Restore status from slot `S`. |
| 18 | `LOOP_ENTER C` | Push the loop descriptor in `C`, associated with the current frame and program; preserve status. |
| 19 | `LOOP_LEAVE` | Pop the current loop descriptor; preserve status. |
| 20 | `LOOP_CONTROL C` | Evaluate a `break` or `continue` control record and transfer control as specified below. |
| 21 | `JUMP_RETURN A` | Jump to address A if the shared return flag is set; preserve status. |

`MODE` is `explicit` or `positional`. `ITER_INIT` expands the word-list
constant once for `explicit`, including an empty list. `positional` takes the
current frame's positional arguments, preserving argument boundaries. Iteration
state belongs to the current frame; recursive calls cannot overwrite it.

Normal instruction completion advances PC by one except for jumps, `RETURN`,
`HALT`, and a successful `LOOP_CONTROL` transfer. Instructions may suspend while a command handler or deferred body
runs; PC advances only when that operation completes.

### Loop control

Each `LOOP_ENTER` refers to a descriptor with `break_address`,
`continue_address`, `status_slot`, `owned_slots`, and, for `for`, an
`iterator_slot`. Addresses refer to the descriptor's owning program;
slots refer to its owning frame. The interpreter pushes this context before
the condition or first iteration and pops it at the matching `LOOP_LEAVE`.

`LOOP_CONTROL` refers to `{ kind => 'break'|'continue', command => RECORD }`,
where `command` has the normal ordered word operands. Evaluate
its operands using command expansion; never
dispatch it to an external command. With no count, use 1. One evaluated
positive integer count selects that many enclosing active loops, capped at the
number of active loops. An invalid count or multiple arguments produces a
nonzero command status without transferring control. With no active loop, a
valid control command succeeds with status zero and falls through.

On transfer, discard contexts for loops inside the target and clear their
owned slots. Also clear the target's owned slots except its `status_slot` and
its optional `iterator_slot`, and set its saved status to the control
command's status. Normally that status is zero; a `!` modifier can invert it.
`break` jumps to `break_address`, whose cleanup restores the
saved status, clears target loop state and executes `LOOP_LEAVE`. `continue`
jumps to `continue_address`, keeping the target loop context and iterator.
The cleanup includes temporaries belonging to constructs such as `case` that
the transfer exits.

Loop contexts are runtime state, not inferred from instruction addresses.
Function calls start a fresh loop-control scope; a `break` inside a called
function does not target its caller's loop.
When a sourced script shares the caller's loop-control scope, a transfer must
unwind intervening execution frames and resume in the target context's program
and frame. Contexts must not cross a function scope boundary.
An ordinary `COMMAND` whose expanded name is `break` or `continue` must use
the same loop-control semantics; quoted or dynamically constructed names are
not classified as specialized nodes by the parser.

## Runtime state and calls

Function and menu frames own mutable positional scopes shared with sourced
children. Expansion and positional iterators consult
the current scope.

Expanded command names `shift` and `setparams` are reserved controls that
modify the current positional scope; see `RUNTIME.md` for arguments and statuses.

The expanded command name `return` is reserved. In a function frame it
validates its status and unwinds the function frame and its loop contexts,
preserving negation and caller continuations; see `RUNTIME.md` for boundaries.

`return` sets the shared return flag when a positional scope exists.
`JUMP_RETURN` implements the compiler's command-list and control-flow checks.
Function completion clears the flag; source and menu completion do not.
See `RUNTIME.md` for the source/menu boundary and source-status difference.

The interpreter owns PC, status, variables, runtime function bindings, menu
registrations, transient channels, and an in-memory persistent-state overlay.
A frame owns its program reference, PC, temporary slots, positional-scope
reference, and return continuation. Calls allocate new frames.

`COMMAND` dispatches through a generic host callback and runtime function
bindings, with interpreter-reserved controls and an explicit source handler
resolved first. If the expanded command name is `!`, the next expanded word
is the command name and its completion status is inverted as described in
`RUNTIME.md`. The callback can recognize new commands dynamically, for
example after simulated `insmod`. An explicit unhandled response permits
function fallback; a command failure does not. A function binding enters its deferred body with evaluated
arguments and returns its status. Command-name resolution policy must match the
target GRUB version; the IR does not pre-resolve functions during compilation.

`source` is an ordinary `COMMAND`, not a special compile-time include.
Only a caller-provided source handler may load text, parse it, compile a new
program, and construct a child interpreter from that program and the current
parent. The child shares the parent's environment object and callbacks while
using its own execution frame. The handler returns a child-execution action
for scheduling rather than recursively running it inside the callback. Return
continuations retain the caller's program as well as its address, so addresses
in different programs cannot be confused.

No instruction may execute host shell commands, evaluate Perl source, or mutate
live boot state. Persistent writes update the runtime overlay; subsequent reads
see those changes. Unsupported operations raise a structured runtime error;
they do not manufacture a success status.

## AST lowering rules

* Lists compile statements in order. Separators must be only `;` or newline.
  Empty lists set status to zero.
* Commands become `COMMAND` with a copied command record. Blocks inline their
  lists. Legacy manually constructed `negation` nodes compile their operand
  followed by `NOT_STATUS`; the parser does not produce them for `!`.
* An `and_or` chain compiles its first operand, then a conditional jump around
  each right operand (`JUMP_FAILURE` for `&&`, `JUMP_SUCCESS` for `||`).
  Evaluate the chain left-to-right; skipped operands leave status unchanged.
* Pipeline nodes and redirection operands are compile errors, not silently
  lowered, ignored, or interpreted as commands.
* `if` clauses compile condition lists and failure jumps to the next clause.
  Successful branches jump to the common end. If no clause matches and there
  is no `else`, set status to zero. Otherwise return the chosen body's status.
* `while` and `until` use condition lists and forward/backward jumps. Normal
  exit preserves the terminating condition's status, even with no iterations.
  A `break` exits separately with the control command's status. Register the
  loop before evaluating the condition and release its slots and runtime
  context at either exit.
* `for` uses `ITER_INIT`, `ITER_NEXT`, the body, and a backward jump. Preserve
  the last body status, initially zero. `explicit_in => 1` selects explicit
  iteration over `words` (which can be empty); `explicit_in => 0` selects
  positional-argument iteration. Clear iterator storage at normal exit.
* Literal `break` and `continue` nodes compile to `LOOP_CONTROL`; their operands
  remain unevaluated in the control record. Loop nesting and dynamic counts
  are resolved by the interpreter at execution time.
* `case` evaluates the selector once with `EXPAND_ONE`, then emits pattern tests
  and bodies. `;;` exits, `;&` enters the next body without testing, and `;;&`
  resumes tests at the next arm. A final unterminated arm exits. No matched arm
  returns zero. Tests preserve the last executed body's status. Clear selector
  storage at normal exit.
* Functions and menu declarations emit registration instructions referencing
  deferred bodies. A submenu body creates its entries only when the interpreter
  enters it in the appropriate menu context.

Other runtime control transfer (for example, `return`) must unwind frames and
loop state explicitly. Compiler-generated temporary slots are discarded when
their frame exits.

The compiler emits `JUMP_RETURN` after each executable statement in a list.
Its target is the list's end, or the current unit's end for top-level and menu
lists. It also emits checks after `if` conditions, loop conditions and bodies,
and case-extension bodies. Those targets bypass branches or iteration and
reach normal cleanup without restoring an obsolete loop status. There is no
pre-command return check: a later unit executes its first statement even with
the flag set. Unit-entry function registrations precede these checks.
Function lists target their terminal `RETURN`; source/menu units continue to
the next unit. The runtime simply follows the emitted addresses.

## Validation and acceptance

Compilation is pure: no command execution, expansion, file loading, or host I/O.
Unknown node types, inconsistent command views, malformed operators, or missing
required AST information produce errors with AST paths.

Parsing and compilation process a whole input before any of its units execute.
A syntax error in a later unit therefore prevents execution of earlier units
in that input, unlike GRUB's incremental parse/execute loading. This is an
accepted timing difference: the emulator does not serve as a GRUB syntax
validator or reproduce loader-specific syntax-error recovery. Errors are still
reported explicitly. Unit boundaries and unit-entry function registration
complete original item 10 within this scope; incremental error timing is not
planned work.

Before returning a program, the compiler checks opcode arity, operand types,
constant/slot/address bounds, and terminal instructions for deferred bodies.
Version mismatches and malformed input programs must also be rejected by the
interpreter before execution.

Compiler tests use Test2 and verify instruction shapes, fixup targets, deferred
body placement, command operand order, conditional short-circuiting, loops,
case fall-through, and runtime registration placement. A small test-only
instruction runner may validate control flow and status without implementing
GRUB commands or exposing host capabilities. Production interpreter
implementation is separate from compiler implementation.
