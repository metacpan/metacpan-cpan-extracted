[![Actions Status](https://github.com/kfly8/Test2-Tools-FastCheck/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/kfly8/Test2-Tools-FastCheck/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/Test2-Tools-FastCheck.svg)](https://metacpan.org/release/Test2-Tools-FastCheck)
# NAME

Test2::Tools::FastCheck - Property-based testing for Test2, ported from fast-check

# SYNOPSIS

```perl
use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

property 'reversing twice gives the same list' => [ fc->array(fc->integer) ], sub ($numbers) {
    is [ reverse reverse @$numbers ], $numbers;
};

done_testing;
```

Try it in your browser, and read the guide: [https://fastcheck.kobaken.co/](https://fastcheck.kobaken.co/)

# DESCRIPTION

Instead of checking a few examples picked by hand, a property tells what has to be true
for _any_ input. This module generates the inputs, 100 by default. Whenever one of them
makes the property fail, it looks for a simpler input still failing before reporting it.
That step is called shrinking.

```perl
property 'sorts numbers' => [ fc->array(fc->nat) ], sub ($numbers) {
    my @sorted = sort @$numbers;    # oops, sorts them as strings
    ok !(grep { $sorted[$_] < $sorted[ $_ - 1 ] } 1 .. $#sorted), 'sorted';
};

# Failed test 'sorts numbers'
# at t/sort.t line 8.
# Property failed after 1 tests
# { seed => 258, path => "0:1:2:6", end_on_failure => 1 }
# Counterexample: [[2,10]]
# Shrunk 3 time(s)
# Got error: Failed assertion 'sorted' at t/sort.t line 7.
```

This is a port of [fast-check](https://fast-check.dev/) v5.0.1, a library for JavaScript.
Given the same seed, both produce the same values and the same counterexamples, except for the
["DIFFERENCES WITH FAST-CHECK"](#differences-with-fast-check). Its documentation is worth reading: most of it applies here,
once `fc.camelCase({ minLength: 1 })` is written `fc->snake_case(min_length => 1)`.

# FUNCTIONS

Both are exported by default.

## property $name, \\@arbitraries, $code, %parameters

Runs `$code` many times with values coming from the arbitraries, and emits **one** assertion
called `$name`. A run fails if any of its assertions fails, or if it dies. Assertions come from
any tool based on Test2, [Test::More](https://metacpan.org/pod/Test%3A%3AMore) included.

`$code` may be an `async sub`, see ["ASYNCHRONOUS CODE"](#asynchronous-code). Otherwise, what it returns is ignored. On the other hand, at least one assertion must have been
executed by the runs. See ["PARAMETERS"](#parameters) for `%parameters`. Returns true if the property holds.

`$code` must not modify the arrays, hashes and objects it receives: shrinking starts from them, so the counterexample can
be wrong, and the search may never end. Work on a copy, such as `my @copy = @$numbers`. The same goes for the functions
given to `map`, `chain`, `chain_until` and `filter`, and for the values coming from `fc->gen`, from the functions
of `fc->func` and from `fc->iterator`. fast-check works the same way, see
[dubzzz/fast-check#3237](https://github.com/dubzzz/fast-check/issues/3237).

## fc

Gives access to everything else, as methods: `fc->integer`, `fc->pre`...

# REPLAYING A FAILURE

Each report comes with a line such as

```perl
{ seed => 258, path => "0:1:2:6", end_on_failure => 1 }
```

Pass these parameters to `property` to directly start from the counterexample:

```perl
property 'sorts numbers' => [ fc->array(fc->nat) ], sub ($numbers) { ... },
    seed => 258, path => "0:1:2:6", end_on_failure => 1;
```

With `seed` only, all the runs are played again.

Once the bug is fixed, remove these parameters: with them, the property tries the same values at each
execution, and stops looking for new failures. Consider keeping the counterexample instead, with
`examples => [ [ [ 2, 10 ] ] ]`.

# PARAMETERS

- num\_runs

    Number of successful runs required, 100 by default.

- seed

    Integer from which everything is derived. A new one is picked for each property by default, so that
    each execution tries other values. Only set it to replay a failure.

- path

    Where to start from, only makes sense along with `seed`.

- end\_on\_failure

    Report the first failure, without shrinking it.

- examples

    Array reference of lists of values to be executed first: `examples => [ [ 1, 'a' ], [ 2, 'b' ] ]`.
    They count among the `num_runs` runs.

- verbose

    0 by default. 1 to report all the failing values encountered, 2 to report all the runs.

- max\_skips\_per\_run

    Number of values that can be rejected by ["fc->pre($condition)"](#fc-pre-condition) for each run, 100 by default.

- plugins, no\_global\_plugins, no\_default\_plugins

    See ["PLUGINS"](#plugins).

- random\_type

    Code reference building a random generator from a seed. Defaults to xorshift128+.

`fc->configure_global(%parameters)` changes the defaults for the whole process. It also accepts
`base_size` (see ["Size"](#size)) and `default_size_to_max_when_max_specified`.
See also `fc->read_configure_global` and `fc->reset_configure_global`.

The environment variable `FAST_CHECK_NUM_RUNS` changes the number of runs without editing the tests:

```
FAST_CHECK_NUM_RUNS=10000 prove -l t
```

It takes precedence over `configure_global`, but not over the `num_runs` of a property.
Only `property` reads it, not `fc->assert` and the like.

# PRECONDITIONS

## fc->pre($condition)

Drops the current run if the condition is false: it is neither a success nor a failure.

```perl
property 'division' => [ fc->integer, fc->integer ], sub ($x, $y) {
    fc->pre($y != 0);
    is int($x / $y) * $y + fmod($x, $y), $x;
};
```

The condition may be a match: `fc->pre($text =~ /\d/)`. If it has a capture group, use `scalar`,
otherwise the run is also dropped when what has been captured is false, such as `0`:

```
fc->pre(scalar($text =~ /(\d+)/));
```

Prefer arbitraries that directly produce acceptable values when most of them would be dropped.

# ARBITRARIES

An arbitrary knows how to generate values, and how to shrink them. Constraints are given as a list of
pairs or as a hash reference. An unknown constraint is an error.

## Numbers, booleans and dates

```perl
fc->integer(min => -10, max => 10)     # 32-bit signed integers by default
fc->nat                                # 0 .. 2**31 - 1
fc->nat($max)
fc->max_safe_integer                   # -(2**53 - 1) .. 2**53 - 1
fc->max_safe_nat
fc->big_int(min => $x, max => $y)      # Math::BigInt
fc->double(min => 0, max => 1, max_excluded => 1)
fc->float(min => 0)                    # numbers fitting in a 32-bit float
fc->boolean                            # !!0 or !!1
fc->falsy                              # !!0, undef, 0, '0' or ''
fc->date(min => $x, max => $y)         # Time::Piece, UTC
```

`double` and `float` generate infinities and NaN unless told otherwise. Constraints: `min`, `max`,
`min_excluded`, `max_excluded`, `no_default_infinity`, `no_nan`, `no_integer`.

The bounds of `date` are numbers of seconds since the epoch, or objects having a method `epoch`.

## Strings

```perl
fc->string(min_length => 1, max_length => 10, unit => 'grapheme')
fc->string(unit => fc->constant_from('a', 'b'))
fc->string_matching(qr/^[a-z]+-\d{3}$/)
fc->base64_string
fc->mixed_case(fc->constant('hello'))   # hELlo
fc->lorem(max_count => 3, mode => 'sentences')
fc->uuid(version => [ 4, 7 ])
fc->ulid
fc->json                                # see also json_value
```

Strings are made of characters: encode them if you need bytes. The `unit` tells what they are made of:

- grapheme-ascii (default)

    Printable characters of ASCII.

- grapheme

    Any printable grapheme, possibly made of several characters. The length is a number of graphemes.

- grapheme-composite

    Any printable grapheme made of one character.

- binary

    Any character, except the surrogates.

- binary-ascii

    `"\x00"` to `"\x7f"`.

- an arbitrary

    Whatever it produces.

`string_matching` understands most of the syntax of Perl. As a regex matches anywhere in a string,
add `^` and `$` if you do not want extra characters around. Not supported: the flags `i` and `l`,
lookaheads, lookbehinds, backreferences, possessive quantifiers, `\b` and the like. They are reported as
errors. Anchors are only honored at the beginning and at the end of the regex, or of a branch of it:
the strings generated for `/a^b/` do not match.

## Internet

```perl
fc->ip_v4          fc->ip_v4_extended     fc->ip_v6
fc->domain         fc->email_address
fc->web_url(valid_schemes => ['https'], with_query_parameters => 1, with_fragments => 1)
fc->web_authority(with_ip_v4 => 1, with_ip_v6 => 1, with_ip_v4_extended => 1, with_user_info => 1, with_port => 1)
fc->web_path       fc->web_segment        fc->web_query_parameters     fc->web_fragments
```

All of them but `ip_*` accept `size`. `web_url` passes `authority_settings` to `web_authority`.

## Arrays

```perl
fc->array(fc->nat, min_length => 1, max_length => 10)
fc->unique_array(fc->nat, selector => sub ($n) { $n % 10 })
fc->tuple(fc->nat, fc->string)                      # [ 3, 'abc' ]
fc->subarray([ 1 .. 5 ], min_length => 2)           # keeps the order
fc->shuffled_subarray([ 1 .. 5 ])
fc->sparse_array(fc->nat, max_length => 10)         # with holes, see exists
```

The `comparator` of `unique_array` is `SameValue` (default), `SameValueZero`, `IsStrictlyEqual` or
a code reference receiving two selected values. Constraints of `sparse_array`: `min_num_elements`,
`max_num_elements`, `max_length`, `no_trailing_hole`, `size`.

## Hashes and any value

```perl
fc->record({ id => fc->uuid, name => fc->string }, required_keys => ['id'])
fc->dictionary(fc->string, fc->nat, min_keys => 1, max_keys => 5)
fc->object                              # hash of anything
fc->anything(max_depth => 2)
fc->json_value                          # what can be encoded in JSON
```

All the keys of a `record` are required by default. Its arbitraries can also be given as an array
reference. The order matters when it comes to getting the same values from the same seed: keys of
hash references are sorted, those of array references are used in the order they have been written.

`object` and `anything` accept `key`, `values`, `max_depth`, `max_keys`, `size`, `depth_size`,
`string_unit`, `with_big_int`, `with_date`, `with_object_string` and `with_sparse_array`.

## Choices

```perl
fc->constant($value)
fc->constant_from('red', 'green', 'blue')
fc->map_to_constant({ num => 26, build => sub ($n) { chr(97 + $n) } }, { num => 10, build => sub ($n) { "$n" } })
fc->option(fc->nat)                     # undef from time to time
fc->option(fc->nat, nil => 'none', freq => 2)
fc->oneof(fc->nat, fc->string)
fc->oneof({ weight => 5, arbitrary => fc->nat }, { weight => 1, arbitrary => fc->string })
fc->oneof({ with_cross_shrink => 1 }, fc->constant(undef), $complex)
```

`constant_from` shrinks to its first value, so put the simplest one first.

The optional first parameter of `oneof` accepts `max_depth`, `depth_size`, `depth_identifier` and
`with_cross_shrink`: shrink towards the first arbitrary, whatever the one the value comes from.

## Combining arbitraries

```perl
$arb->map(sub ($value) { ... })         # transform
$arb->filter(sub ($value) { ... })      # keep the ones for which it returns true
$arb->chain(sub ($value) { $other_arb })
fc->chain_until($arb, sub ($value) { $other_arb_or_undef })
fc->no_shrink($arb)
fc->no_bias($arb)
fc->limit_shrink($arb, 100)
fc->clone($arb, 2)                      # [ $value, $same_value ]
```

`map` accepts a second function doing the opposite. It makes it possible to shrink values given as
`examples`, or from `mixed_case`. It must die when receiving something `map` cannot produce.

## Recursive structures

```perl
my $tree = fc->letrec(sub ($tie) {
    return {
        tree => fc->oneof({ depth_size => 'small', with_cross_shrink => 1 }, $tie->('leaf'), $tie->('node')),
        node => fc->record({ left => $tie->('tree'), right => $tie->('tree') }),
        leaf => fc->nat,
    };
})->{tree};
```

`fc->memo(sub ($n) { ... })` returns a function building an arbitrary given a maximal depth. Called from itself
without argument, it builds the level below:

```perl
my $nested;
$nested = fc->memo(sub ($n) {
    my $leaf = fc->nat;
    return $n <= 1 ? $leaf : fc->oneof($leaf, fc->tuple($nested->(), $nested->()));
});
my $up_to_three_levels = $nested->(3);

my $graph = fc->entity_graph(
    { employee => { name => fc->string }, team => { name => fc->string } },
    {
        employee => { team    => { arity => '1', type => 'team' }, manager => { arity => '0-1', type => 'employee', strategy => 'successor' } },
        team     => { members => { arity => 'inverse', type => 'employee', forward_relationship => 'team' } },
    },
);
```

`entity_graph` produces `{ employee => [...], team => [...] }`, with entities referring to each other.
Arities: `0-1`, `1`, `many`, `inverse`. Strategies: `any`, `exclusive`, `successor` (no cycles).
Constraints: `initial_pool_constraints` and `unicity_constraints`. Entities linked in cycles are not
released by Perl, avoid millions of runs.

## Functions and lazy values

```perl
fc->func(fc->nat)              # pure: same arguments, same value
fc->compare_func               # for sort
fc->compare_boolean_func       # lower than
fc->iterator(fc->nat)          # $it->next, $it->take(5)
fc->gen                        # values requested by the test itself
fc->context                    # $ctx->log('...'), printed with the counterexample

property 'gen' => [ fc->gen ], sub ($g) {
    my $size = $g->(nat => 10);              # same as fc->nat(10)
    my $name = $g->(fc->string);
    ...
};
```

## Model based testing

```perl
property 'my list behaves like an array' => [ fc->commands([
    fc->integer->map(sub ($n) { PushCommand->new($n) }),
    fc->constant(PopCommand->new),
]) ], sub ($commands) {
    fc->model_run(sub { +{ model => { size => 0 }, real => MyList->new } }, $commands);
    ok 1;
};
```

A command is an object with `check($model)` (can it be executed?), `run($model, $real)` (executes it on both
sides, dies in case of a mismatch), and an optional `to_string`. To replay a failure, pass the `replay_path` printed
with the counterexample to `commands`, in addition to `seed` and `path`. Constraints: `max_commands`,
`size`, `replay_path`, `disable_replay_log`.

## Size

Arrays, strings, hashes... have no maximal length by default, but we do not want to generate gigantic values.
`size` tells how large they are: `xsmall`, `small` (default), `medium`, `large`, `xlarge`, `max`, or relative to
the default one: `-1`, `+1`, `=`... With `small`, an array has at most `2 * min_length + 10` items,
even when a larger `max_length` has been given. Use `size => 'max'` to go up to `max_length`.

`depth_size` does the same for recursive structures. Shrinking `large` arrays may take a very long time, see
["fc->interrupt\_after\_time\_limit($milliseconds, fail\_on\_interrupt => 1)"](#fc-interrupt_after_time_limit-milliseconds-fail_on_interrupt-1).

# PLUGINS

```perl
property $name => \@arbitraries, $code, plugins => [ fc->timeout(100) ];
```

## fc->before\_each($code), fc->after\_each($code)

Called around each run. `before_each` may return a function to be called after the run. All of them may be asynchronous.

## fc->timeout($milliseconds)

Fails if a run lasts longer. It gets aborted if it is waiting for something [asynchronous](#asynchronous-code).
Otherwise, this is checked once it has ended.

## fc->interrupt\_after\_time\_limit($milliseconds, fail\_on\_interrupt => 1)

Stops running or shrinking after the time limit, in the same way. Without `fail_on_interrupt`, what has been executed so
far decides on the result.

## fc->skip\_equal\_values, fc->ignore\_equal\_values

Do not execute the property twice for the same values. With `skip_equal_values`, other values are
requested to replace them. With `ignore_equal_values`, the previous result is used.

## fc->unbiased

Do not generate small values and values close to the bounds more often than others.

## fc->default\_reporter(no\_error\_in\_report => 1)

The one in charge of the report of `fc->assert`, always there unless `no_default_plugins` is set.

## fc->install\_global\_plugin($plugin), fc->reset\_global\_plugins

Plugins for all the properties. Pass `'post'` as second parameter to run after the ones given to the property.

# ASYNCHRONOUS CODE

Whatever the event loop is, `property` waits for what its function returns, and fails if this fails:

```perl
use Future::AsyncAwait;

property 'keeps what has been stored' => [ fc->string, fc->string ], async sub ($key, $value) {
    await $store->set($key, $value);
    my $stored = await $store->get($key);
    is $stored, $value;
};
```

It has to be the instance of one of these classes, `async sub` gives one:

- [Future](https://metacpan.org/pod/Future) and its subclasses: [IO::Async::Future](https://metacpan.org/pod/IO%3A%3AAsync%3A%3AFuture), [Future::Mojo](https://metacpan.org/pod/Future%3A%3AMojo), [AnyEvent::Future](https://metacpan.org/pod/AnyEvent%3A%3AFuture), the ones of [Future::IO](https://metacpan.org/pod/Future%3A%3AIO).
- [Mojo::Promise](https://metacpan.org/pod/Mojo%3A%3APromise), [Promise::XS](https://metacpan.org/pod/Promise%3A%3AXS), or [Promises](https://metacpan.org/pod/Promises) having an event loop as its backend.
- The condition variables of [AnyEvent](https://metacpan.org/pod/AnyEvent), also used by the threads of [Coro](https://metacpan.org/pod/Coro).
- Any other class following [Future::AsyncAwait::Awaitable](https://metacpan.org/pod/Future%3A%3AAsyncAwait%3A%3AAwaitable), or known by `fc->register_awaitable`.

None of them is required to install or to use this module.

## Race conditions

Most of the time, operations end in the order in which they have been started. `fc->scheduler` generates other orders:
it holds the results of the asynchronous operations, and releases them one by one, in an order depending on the seed.

```perl
package SearchBox {
    sub new ($class, $search) { bless { search => $search, results => undef }, $class }

    # Called whenever the query changes
    async sub type ($self, $query) {
        $self->{results} = await $self->{search}->($query);
        return;
    }
}

property 'shows the results of the last query' => [
    fc->scheduler, fc->array(fc->constant_from('perl', 'raku'), min_length => 1)
], async sub ($scheduler, $queries) {
    my $search = $scheduler->schedule_function(search => async sub ($query) { "about $query" });
    my $box    = SearchBox->new($search);
    my @typed  = map { $box->type($_) } @$queries;

    await $scheduler->wait_idle;
    is $box->{results}, "about $queries->[-1]", 'results';
};

# Counterexample: [fc->scheduler_for('
# -> [task2] function::search("raku") resolved with value "about raku"
# -> [task1] function::search("perl") resolved with value "about perl"'),["perl","raku"]]
```

Here, the results of the first query replace the ones of the second query, when they come last. The order itself does not
get shrunk, only the other values do. The methods are:

- schedule($awaitable, $label, $metadata)

    Holds the outcome of an operation already started. Returns what the code under test has to wait for.

- schedule\_function($name, $code)

    Returns a function with the same results as `$code`, once released. The name is only there for the report.

- schedule\_sequence(\[ $code, { builder => $code, label => '...' }, ... \])

    Operations that have to be executed one after the other, while others may be released in between. Returns an object having
    `done` and `faulty` to know its state, and `task` to wait for its end.

- wait\_idle

    Releases everything, including what gets scheduled in the meantime.

- wait\_next($count)

    Releases `$count` operations, even if they have not been scheduled yet.

- wait\_for($awaitable)

    Releases operations until this one is settled. Returns the same result.

- count, report

    How many operations are waiting for their release, and the list of all of them: `type`, `id`, `label`, `metadata`,
    `status` and `value`.

Everything started has to be released: waiting for an operation which is still held never ends. `fc->timeout` turns
this into a failure. Also keep what `async sub` returns until the end of the run, as `@typed` does: [Future::AsyncAwait](https://metacpan.org/pod/Future%3A%3AAsyncAwait)
stops the ones nobody refers to.

## fc->scheduler\_for($order)

A scheduler releasing the operations in a given order, for a test reproducing a bug. Copy it from the counterexample,
or give the numbers of the operations: `fc->scheduler_for([ 2, 1 ])`.

## fc->scheduler(future\_class => 'Mojo::Promise')

The scheduler returns the same kind of objects as the ones it receives. Until it has received any, it returns what
`async sub` would return at this place or, without any `async sub`, instances of the only class having been loaded.
`future_class` is required when there are several of them. `scheduler_for` has it too.

## fc->async\_model\_run($setup, $commands)

Same as `fc->model_run`, when `$setup`, `check` or `run` are asynchronous. Returns something to wait for:

```perl
property 'my store behaves like a hash' => [ fc->commands([ ... ]) ], async sub ($commands) {
    await fc->async_model_run(async sub { +{ model => {}, real => await connect_to_store() } }, $commands);
    ok 1;
};
```

## fc->scheduled\_model\_run($scheduler, $setup, $commands)

Same, with commands that are themselves operations of the scheduler: what they have started without waiting for it may end
after the next commands. As only one operation is released at a time, `run` must not wait for another operation of the same
scheduler.

## fc->register\_awaitable($class, then => $code, defer => $code, wait => $code)

Describes another class of promises. For instance, [Promise::ES6](https://metacpan.org/pod/Promise%3A%3AES6) with the event loop of AnyEvent:

```perl
fc->register_awaitable(
    'Promise::ES6',
    # Calls one of the functions with the outcome
    then => sub ($promise, $on_done, $on_fail) { $promise->then($on_done, $on_fail); return },
    # A new one, and two functions to settle it
    defer => sub ($class_or_instance) {
        my ($done, $fail);
        my $promise = Promise::ES6->new(sub { ($done, $fail) = @_ });
        return ($promise, $done, $fail);
    },
    # Runs the event loop until it is settled. Returns its result, or dies.
    wait => sub ($promise) {
        my ($error, $result);
        my $end = AnyEvent->condvar;

        $promise->then(
            sub ($value) { $result = $value; $end->send },
            sub ($reason) { $error = [$reason]; $end->send }
        );
        $end->recv;

        die $error->[0] if $error;
        return $result;
    },
);
```

# WITHOUT TEST2

```perl
fc->assert(fc->property(fc->nat, fc->nat, sub ($x, $y) { $x + $y >= $x }), num_runs => 1000);
```

`fc->assert` dies with the report if the property fails, and does nothing otherwise. `fc->check` does not die: it
returns the details of the execution (`failed`, `counterexample`, `seed`, `counterexample_path`...).

With them, a run fails if the function dies **or returns a defined false value**. End it with `return;` when
its result is not meant to be checked. The function may be asynchronous. Both wait for the end of the runs: they do not return
anything to wait for, contrary to the ones of fast-check.

## fc->sample($arbitrary, $num\_values), fc->statistics($arbitrary, $classify, %parameters)

Have a look at what an arbitrary produces.

```perl
say fc->stringify($_) for fc->sample(fc->email_address, 5);
fc->log_statistics(fc->statistics(fc->nat, sub ($n) { $n < 100 ? 'small' : 'large' }, num_runs => 1000));
```

## fc->stringify($value)

Perl code giving the value back, in ASCII. Define a method `FC_TO_STRING` to choose how your objects are printed. Define
`FC_CLONE` if they are stateful, so that each run gets a fresh copy.

# WRITING AN ARBITRARY

Combining the existing ones is enough most of the time. Otherwise, extend
`Test2::Tools::FastCheck::Arbitrary`:

```perl
package EvenArbitrary;
use v5.36;
use parent 'Test2::Tools::FastCheck::Arbitrary';
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Value;

sub new ($class) { bless {}, $class }

# $bias_factor: undef, or generate a small value one time out of $bias_factor
sub generate ($self, $mrng, $bias_factor) {
    return Test2::Tools::FastCheck::Value->new(2 * $mrng->next_int(0, 1000));
}

# Smaller values, the most promising ones first. $context is the second parameter
# given to Value->new, or undef.
sub shrink ($self, $value, $context) {
    return Test2::Tools::FastCheck::Stream->nil if $value == 0;
    return Test2::Tools::FastCheck::Stream->of(map { Test2::Tools::FastCheck::Value->new($_) } 0, $value - 2);
}

# Could it have been generated by this arbitrary?
sub can_shrink_without_context ($self, $value) { $value =~ /\A[0-9]*[02468]\z/ && $value <= 2000 }
```

# DIFFERENCES WITH FAST-CHECK

- Not available as they are specific to JavaScript: typed arrays, `set` and `map`, boxed values, null prototypes.
- Properties may be asynchronous, but `fc->assert` waits for them. `waitOne` and `waitAll`, deprecated, are not available,
neither is the constraint `act` of the scheduler.
- `undef` stands for both `null` and `undefined`.
- `date` relies on [Time::Piece](https://metacpan.org/pod/Time%3A%3APiece): resolution of one second, no invalid date.
- `string`, and all the arbitraries relying on it, sometimes generate special strings to detect more bugs. The ones of
JavaScript (`__proto__`, `toString`...) got replaced by others for Perl (`0 but true`, `DESTROY`...).
- `string_matching` reads the syntax of Perl.
- Errors are part of the report by default.

# SEE ALSO

[fast-check](https://fast-check.dev/), [Test2::V0](https://metacpan.org/pod/Test2%3A%3AV0), [Test::LectroTest](https://metacpan.org/pod/Test%3A%3ALectroTest), [Test::RandomCheck](https://metacpan.org/pod/Test%3A%3ARandomCheck)

# LICENSE

Copyright (C) kobaken.

This library is released under the MIT License. See `LICENSE`.

It is a port of fast-check (Copyright (c) 2017 Nicolas DUBIEN) and of parts of pure-rand
(Copyright (c) 2018 Nicolas DUBIEN), both released under the same license. See `THIRD-PARTY-NOTICES`.

# AUTHOR

kobaken <kentafly88@gmail.com>
