package Test2::Tools::FastCheck;

use v5.36;

our $VERSION = "v0.0.5";

use Exporter 'import';
use Test2::API ();
use Test2::Tools::FastCheck::API;
use Test2::Tools::FastCheck::Awaitable qw(wait_if_needed);
use Test2::Tools::FastCheck::Precondition qw(is_precondition_failure);
use Test2::Tools::FastCheck::Property ();
use Test2::Tools::FastCheck::Reporter qw(default_report_message);
use Test2::Tools::FastCheck::Runner ();
use Test2::Util::Facets2Legacy ();

our @EXPORT = qw(fc property);

sub fc () { 'Test2::Tools::FastCheck::API' }

sub property ($name, $arbs, $code, @params) {
    my $ctx = Test2::API::context();
    my $ok  = eval { _property($ctx, $name, $arbs, $code, @params) };

    if (!defined $ok) {
        my $error = $@;
        $ctx->release;
        die $error;
    }

    $ctx->release;
    return $ok;
}

sub _property ($ctx, $name, $arbs, $code, @params) {
    Test2::Tools::FastCheck::Util::fail('property expects an array reference of arbitraries')
        unless ref $arbs eq 'ARRAY';

    my $num_assertions = 0;

    my $property = Test2::Tools::FastCheck::Property::property(
        @$arbs,
        sub (@values) {
            my ($died, $error);

            # Assertions of the runs are kept away from the output of the test
            my $events = Test2::API::intercept(sub {
                local $@;
                $died = !eval {
                    wait_if_needed(scalar $code->(@values));
                    1;
                };

                $error = $@;
            });

            my @facets = map { $_->facet_data } @$events;
            $num_assertions += grep { $_->{assert} } @facets;
            die $error if $died && is_precondition_failure($error);
            return 1
                unless $died || grep { Test2::Util::Facets2Legacy::causes_fail($_) } @facets;

            my @diagnostics = (_diagnostics(@facets), $died ? "$error" : ());
            die join("\n", map { s/\s+\z//r } @diagnostics) . "\n";
        }
    );

    my $params = Test2::Tools::FastCheck::Util::parse_options('property',
        [Test2::Tools::FastCheck::Runner::PARAMETERS], \@params);

    $params->{num_runs} //= _num_runs_from_env();
    my $details = Test2::Tools::FastCheck::Runner::check($property, $params);

    if ($details->{failed}) {
        $ctx->fail($name, default_report_message($details));
        return 0;
    }

    if (!$num_assertions) {
        $ctx->fail(
            $name,
            'No assertions have been executed by the property (its return value is ignored)'
        );

        return 0;
    }

    $ctx->pass($name);
    return 1;
}

# Undefined to use the global configuration
sub _num_runs_from_env () {
    my $num_runs = $ENV{FAST_CHECK_NUM_RUNS} // '';
    return undef if $num_runs eq '';

    Test2::Tools::FastCheck::Util::fail(
        "FAST_CHECK_NUM_RUNS expects a positive integer, got '$num_runs'"
    )
        unless $num_runs =~ /\A[1-9][0-9]*\z/;

    return $num_runs + 0;
}

# What went wrong during a run, given the facets of its events
sub _diagnostics (@events) {
    return map {
        my $facets   = $_;
        my @children = @{ $facets->{parent}{children} // [] };
        my @infos    =
            map { $_->{details} } grep { length($_->{details} // '') } @{ $facets->{info} // [] };

        # ok() and Test::More emit their diagnostics separately. The ones only
        # telling where it failed would repeat _describe_failure.
        my $is_diagnostic =
            !$facets->{assert} && !@children && grep { $_->{debug} } @{ $facets->{info} // [] };

        if (Test2::Util::Facets2Legacy::causes_fail($facets)) {
            my @nested = _diagnostics(@children);

            @nested
                ? @nested
                : (
                    _describe_failure($facets),
                    @infos,
                    map { $_->{details} // () } @{ $facets->{errors} // [] }
                );
        } elsif ($is_diagnostic) {
            grep { !/\A\s*Failed test\b.*\bat .+ line \d+\.\s*\z/s } @infos;
        } else {
            ()
        }
    } @events;
}

sub _describe_failure ($facets) {
    return () unless $facets->{assert};

    my $name  = $facets->{assert}{details} // '';
    my $frame = $facets->{trace}{frame};

    return
        'Failed assertion'
        . (length $name ? " '$name'" : '')
        . ($frame ? " at $frame->[1] line $frame->[2]." : '');
}

1;

__END__

=encoding utf-8

=head1 NAME

Test2::Tools::FastCheck - Property-based testing for Test2, ported from fast-check

=head1 SYNOPSIS

    use v5.36;
    use Test2::V0;
    use Test2::Tools::FastCheck;

    property 'reversing twice gives the same list' => [ fc->array(fc->integer) ], sub ($numbers) {
        is [ reverse reverse @$numbers ], $numbers;
    };

    done_testing;

Try it in your browser, and read the guide: L<https://fastcheck.kobaken.co/>

=head1 DESCRIPTION

Instead of checking a few examples picked by hand, a property tells what has to be true
for I<any> input. This module generates the inputs, 100 by default. Whenever one of them
makes the property fail, it looks for a simpler input still failing before reporting it.
That step is called shrinking.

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

This is a port of L<fast-check|https://fast-check.dev/> v5.0.1, a library for JavaScript.
Given the same seed, both produce the same values and the same counterexamples, except for the
L</DIFFERENCES WITH FAST-CHECK>. Its documentation is worth reading: most of it applies here,
once C<fc.camelCase({ minLength: 1 })> is written C<< fc->snake_case(min_length => 1) >>.

=head1 FUNCTIONS

Both are exported by default.

=head2 property $name, \@arbitraries, $code, %parameters

Runs C<$code> many times with values coming from the arbitraries, and emits B<one> assertion
called C<$name>. A run fails if any of its assertions fails, or if it dies. Assertions come from
any tool based on Test2, L<Test::More> included.

C<$code> may be an C<async sub>, see L</ASYNCHRONOUS CODE>. Otherwise, what it returns is ignored. On the other hand, at least one assertion must have been
executed by the runs. See L</PARAMETERS> for C<%parameters>. Returns true if the property holds.

C<$code> must not modify the arrays, hashes and objects it receives: shrinking starts from them, so the counterexample can
be wrong, and the search may never end. Work on a copy, such as C<my @copy = @$numbers>. The same goes for the functions
given to C<map>, C<chain>, C<chain_until> and C<filter>, and for the values coming from C<fc-E<gt>gen>, from the functions
of C<fc-E<gt>func> and from C<fc-E<gt>iterator>. fast-check works the same way, see
L<dubzzz/fast-check#3237|https://github.com/dubzzz/fast-check/issues/3237>.

=head2 fc

Gives access to everything else, as methods: C<< fc->integer >>, C<< fc->pre >>...

=head1 REPLAYING A FAILURE

Each report comes with a line such as

    { seed => 258, path => "0:1:2:6", end_on_failure => 1 }

Pass these parameters to C<property> to directly start from the counterexample:

    property 'sorts numbers' => [ fc->array(fc->nat) ], sub ($numbers) { ... },
        seed => 258, path => "0:1:2:6", end_on_failure => 1;

With C<seed> only, all the runs are played again.

Once the bug is fixed, remove these parameters: with them, the property tries the same values at each
execution, and stops looking for new failures. Consider keeping the counterexample instead, with
C<< examples => [ [ [ 2, 10 ] ] ] >>.

=head1 PARAMETERS

=over 4

=item num_runs

Number of successful runs required, 100 by default.

=item seed

Integer from which everything is derived. A new one is picked for each property by default, so that
each execution tries other values. Only set it to replay a failure.

=item path

Where to start from, only makes sense along with C<seed>.

=item end_on_failure

Report the first failure, without shrinking it.

=item examples

Array reference of lists of values to be executed first: C<< examples => [ [ 1, 'a' ], [ 2, 'b' ] ] >>.
They count among the C<num_runs> runs.

=item verbose

0 by default. 1 to report all the failing values encountered, 2 to report all the runs.

=item max_skips_per_run

Number of values that can be rejected by L</"fc-E<gt>pre($condition)"> for each run, 100 by default.

=item plugins, no_global_plugins, no_default_plugins

See L</PLUGINS>.

=item random_type

Code reference building a random generator from a seed. Defaults to xorshift128+.

=back

C<< fc->configure_global(%parameters) >> changes the defaults for the whole process. It also accepts
C<base_size> (see L</Size>) and C<default_size_to_max_when_max_specified>.
See also C<< fc->read_configure_global >> and C<< fc->reset_configure_global >>.

The environment variable C<FAST_CHECK_NUM_RUNS> changes the number of runs without editing the tests:

    FAST_CHECK_NUM_RUNS=10000 prove -l t

It takes precedence over C<configure_global>, but not over the C<num_runs> of a property.
Only C<property> reads it, not C<< fc->assert >> and the like.

=head1 PRECONDITIONS

=head2 fc->pre($condition)

Drops the current run if the condition is false: it is neither a success nor a failure.

    property 'division' => [ fc->integer, fc->integer ], sub ($x, $y) {
        fc->pre($y != 0);
        is int($x / $y) * $y + fmod($x, $y), $x;
    };

The condition may be a match: C<< fc->pre($text =~ /\d/) >>. If it has a capture group, use C<scalar>,
otherwise the run is also dropped when what has been captured is false, such as C<0>:

    fc->pre(scalar($text =~ /(\d+)/));

Prefer arbitraries that directly produce acceptable values when most of them would be dropped.

=head1 ARBITRARIES

An arbitrary knows how to generate values, and how to shrink them. Constraints are given as a list of
pairs or as a hash reference. An unknown constraint is an error.

=head2 Numbers, booleans and dates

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

C<double> and C<float> generate infinities and NaN unless told otherwise. Constraints: C<min>, C<max>,
C<min_excluded>, C<max_excluded>, C<no_default_infinity>, C<no_nan>, C<no_integer>.

The bounds of C<date> are numbers of seconds since the epoch, or objects having a method C<epoch>.

=head2 Strings

    fc->string(min_length => 1, max_length => 10, unit => 'grapheme')
    fc->string(unit => fc->constant_from('a', 'b'))
    fc->string_matching(qr/^[a-z]+-\d{3}$/)
    fc->base64_string
    fc->mixed_case(fc->constant('hello'))   # hELlo
    fc->lorem(max_count => 3, mode => 'sentences')
    fc->uuid(version => [ 4, 7 ])
    fc->ulid
    fc->json                                # see also json_value

Strings are made of characters: encode them if you need bytes. The C<unit> tells what they are made of:

=over 4

=item grapheme-ascii (default)

Printable characters of ASCII.

=item grapheme

Any printable grapheme, possibly made of several characters. The length is a number of graphemes.

=item grapheme-composite

Any printable grapheme made of one character.

=item binary

Any character, except the surrogates.

=item binary-ascii

C<"\x00"> to C<"\x7f">.

=item an arbitrary

Whatever it produces.

=back

C<string_matching> understands most of the syntax of Perl. As a regex matches anywhere in a string,
add C<^> and C<$> if you do not want extra characters around. Not supported: the flags C<i> and C<l>,
lookaheads, lookbehinds, backreferences, possessive quantifiers, C<\b> and the like. They are reported as
errors. Anchors are only honored at the beginning and at the end of the regex, or of a branch of it:
the strings generated for C</a^b/> do not match.

=head2 Internet

    fc->ip_v4          fc->ip_v4_extended     fc->ip_v6
    fc->domain         fc->email_address
    fc->web_url(valid_schemes => ['https'], with_query_parameters => 1, with_fragments => 1)
    fc->web_authority(with_ip_v4 => 1, with_ip_v6 => 1, with_ip_v4_extended => 1, with_user_info => 1, with_port => 1)
    fc->web_path       fc->web_segment        fc->web_query_parameters     fc->web_fragments

All of them but C<ip_*> accept C<size>. C<web_url> passes C<authority_settings> to C<web_authority>.

=head2 Arrays

    fc->array(fc->nat, min_length => 1, max_length => 10)
    fc->unique_array(fc->nat, selector => sub ($n) { $n % 10 })
    fc->tuple(fc->nat, fc->string)                      # [ 3, 'abc' ]
    fc->subarray([ 1 .. 5 ], min_length => 2)           # keeps the order
    fc->shuffled_subarray([ 1 .. 5 ])
    fc->sparse_array(fc->nat, max_length => 10)         # with holes, see exists

The C<comparator> of C<unique_array> is C<SameValue> (default), C<SameValueZero>, C<IsStrictlyEqual> or
a code reference receiving two selected values. Constraints of C<sparse_array>: C<min_num_elements>,
C<max_num_elements>, C<max_length>, C<no_trailing_hole>, C<size>.

=head2 Hashes and any value

    fc->record({ id => fc->uuid, name => fc->string }, required_keys => ['id'])
    fc->dictionary(fc->string, fc->nat, min_keys => 1, max_keys => 5)
    fc->object                              # hash of anything
    fc->anything(max_depth => 2)
    fc->json_value                          # what can be encoded in JSON

All the keys of a C<record> are required by default. Its arbitraries can also be given as an array
reference. The order matters when it comes to getting the same values from the same seed: keys of
hash references are sorted, those of array references are used in the order they have been written.

C<object> and C<anything> accept C<key>, C<values>, C<max_depth>, C<max_keys>, C<size>, C<depth_size>,
C<string_unit>, C<with_big_int>, C<with_date>, C<with_object_string> and C<with_sparse_array>.

=head2 Choices

    fc->constant($value)
    fc->constant_from('red', 'green', 'blue')
    fc->map_to_constant({ num => 26, build => sub ($n) { chr(97 + $n) } }, { num => 10, build => sub ($n) { "$n" } })
    fc->option(fc->nat)                     # undef from time to time
    fc->option(fc->nat, nil => 'none', freq => 2)
    fc->oneof(fc->nat, fc->string)
    fc->oneof({ weight => 5, arbitrary => fc->nat }, { weight => 1, arbitrary => fc->string })
    fc->oneof({ with_cross_shrink => 1 }, fc->constant(undef), $complex)

C<constant_from> shrinks to its first value, so put the simplest one first.

The optional first parameter of C<oneof> accepts C<max_depth>, C<depth_size>, C<depth_identifier> and
C<with_cross_shrink>: shrink towards the first arbitrary, whatever the one the value comes from.

=head2 Combining arbitraries

    $arb->map(sub ($value) { ... })         # transform
    $arb->filter(sub ($value) { ... })      # keep the ones for which it returns true
    $arb->chain(sub ($value) { $other_arb })
    fc->chain_until($arb, sub ($value) { $other_arb_or_undef })
    fc->no_shrink($arb)
    fc->no_bias($arb)
    fc->limit_shrink($arb, 100)
    fc->clone($arb, 2)                      # [ $value, $same_value ]

C<map> accepts a second function doing the opposite. It makes it possible to shrink values given as
C<examples>, or from C<mixed_case>. It must die when receiving something C<map> cannot produce.

=head2 Recursive structures

    my $tree = fc->letrec(sub ($tie) {
        return {
            tree => fc->oneof({ depth_size => 'small', with_cross_shrink => 1 }, $tie->('leaf'), $tie->('node')),
            node => fc->record({ left => $tie->('tree'), right => $tie->('tree') }),
            leaf => fc->nat,
        };
    })->{tree};

C<< fc->memo(sub ($n) { ... }) >> returns a function building an arbitrary given a maximal depth. Called from itself
without argument, it builds the level below:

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

C<entity_graph> produces C<< { employee => [...], team => [...] } >>, with entities referring to each other.
Arities: C<0-1>, C<1>, C<many>, C<inverse>. Strategies: C<any>, C<exclusive>, C<successor> (no cycles).
Constraints: C<initial_pool_constraints> and C<unicity_constraints>. Entities linked in cycles are not
released by Perl, avoid millions of runs.

=head2 Functions and lazy values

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

=head2 Model based testing

    property 'my list behaves like an array' => [ fc->commands([
        fc->integer->map(sub ($n) { PushCommand->new($n) }),
        fc->constant(PopCommand->new),
    ]) ], sub ($commands) {
        fc->model_run(sub { +{ model => { size => 0 }, real => MyList->new } }, $commands);
        ok 1;
    };

A command is an object with C<check($model)> (can it be executed?), C<run($model, $real)> (executes it on both
sides, dies in case of a mismatch), and an optional C<to_string>. To replay a failure, pass the C<replay_path> printed
with the counterexample to C<commands>, in addition to C<seed> and C<path>. Constraints: C<max_commands>,
C<size>, C<replay_path>, C<disable_replay_log>.

=head2 Size

Arrays, strings, hashes... have no maximal length by default, but we do not want to generate gigantic values.
C<size> tells how large they are: C<xsmall>, C<small> (default), C<medium>, C<large>, C<xlarge>, C<max>, or relative to
the default one: C<-1>, C<+1>, C<=>... With C<small>, an array has at most C<< 2 * min_length + 10 >> items,
even when a larger C<max_length> has been given. Use C<< size => 'max' >> to go up to C<max_length>.

C<depth_size> does the same for recursive structures. Shrinking C<large> arrays may take a very long time, see
L</"fc-E<gt>interrupt_after_time_limit($milliseconds, fail_on_interrupt =E<gt> 1)">.

=head1 PLUGINS

    property $name => \@arbitraries, $code, plugins => [ fc->timeout(100) ];

=head2 fc->before_each($code), fc->after_each($code)

Called around each run. C<before_each> may return a function to be called after the run. All of them may be asynchronous.

=head2 fc->timeout($milliseconds)

Fails if a run lasts longer. It gets aborted if it is waiting for something L<asynchronous|/ASYNCHRONOUS CODE>.
Otherwise, this is checked once it has ended.

=head2 fc->interrupt_after_time_limit($milliseconds, fail_on_interrupt => 1)

Stops running or shrinking after the time limit, in the same way. Without C<fail_on_interrupt>, what has been executed so
far decides on the result.

=head2 fc->skip_equal_values, fc->ignore_equal_values

Do not execute the property twice for the same values. With C<skip_equal_values>, other values are
requested to replace them. With C<ignore_equal_values>, the previous result is used.

=head2 fc->unbiased

Do not generate small values and values close to the bounds more often than others.

=head2 fc->default_reporter(no_error_in_report => 1)

The one in charge of the report of C<< fc->assert >>, always there unless C<no_default_plugins> is set.

=head2 fc->install_global_plugin($plugin), fc->reset_global_plugins

Plugins for all the properties. Pass C<'post'> as second parameter to run after the ones given to the property.

=head1 ASYNCHRONOUS CODE

Whatever the event loop is, C<property> waits for what its function returns, and fails if this fails:

    use Future::AsyncAwait;

    property 'keeps what has been stored' => [ fc->string, fc->string ], async sub ($key, $value) {
        await $store->set($key, $value);
        my $stored = await $store->get($key);
        is $stored, $value;
    };

It has to be the instance of one of these classes, C<async sub> gives one:

=over 4

=item *

L<Future> and its subclasses: L<IO::Async::Future>, L<Future::Mojo>, L<AnyEvent::Future>, the ones of L<Future::IO>.

=item *

L<Mojo::Promise>, L<Promise::XS>, or L<Promises> having an event loop as its backend.

=item *

The condition variables of L<AnyEvent>, also used by the threads of L<Coro>.

=item *

Any other class following L<Future::AsyncAwait::Awaitable>, or known by C<< fc->register_awaitable >>.

=back

None of them is required to install or to use this module.

=head2 Race conditions

Most of the time, operations end in the order in which they have been started. C<< fc->scheduler >> generates other orders:
it holds the results of the asynchronous operations, and releases them one by one, in an order depending on the seed.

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

Here, the results of the first query replace the ones of the second query, when they come last. The order itself does not
get shrunk, only the other values do. The methods are:

=over 4

=item schedule($awaitable, $label, $metadata)

Holds the outcome of an operation already started. Returns what the code under test has to wait for.

=item schedule_function($name, $code)

Returns a function with the same results as C<$code>, once released. The name is only there for the report.

=item schedule_sequence([ $code, { builder => $code, label => '...' }, ... ])

Operations that have to be executed one after the other, while others may be released in between. Returns an object having
C<done> and C<faulty> to know its state, and C<task> to wait for its end.

=item wait_idle

Releases everything, including what gets scheduled in the meantime.

=item wait_next($count)

Releases C<$count> operations, even if they have not been scheduled yet.

=item wait_for($awaitable)

Releases operations until this one is settled. Returns the same result.

=item count, report

How many operations are waiting for their release, and the list of all of them: C<type>, C<id>, C<label>, C<metadata>,
C<status> and C<value>.

=back

Everything started has to be released: waiting for an operation which is still held never ends. C<< fc->timeout >> turns
this into a failure. Also keep what C<async sub> returns until the end of the run, as C<@typed> does: L<Future::AsyncAwait>
stops the ones nobody refers to.

=head2 fc->scheduler_for($order)

A scheduler releasing the operations in a given order, for a test reproducing a bug. Copy it from the counterexample,
or give the numbers of the operations: C<< fc->scheduler_for([ 2, 1 ]) >>.

=head2 fc->scheduler(future_class => 'Mojo::Promise')

The scheduler returns the same kind of objects as the ones it receives. Until it has received any, it returns what
C<async sub> would return at this place or, without any C<async sub>, instances of the only class having been loaded.
C<future_class> is required when there are several of them. C<scheduler_for> has it too.

=head2 fc->async_model_run($setup, $commands)

Same as C<< fc->model_run >>, when C<$setup>, C<check> or C<run> are asynchronous. Returns something to wait for:

    property 'my store behaves like a hash' => [ fc->commands([ ... ]) ], async sub ($commands) {
        await fc->async_model_run(async sub { +{ model => {}, real => await connect_to_store() } }, $commands);
        ok 1;
    };

=head2 fc->scheduled_model_run($scheduler, $setup, $commands)

Same, with commands that are themselves operations of the scheduler: what they have started without waiting for it may end
after the next commands. As only one operation is released at a time, C<run> must not wait for another operation of the same
scheduler.

=head2 fc->register_awaitable($class, then => $code, defer => $code, wait => $code)

Describes another class of promises. For instance, L<Promise::ES6> with the event loop of AnyEvent:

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

=head1 WITHOUT TEST2

    fc->assert(fc->property(fc->nat, fc->nat, sub ($x, $y) { $x + $y >= $x }), num_runs => 1000);

C<< fc->assert >> dies with the report if the property fails, and does nothing otherwise. C<< fc->check >> does not die: it
returns the details of the execution (C<failed>, C<counterexample>, C<seed>, C<counterexample_path>...).

With them, a run fails if the function dies B<or returns a defined false value>. End it with C<return;> when
its result is not meant to be checked. The function may be asynchronous. Both wait for the end of the runs: they do not return
anything to wait for, contrary to the ones of fast-check.

=head2 fc->sample($arbitrary, $num_values), fc->statistics($arbitrary, $classify, %parameters)

Have a look at what an arbitrary produces.

    say fc->stringify($_) for fc->sample(fc->email_address, 5);
    fc->log_statistics(fc->statistics(fc->nat, sub ($n) { $n < 100 ? 'small' : 'large' }, num_runs => 1000));

=head2 fc->stringify($value)

Perl code giving the value back, in ASCII. Define a method C<FC_TO_STRING> to choose how your objects are printed. Define
C<FC_CLONE> if they are stateful, so that each run gets a fresh copy.

=head1 WRITING AN ARBITRARY

Combining the existing ones is enough most of the time. Otherwise, extend
C<Test2::Tools::FastCheck::Arbitrary>:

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

=head1 DIFFERENCES WITH FAST-CHECK

=over 4

=item *

Not available as they are specific to JavaScript: typed arrays, C<set> and C<map>, boxed values, null prototypes.

=item *

Properties may be asynchronous, but C<< fc->assert >> waits for them. C<waitOne> and C<waitAll>, deprecated, are not available,
neither is the constraint C<act> of the scheduler.

=item *

C<undef> stands for both C<null> and C<undefined>.

=item *

C<date> relies on L<Time::Piece>: resolution of one second, no invalid date.

=item *

C<string>, and all the arbitraries relying on it, sometimes generate special strings to detect more bugs. The ones of
JavaScript (C<__proto__>, C<toString>...) got replaced by others for Perl (C<0 but true>, C<DESTROY>...).

=item *

C<string_matching> reads the syntax of Perl.

=item *

Errors are part of the report by default.

=back

=head1 SEE ALSO

L<fast-check|https://fast-check.dev/>, L<Test2::V0>, L<Test::LectroTest>, L<Test::RandomCheck>

=head1 LICENSE

Copyright (C) kobaken.

This library is released under the MIT License. See F<LICENSE>.

It is a port of fast-check (Copyright (c) 2017 Nicolas DUBIEN) and of parts of pure-rand
(Copyright (c) 2018 Nicolas DUBIEN), both released under the same license. See F<THIRD-PARTY-NOTICES>.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut
