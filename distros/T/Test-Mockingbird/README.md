## Name

Test::Mockingbird - Advanced mocking library for Perl with support for
dependency injection, spies, call ordering, constructor interception, and
async Future mocking

## Version

Version 0.15

## Synopsis

```perl
use Test::Mockingbird;

# Mocking (shorthand form)
mock 'My::Module::method' => sub { 'mocked' };

# Mocking (longhand form)
mock('My::Module', 'method', sub { 'mocked' });

# Spying
my $spy = spy 'My::Module::method';
My::Module::method('arg1');
my @calls = $spy->();   # ( ['My::Module::method', 'arg1'], ... )

# Dependency injection
inject 'My::Module::Dependency' => $mock_object;

# Batch dependency injection
inject_all('My::Module', {
    DB     => $mock_db,
    Logger => $mock_logger,
});

# Constructor interception
intercept_new 'My::Service' => $stub_obj;
intercept_new 'My::Service' => sub { My::Double->new(@_[1..$#_]) };

# Unmock one layer
unmock 'My::Module::method';

# Restore everything
restore_all();

# Call ordering
spy 'A::fetch';
spy 'B::process';
A::fetch();
B::process();
assert_call_order('A::fetch', 'B::process');
clear_call_log();
```

## Description

Test::Mockingbird provides mocking, spying, dependency injection,
call-order verification, and constructor interception for Perl test suites.

## Diagnostics

["diagnose\_mocks"](#diagnose_mocks) returns a structured hashref of all active mock layers;
["diagnose\_mocks\_pretty"](#diagnose_mocks_pretty) returns the same as a human-readable multi-line
string.

Each installed layer records:

```
type          -- category (mock, spy, inject, mock_return, ...)
installed_at  -- file and line number of the outermost user call site
```

## Limitations

- A misspelled method name is mocked without complaint

    `mock 'My::Module::fecth' => sub { ... }` installs a new sub called
    `fecth`; the real `fetch` is left untouched and a test relying on the mock
    may pass for the wrong reason.  Check with `can` (or `diagnose_mocks()`)
    when a mock seems to have no effect.

- Names with non-ASCII characters

    Package and method names are used as given, so any name Perl accepts under
    `use utf8` (e.g. `Café::prix`) can be mocked, spied on, injected and
    restored.  `mock_core()` only accepts ASCII builtin names, which covers
    every Perl builtin.

- Call-through to an inherited method does not consult `AUTOLOAD`

    When `spy()`, `before()`, `after()`, `around()` or `async_spy()` wrap a
    method the package does not declare itself, they call through to the first
    implementation found in the package's parent classes (looked up at call
    time, so a later mock of the parent is seen). If there is none they die with
    `"Undefined subroutine"`; an `AUTOLOAD` is not tried.

- Prototype mismatch warning from `spy()`

    `spy()` installs its wrapper directly without going through `mock()`,
    so `Scalar::Util::set_prototype` is not applied. Wrapping a prototyped
    function with `spy()` still emits a `Prototype mismatch` warning. Use
    `mock()` with a delegating wrapper if warning-free wrapping is required.

- No nested deep\_mock scopes

    [Test::Mockingbird::DeepMock](https://metacpan.org/pod/Test%3A%3AMockingbird%3A%3ADeepMock) calls `restore_all()` at scope exit, which
    removes every active mock. Nested `deep_mock` blocks cause the inner exit
    to also tear down the outer mocks. Do not nest `deep_mock` calls.

- Thread safety

    The internal state (`%mocked`, `%mock_meta`, `@call_log`) is per-process
    lexical state. Concurrent threads that install and restore mocks will race.
    Do not use this module in threaded test harnesses without external locking.

- Spy return value is a flat list

    `spy()` and `async_spy()` return a coderef that yields a flat list of
    call records. A future version may return an arrayref to reduce stack
    pressure; the API is not yet changed to avoid breaking callers.

- Private-function encapsulation

    Functions prefixed with `_` are private by convention but are not enforced
    at runtime (`Sub::Private` is not activated). White-box tests in `t/unit.t`
    call private functions directly. If `Sub::Private` enforcement is added, a
    testing-interface export mechanism will be required.

## Methods

### Mock

Replace a method with a coderef.

```perl
mock('My::Module', 'method', sub { 'mocked' });
mock 'My::Module::method' => sub { 'mocked' };
```

Mocks stack in LIFO order. Each `mock()` call saves the current CODE slot
(or notes that there is none, if the package does not declare the method)
and installs the replacement. `unmock()` pops one layer; `restore_all()`
drains all.

A method the package only inherits can be mocked in that package alone:

```perl
mock 'My::Child::greet' => sub { 'mocked' };   # My::Parent unaffected
unmock 'My::Child::greet';                      # inherits again
```

Removing the last layer empties the package's CODE slot, so method lookup
reaches the parent class again, exactly as before the mock.

If the original carries a Perl prototype, the same prototype is stamped onto
the replacement coderef before installation, suppressing `Prototype mismatch`
warnings.

#### Api Specification

##### Input

```
target      -- Str, 'Pkg::method' or ('Pkg', 'method')
replacement -- CodeRef
```

##### Output

```
returns: undef
```

#### Messages

```
"Package, method and replacement are required for mocking"
    -- package, method or replacement missing (undef, '' or false)
"mock: replacement for 'Pkg::method' must be a coderef"
    -- replacement is a string or a non-CODE reference
```

### Unmock

Restore the previous implementation of a mocked method (one layer).

```
unmock('My::Module', 'method');
unmock 'My::Module::method';
```

If the package did not declare the method before it was mocked, removing
the last layer empties its CODE slot: an inherited method is found through
`@ISA` again, and a method defined nowhere is once more undefined (a direct
call dies with `"Undefined subroutine"` and `->can()` returns false).
The typeglob itself and its other slots (e.g. a package variable of the same
name) are kept, so previously compiled direct calls still see later mocks.

#### Api Specification

##### Input

```
target -- Str, 'Pkg::method' or ('Pkg', 'method')
```

##### Output

```
returns: undef
```

#### Messages

```
"Package and method are required for unmocking" -- target missing
```

### Before

Run a hook before a method, then call the original and return its value.

```perl
before 'My::Module::method' => sub { my @args = @_; ... };
before('My::Module', 'method', sub { ... });
```

The hook receives the same `@_` that the original would have received. Its
return value is discarded. The original is always called and its return value
is passed to the caller unchanged. Context (list / scalar / void) is
preserved.

Uses the same LIFO mock stack as `mock()`: `unmock()` peels one layer,
`restore_all()` drains all. `diagnose_mocks()` records the layer type as
`'before'`.

#### Api Specification

##### Input

```
target -- Str, 'Pkg::method' or ('Pkg', 'method')
hook   -- CodeRef; receives (@original_args), return value discarded
```

##### Output

```
returns: undef
```

#### Messages

```
"Package, method and hook are required for before()" -- target or hook missing or non-CODE
```

### After

Run a hook after a method and return the original's value.

```perl
after 'My::Module::method' => sub { my @args = @_; ... };
after('My::Module', 'method', sub { ... });
```

The original is called first. Its return value is captured, then the hook is
called with the same `@_` that the original received. The hook's return
value is discarded and the original's return value is passed to the caller
unchanged. Context (list / scalar / void) is preserved.

If the original throws, the exception propagates immediately and the hook is
**not** called. Use `around()` if you need to run code unconditionally after
the original.

Uses the same LIFO mock stack as `mock()`: `unmock()` peels one layer,
`restore_all()` drains all. `diagnose_mocks()` records the layer type as
`'after'`.

#### Api Specification

##### Input

```
target -- Str, 'Pkg::method' or ('Pkg', 'method')
hook   -- CodeRef; receives (@original_args), return value discarded
```

##### Output

```
returns: undef
```

#### Messages

```
"Package, method and hook are required for after()" -- target or hook missing or non-CODE
```

### Around

Replace a method with a hook that receives the original coderef as its first
argument.

```perl
around 'My::Module::method' => sub {
    my ($orig, @args) = @_;
    my $result = $orig->(@args);   # call original
    return $result * 2;            # modify return value
};

around('My::Module', 'method', sub {
    my ($orig, @args) = @_;
    return $orig->(@args);
});
```

The hook receives `($orig_coderef, @original_args)`. It may call `$orig`
zero or more times with any arguments. Its return value becomes the return
value of the method. The hook is responsible for context handling when that
matters.

`around()` is the preferred alternative to `mock()` when you need to call
through to the original: it captures the original and passes it as the first
argument, avoiding the boilerplate of a separate `\&{...}` capture.

Uses the same LIFO mock stack as `mock()`: `unmock()` peels one layer,
`restore_all()` drains all. `diagnose_mocks()` records the layer type as
`'around'`.

#### Api Specification

##### Input

```
target -- Str, 'Pkg::method' or ('Pkg', 'method')
hook   -- CodeRef; receives ($orig_coderef, @original_args)
```

##### Output

```
returns: undef
```

#### Messages

```
"Package, method and hook are required for around()" -- target or hook missing or non-CODE
```

### Mock\_Scoped

Create a scoped mock that restores automatically when the guard goes out of scope.

#### Single-Method Forms

```perl
my $g = mock_scoped 'My::Module::method' => sub { 'mocked' };
my $g = mock_scoped('My::Module', 'method', sub { ... });
```

#### Multi-Method Forms

```perl
my $g = mock_scoped('My::Module',
    fetch  => sub { 'mocked_fetch'  },
    save   => sub { 'mocked_save'   },
);

my $g = mock_scoped(
    'My::Module::fetch'  => sub { 'mocked_fetch'  },
    'Other::Module::save' => sub { 'mocked_save'  },
);
```

All mocked methods are restored when `$g` goes out of scope.

#### Api Specification

##### Input

```
args -- four recognised forms (see above)
```

##### Output

```
returns: Test::Mockingbird::Guard
```

#### Messages

```
"mock_scoped: unrecognised argument form" -- none of the four forms matched
"mock_scoped: expected coderef for '$target'" -- non-CODE value provided
```

### Spy

Wrap a method so that every call is recorded. The original method is still
called and its return value is passed back to the caller.

```perl
my $spy = spy 'My::Module::method';
My::Module::method('arg');
my @calls = $spy->();   # ( ['My::Module::method', 'arg'], ... )
restore_all();
```

Returns a coderef that, when invoked, returns the list of captured call
records. Each record is an arrayref `[ $full_method, @args ]`.

#### Api Specification

##### Input

```
target -- Str, 'Pkg::method' or ('Pkg', 'method')
```

##### Output

```
returns: CodeRef   # yields list of call records on invocation
```

#### Messages

```
"Package and method are required for spying" -- target missing or incomplete
```

### Inject

Inject a mock dependency into a package.

```perl
inject('My::Module', 'Dependency', $mock_object);
inject 'My::Module::Dependency' => $mock_object;
```

Injecting `undef` is valid; use argument count (not definedness of the
third argument) to distinguish shorthand from longhand.

#### Api Specification

##### Input

```
package    -- Str
dependency -- Str
value      -- Any (including undef)
```

##### Output

```
returns: undef
```

#### Messages

```
"Package and dependency are required for injection" -- missing name, or a
    two-argument call whose target has no '::'
```

### Inject\_All

Inject multiple dependencies into a package in one call.

```perl
inject_all('My::Service', {
    DB     => $mock_db,
    Logger => $mock_logger,
});
```

An empty hashref is a no-op. Each pair is equivalent to a separate
`inject()` call and participates in the same mock stack.

#### Api Specification

##### Input

```
package      -- Str
dependencies -- HashRef
```

##### Output

```
returns: undef
```

#### Messages

```
"inject_all requires a package name"            -- undef or empty package
"inject_all requires a hashref of dependencies" -- second arg not a HashRef
```

### Intercept\_New

Intercept the `new` constructor of a class.

```perl
intercept_new 'My::Service' => $stub_obj;
intercept_new 'My::Service' => sub { My::Double->new(@_[1..$#_]) };
```

When given a plain value (including undef), every call to
`My::Service->new` returns that value. When given a coderef, every
call invokes the coderef with the original arguments (including the class
name as the first argument) and returns its result.

This is a thin wrapper around `mock()`; `restore_all()`, `unmock()`,
and `diagnose_mocks()` all work identically.

#### Api Specification

##### Input

```
class   -- Str (non-empty)
factory -- Any; CodeRef invoked per call, or scalar returned verbatim
```

##### Output

```
returns: undef
```

#### Messages

```
"intercept_new requires a class name"                    -- undef/empty class
"intercept_new requires a replacement object or coderef" -- factory missing
```

### Mock\_Core

Override a CORE Perl builtin globally via `CORE::GLOBAL`.

```perl
# Intercept 'warn' for code compiled after this point
mock_core 'warn' => sub {
    my ($call_warn, @msgs) = @_;
    push @captured, @msgs;   # capture without emitting
};

# Call through to the real builtin via $call_builtin
mock_core 'stat' => sub {
    my ($call_stat, $file) = @_;
    return $call_stat->($file);   # delegates to CORE::stat
};

unmock 'CORE::GLOBAL::warn';   # peel one layer
restore_all();                 # drain all layers
```

The replacement receives `($call_builtin, @original_args)`, mirroring the
`around()` API.  `$call_builtin` is a coderef that calls `CORE::$name`
directly, bypassing any other `CORE::GLOBAL` override.  Builtins with a
fixed argument list, such as `time`, `index` and `substr`, get their
arguments passed by position.  A few builtins take arguments that no coderef
can pass on (`tie`, `pos`, `dbmopen`, `dbmclose`): they can still be
mocked, but calling `$call_builtin` croaks.

The override is installed in `CORE::GLOBAL::$name`, which is Perl's
documented mechanism for intercepting named builtins.  It affects all
packages globally.

**Compile-time semantics:** `CORE::GLOBAL` overrides are visible to code
compiled _after_ the override is installed.  To intercept calls in a module
under test, install the mock _before_ loading that module (a `BEGIN` block
works).  Already-compiled call sites (including direct calls in the current
test file) are not affected at runtime.  Use string `eval` when you need
code compiled in the same test run to see the override.

The wrapper carries the same prototype as `CORE::$name` so that call-site
argument binding (such as the `_` prototype that reads `$_` when no
argument is given) is preserved.

Participates in the same LIFO mock stack as `mock()`.  `unmock`,
`restore()`, and `restore_all()` accept `'CORE::GLOBAL::$name'` as the
target.  `diagnose_mocks()` records the layer type as `'mock_core'`.

**Limitation:** builtins whose prototype begins with `&` (`sort`, `map`,
`grep`) require a literal code block at the call site and cannot be wrapped.

#### Api Specification

##### Input

```
name        -- Str, CORE builtin name (no 'CORE::' prefix required)
replacement -- CodeRef; receives ($call_builtin, @original_args)
```

##### Output

```
returns: undef
```

#### Messages

```
"mock_core requires a builtin name and a replacement coderef" -- wrong arg types
"mock_core: '$name' is not a valid identifier"               -- name has punctuation
"mock_core: '$name' is not an overridable Perl builtin"      -- unknown builtin
"mock_core: cannot call through to CORE::$name: ..."         -- $call_builtin
    called for a builtin whose arguments cannot be delegated
```

### Restore\_All

Restore all mocked methods and injected dependencies.

```
restore_all();            # restore everything
restore_all 'My::Module'; # restore only My::Module's mocks
```

When called with a package name, the mocks in that package **and its
sub-packages** are restored: `restore_all('My::Module')` also restores
`My::Module::Helper::fn`, but not `My::ModuleX::fn`. The call-order log is
pruned the same way.

#### Api Specification

##### Input

```
package -- Str, optional
```

##### Output

```
returns: undef
```

### Restore

Restore all mock layers for a single method target.

```
restore 'My::Module::method';
```

If the method was never mocked this is a no-op.

#### Api Specification

##### Input

```
target -- Str
```

##### Output

```
returns: undef
```

#### Messages

```
"restore requires a target" -- undef target
```

### Mock\_Return

Mock a method to always return a fixed value.

```perl
mock_return 'My::Module::method' => 42;
```

#### Api Specification

##### Input

```
target -- Str
value  -- Any
```

##### Output

```
returns: undef
```

#### Messages

```
"mock_return requires a target and a value" -- target undefined
```

### Mock\_Exception

Mock a method to always throw an exception.

```perl
mock_exception 'My::Module::method' => 'something went wrong';
```

#### Api Specification

##### Input

```
target  -- Str
message -- Str
```

##### Output

```
returns: undef
```

#### Messages

```
"mock_exception requires a target and an exception message" -- either missing
```

### Mock\_Sequence

Mock a method to return a sequence of values over successive calls.
The last value repeats when the sequence is exhausted.

```perl
mock_sequence 'My::Module::method' => (1, 2, 3);
```

#### Api Specification

##### Input

```
target -- Str
values -- Array (one or more)
```

##### Output

```
returns: undef
```

#### Messages

```
"mock_sequence requires a target and at least one value" -- empty value list
```

### Mock\_Once

Install a mock that fires exactly once. After the first call the previous
implementation is automatically restored.

```perl
mock_once 'My::Module::method' => sub { 'temporary' };
```

#### Api Specification

##### Input

```
target -- Str
code   -- CodeRef
```

##### Output

```
returns: undef
```

#### Messages

```
"mock_once requires a target and a coderef" -- missing or non-CODE factory
```

#### Pseudocode

```perl
parse target → (package, method)
wrapper = sub {
    result = code(@_)
    unmock(package, method)   -- pop this very layer
    return result
}
install wrapper via mock() with TYPE='mock_once'
```

### Assert\_Call\_Order

Assert that the named methods were called in left-to-right order.

```
assert_call_order('A::fetch', 'B::process', 'C::save');
```

Produces one TAP ok/not-ok line and returns a boolean. Intervening calls
to other methods are ignored.

#### Api Specification

##### Input

```
methods -- Array of Str (two or more fully-qualified names)
```

##### Output

```
returns: Bool
```

#### Messages

```
"assert_call_order requires at least two method names" -- fewer than two given
```

### Clear\_Call\_Log

Clear the call-order log without restoring mocks or spies.

```
clear_call_log();
```

`restore_all()` also clears the log automatically.

#### Api Specification

##### Input

```
none
```

##### Output

```
returns: undef
```

### Diagnose\_Mocks

Return a structured hashref of all currently active mock layers.

```perl
my $diag = diagnose_mocks();
# $diag->{'My::Pkg::method'} = {
#   depth            => 1,
#   layers           => [ { type => 'mock_return', installed_at => '...' } ],
# }
```

#### Api Specification

##### Input

```
none
```

##### Output

```
returns: HashRef
```

### Diagnose\_Mocks\_Pretty

Return a human-readable multi-line string of all active mock layers.

#### Api Specification

##### Input

```
none
```

##### Output

```
returns: Str
```

## Support

This module is provided as-is without any warranty.

Please report bugs at [https://github.com/nigelhorne/Test-Mockingbird/issues](https://github.com/nigelhorne/Test-Mockingbird/issues).

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## See Also

- [Test Dashboard](https://nigelhorne.github.io/Test-Mockingbird/coverage/)
- [Test::Mockingbird::Async](https://metacpan.org/pod/Test%3A%3AMockingbird%3A%3AAsync)
- [Test::Mockingbird::DeepMock](https://metacpan.org/pod/Test%3A%3AMockingbird%3A%3ADeepMock)
- [Test::Mockingbird::TimeTravel](https://metacpan.org/pod/Test%3A%3AMockingbird%3A%3ATimeTravel)

## Repository

[https://github.com/nigelhorne/Test-Mockingbird](https://github.com/nigelhorne/Test-Mockingbird)

## Formal Specification

Notation: `mocked[t]` is the saved-slot stack for target `t` (head = most
recent), `sym[t].CODE` its CODE slot, `declared(t)` whether a sub of that
name exists in the package (`exists &t`), and `name(x)` means
`defined(x) ∧ x ≠ ''`.  `saved(t)` is `sym[t].CODE` if `declared(t)`,
else `undef`.  `resolve(p, m)` is `sym[p::m].CODE` if `declared(p::m)`,
else a delegator that at call time invokes the first defined `a::m` for
`a` in `tail(linear_isa(p)) ⌢ ⟨UNIVERSAL⟩`, or croaks `"Undefined
subroutine &p::m called"`.

### Mock

```
mock ≙
  ∀ pkg, meth : Str; replacement : CodeRef •
    pre  name(pkg) ∧ name(meth) ∧ ref(replacement) = 'CODE'
    let  t = pkg::meth •
    post mocked'[t] = ⟨saved(t)⟩ ⌢ mocked[t]
         ∧ sym'[t].CODE = replacement
         ∧ (saved(t) ≠ undef ⇒ prototype(replacement) = prototype(saved(t)))
         ∧ mock_meta'[t] = ⟨{ type, installed_at, original_existed }⟩ ⌢ mock_meta[t]
```

### Unmock

```
unmock ≙
  ∀ t : Str •
    mocked[t] = ⟨⟩ ⇒ no change
    mocked[t] ≠ ⟨⟩ ⇒
      let prev = head(mocked[t]) •
      post mocked'[t] = tail(mocked[t]) ∧ mock_meta'[t] = tail(mock_meta[t])
           ∧ restore_slot(t, prev)

restore_slot(t, prev) ≙
    prev ≠ undef                  ⇒ sym'[t].CODE = prev
    prev = undef ∧ t ∈ CORE::GLOBAL ⇒ t ∉ dom(stash')
    prev = undef ∧ t ∉ CORE::GLOBAL ⇒ sym'[t].CODE = ∅
                                    ∧ sym'[t] = sym[t] on every other slot
                                    ∧ t ∈ dom(stash')
```

### Before

```
before ≙
  ∀ pkg, meth : Str; hook : CodeRef •
    pre  name(pkg) ∧ name(meth) ∧ ref(hook) = 'CODE'
    let orig = resolve(pkg, meth) •
      post mock(pkg::meth, wrapper)
           ∧ wrapper(@args) ≙ hook(@args); orig(@args)   -- caller's context
```

### After

```
after ≙
  ∀ pkg, meth : Str; hook : CodeRef •
    pre  name(pkg) ∧ name(meth) ∧ ref(hook) = 'CODE'
    let orig = resolve(pkg, meth) •
      post mock(pkg::meth, wrapper)
           ∧ wrapper(@args) ≙ let ret = orig(@args) • hook(@args); ret
           ∧ orig dies ⇒ hook not called
```

### Around

```
around ≙
  ∀ pkg, meth : Str; hook : CodeRef •
    pre  name(pkg) ∧ name(meth) ∧ ref(hook) = 'CODE'
    let orig = resolve(pkg, meth) •
      post mock(pkg::meth, wrapper) ∧ wrapper(@args) ≙ hook(orig, @args)
```

### Mock\_Scoped

```
mock_scoped ≙
  install all mocks via mock()
  ∧ return Guard(full_methods)
  ∧ Guard.DESTROY ⇒ ∀ m ∈ full_methods • unmock(m)
```

### Spy

```perl
spy ≙
  ∀ pkg, meth : Str •
    pre  name(pkg) ∧ name(meth)
    let t = pkg::meth; orig = resolve(pkg, meth) •
    post mocked'[t] = ⟨saved(t)⟩ ⌢ mocked[t]
         ∧ sym'[t].CODE = wrapper ∧ prototype(wrapper) = prototype(orig)
         ∧ wrapper(@args) ≙ calls' = calls ⌢ ⟨[t, @args]⟩
                           ∧ call_log' = call_log ⌢ ⟨t⟩
                           ∧ orig(@args)
         ∧ returns sub { calls }
```

### Inject

```perl
inject ≙
  ∀ pkg, dep : Str; val : Any •
    pre  name(pkg) ∧ name(dep)
    let t = pkg::dep •
    post mocked'[t] = ⟨saved(t)⟩ ⌢ mocked[t] ∧ sym'[t].CODE = sub { val }
```

### Inject\_All

```
inject_all ≙
  ∀ pkg : Str; deps : HashRef •
    post ∀ (k,v) ∈ deps • inject(pkg, k, v)
```

### Intercept\_New

```perl
intercept_new ≙
  ∀ class : Str; factory : Any •
    pre  class ≠ '' ∧ @args ≥ 2
    let  rep = (factory : CodeRef) ? factory : sub { factory } •
      post mock("${class}::new", rep)
```

### Mock\_Core

```perl
mock_core ≙
  ∀ name : Str; replacement : CodeRef •
    pre  _is_core_overridable(name) ∧ ref(replacement) = 'CODE'
    let  t         = CORE::GLOBAL::name •
    let  call_core = core_delegator(name, prototype(CORE::name)) •
    let  wrapper   = sub { replacement(call_core, @_) } •
      post sym'[t].CODE = wrapper
           ∧ prototype(wrapper) = prototype(CORE::name) // '@'
           ∧ mocked'[t] = ⟨defined(sym[t].CODE) ? sym[t].CODE : undef⟩ ⌢ mocked[t]

core_delegator(name, proto) ≙
    call_core(@a) = CORE::name(@a) with @a passed by position for a
    fixed-slot proto, as $a[0] for '_', as @a otherwise; if no such call
    compiles, call_core croaks "mock_core: cannot call through to ...".
```

### Restore\_All

```perl
restore_all ≙
  global: ∀ t ∈ dom(mocked) • restore_slot(t, last(mocked[t]))
          ∧ mocked' = {} ∧ mock_meta' = {} ∧ call_log' = []
  scoped: ∀ t ∈ dom(mocked) • t =~ /^\Qpkg\E::/ ⇒
              restore_slot(t, last(mocked[t])) ∧ t ∉ dom(mocked') ∪ dom(mock_meta')
          ∧ call_log' = [ e ∈ call_log | e !~ /^\Qpkg\E::/ ]
          -- sub-packages (pkg::Inner::m) match; pkgX::m does not
```

### Restore

```
restore ≙
  ∀ t : Str •
    pre  defined(t)
    post t ∈ dom(mocked) ⇒ restore_slot(t, last(mocked[t]))
         ∧ t ∉ dom(mocked') ∪ dom(mock_meta')
```

### Mock\_Return

```perl
mock_return ≙
  ∀ target : Str; value : Any •
    post sym_table'[target].CODE = sub { value }
```

### Mock\_Exception

```perl
mock_exception ≙
  ∀ target : Str; msg : Str •
    post sym_table'[target].CODE = sub { croak msg }
```

### Mock\_Sequence

```perl
mock_sequence ≙
  ∀ target : Str; values : Seq(Any) •
    pre  |values| ≥ 1
    post let queue = values •
      sym_table'[target].CODE = sub { head(queue) if |queue|=1 else shift(queue) }
```

### Mock\_Once

```perl
mock_once ≙
  ∀ target : Str; code : CodeRef •
    post sym_table'[target] = sub {
      result = code(@args)
      unmock(target)
      return result
    }
```

### Assert\_Call\_Order

```
assert_call_order ≙
  ∀ expected : Seq(Str) •
    pre  |expected| ≥ 2
    post result = (∀ i • ∃ p_i : ℕ | p_0 < p_1 < … ∧ call_log[p_i] = expected[i])
```

### Clear\_Call\_Log

```
clear_call_log ≙ post call_log' = []
```

### Diagnose\_Mocks

```
diagnose_mocks ≙
  returns { target ↦ { depth, original_existed, layers } | target ∈ dom(mocked) }
```

### Diagnose\_Mocks\_Pretty

```
diagnose_mocks_pretty ≙ stringify(diagnose_mocks())
```

## Licence and Copyright

Copyright 2025-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
