# GRUB::Config

## NAME

`GRUB::Config` is a Perl library for parsing, compiling, and partially
interpreting GRUB configuration scripts.

## SYNOPSIS

```perl
use v5.38;
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

my $text = do { local $/; <> };
my $ast = GRUB::Config::Parser->parse($text);
my $program = GRUB::Config::Compiler->compile($ast);

my $runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($environment, $request, $context) {
        if ($request->{name} eq 'set') {
            my ($name, $value) = $request->{argv}[0] =~ /\A([^=]+)=(.*)\z/s;
            $environment->set_var($name, $value);
            return { status => 0 };
        }
        return { type => 'unhandled' };
    },
);

my $result = $runtime->run($program);
say "status: $result->{status}";
```

The host application supplies command behavior, source-file loading,
wildcard matching, persistent GRUB state, and menu-selection policy through
explicit callbacks. See [`RUNTIME.md`](RUNTIME.md) for callback contracts.

For a convenience interface, `use GRUB::Config` and call
`GRUB::Config->parse($text)`, `GRUB::Config->compile($ast)`, and
`GRUB::Config->run($program, \%options)`. The options are passed as named
arguments to a fresh runtime for each call to `run`.

## DESCRIPTION

The library has three main stages:

1. **Parse** GRUB-like text into an AST while retaining raw word spelling,
   quotes, escapes, block source, and parse-unit boundaries.
2. **Compile** the AST into version 5 GRUB-IR instructions. Compilation does
   not execute commands, expand words, load source files, or read boot state.
3. **Interpret** supported IR instructions with explicit host callbacks and
   in-memory environment/menu state.

This is not `grub-emu`, a GRUB command registry, a shell, or a complete GRUB
implementation. The runtime implements only a documented subset and rejects
unsupported or ambiguous behavior rather than claiming successful emulation.
It is not currently verified against Debian 13 GRUB and must not be used by
itself to predict which kernel will boot.

## LIBRARY STRUCTURE

| Path | Responsibility |
|---|---|
| `lib/GRUB/Config.pm` | Convenience interface to parsing, compilation, and runtime execution. |
| `lib/GRUB/Config/Parser.pm` | Lexer and parser. Produces plain-data AST nodes and preserves raw command words and block source. It does not evaluate variables or load `source` files. |
| `lib/GRUB/Config/Compiler.pm` | Validates AST structure and emits GRUB-IR version 5, deferred bodies, source maps, translation keys, and parse-unit metadata. It performs no runtime I/O. |
| `lib/GRUB/Config/Runtime.pm` | Validates and executes IR; manages variables, positional scopes, functions, menus, loop/return control, wildcard callback integration, source children, and explicit command-block scheduling. |
| `lib/GRUB/Config/Translation.pm` | Shared internal scanner and interpolation helper for translated words. |
| `OPCODES.md` | Compiler/interpreter bytecode and AST-to-IR contract. |
| `RUNTIME.md` | Runtime design, public callback APIs, implementation status, and limitations. |
| `eg/` | Runnable examples showing how a host program can supply integration behavior. |
| `t/` | Test2 test suite for parser, compiler, runtime, and integration examples. |

## INSTALLATION

The library requires Perl 5.38 or newer. Add `lib/` to `@INC` or use the
repository checkout directly:

```sh
perl -Ilib your-program.pl
```

The project has no generated parser step. Run its tests with:

```sh
prove -l t/*.t
```

## EXAMPLES

[`eg/grub-next-boot`](eg/grub-next-boot) is a read-only Debian-oriented example
that loads `/boot/grub/grub.cfg`, reads `/boot/grub/grubenv`, simulates a narrow
set of commands, and reports the selected menu entry's kernel/initrd arguments.
Run it with:

```sh
perl eg/grub-next-boot
perl eg/grub-next-boot --json
```

The example assumes the installed configuration is used and no interactive
selection changes it. It compares a release inferred from the configured
`vmlinuz-*` filename with `uname`; it cannot establish that the image contents
match or identify the initrd loaded for the current boot. Unsupported commands
and filesystem paths stop its assessment. It does not invoke `grub-mkconfig`,
execute GRUB commands, or modify `grubenv`. See its `--help` output and embedded
POD for details.

## LIMITATIONS

The interpreter models only a subset of upstream GRUB behavior. Menu headers
support `--id`, repeatable `--class`, `--users`, `--hotkey`, `--source`,
`--unrestricted`, positional arguments, and `--`. Access-control and hotkey
metadata are exposed to the host's menu-selection callback; the runtime does
not authenticate users or implement keyboard interaction. `--source` is
compiled as the menu body's inline GRUB script, not loaded as a file.
Debian-specific patches and actual firmware/device behavior have not been
verified. Successful interpretation of a configuration does not prove that
GRUB will select or boot the same entry.

Treat configuration files as input data, but do not assume the runtime is a
security sandbox for untrusted IR or host callbacks. The host remains
responsible for filesystem access policy, simulated command implementations,
and callback safety.

## SEE ALSO

[`OPCODES.md`](OPCODES.md), [`RUNTIME.md`](RUNTIME.md), and the upstream
[GNU GRUB manual](https://www.gnu.org/software/grub/manual/grub/grub.html).
