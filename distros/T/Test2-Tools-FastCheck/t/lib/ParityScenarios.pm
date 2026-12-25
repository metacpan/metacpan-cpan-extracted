package ParityScenarios;

use v5.36;

# One-to-one with author/parity/scenarios.mjs: behaviours of the runner

use Exporter 'import';
use ParityCanon;
use Test2::Tools::FastCheck;

our @EXPORT = qw(parity_scenarios);

my %STATUS = (success => 0, skipped => -1, failure => 1);

sub _text ($value) { shorten(canon($value)) }

sub _tree ($trees) { [ map { [ $STATUS{ $_->{status} }, _text($_->{value}), _tree($_->{children}) ] } @$trees ] }

sub _summary ($d) {
    return [
        @$d{ qw(failed interrupted num_runs num_skips num_shrinks seed counterexample_path) },
        defined $d->{counterexample} ? _text($d->{counterexample}) : undef,
        [ map { _text($_) } @{ $d->{failures} } ],
        _tree($d->{execution_summary}),
    ];
}

sub _is_small ($x, $y) { $x + $y < 1000 }

sub _small_pairs () { fc->property(fc->nat, fc->nat, \&_is_small) }

package ParityScenarios::Push {
    sub new ($class, $value) { bless { value => $value }, $class }

    sub check ($self, $model) { @$model < 6 }

    sub to_string ($self) { "push($self->{value})" }

    sub run ($self, $model, $real) {
        push @$model, $self->{value};
        push @$real, $self->{value} if @$real < 3;    # the bug: limited to three items
        die "mismatch\n" if @$real != @$model;
    }
}

package ParityScenarios::Pop {
    sub new ($class) { bless {}, $class }

    sub check ($self, $model) { @$model > 0 }

    sub to_string ($self) { 'pop' }

    sub run ($self, $model, $real) { die "mismatch\n" if pop(@$model) != pop(@$real) }
}

sub _run_commands ($constraints, %params) {
    my $printed;

    my @command_arbs = (
        fc->nat(99)->map(sub ($n) { ParityScenarios::Push->new($n) }),
        fc->constant(ParityScenarios::Pop->new)
    );

    my $d = fc->check(
        fc->property(
            fc->commands(\@command_arbs, $constraints),
            sub ($commands) {
                return 1 if eval {
                    fc->model_run(sub { { model => [], real => [] } }, $commands);
                    1;
                };

                my $error = $@;
                $printed = "$commands" =~ s{ /\*.*}{}r;

                die $error;
            }
        ),
        %params
    );

    my ($replay_path) = "@{ $d->{counterexample} // [] }" =~ /replay_path=>"(.*)"/;
    return [ @$d{ qw(failed num_runs num_shrinks counterexample_path) }, $printed, $replay_path ];
}

sub parity_scenarios () {
    return (
        success => sub {
            _summary(
                fc->check(
                    fc->property(fc->nat, sub ($n) { 1 }),
                    seed     => 1,
                    num_runs => 12,
                    verbose  => 2
                )
            );
        },
        failure   => sub { _summary(fc->check(_small_pairs, seed => 7, verbose => 2)) },
        verbose_1 => sub { _summary(fc->check(_small_pairs, seed => 7, verbose => 1)) },
        pre       => sub {
            my $property = fc->property(
                fc->nat,
                fc->nat,
                sub ($x, $y) {
                    fc->pre($x % 2 == 0);
                    _is_small($x, $y);
                }
            );

            return _summary(fc->check($property, seed => 5, verbose => 2));
        },
        too_many_skips => sub {
            my $property = fc->property(fc->nat, sub ($n) { fc->pre(0) });
            return _summary(
                fc->check($property, seed => 5, num_runs => 3, max_skips_per_run => 2)
            );
        },
        end_on_failure =>
            sub { _summary(fc->check(_small_pairs, seed => 7, end_on_failure => 1)) },
        path => sub {
            my $path  = fc->check(_small_pairs, seed => 7)->{counterexample_path};
            my @paths = ($path, join(':', (split /:/, $path)[ 0 .. 2 ]), '3', '0:0');

            return [
                map {
                    _summary(
                        fc->check(
                            _small_pairs,
                            seed           => 7,
                            path           => $_,
                            end_on_failure => $_ ne '3'
                        )
                    )
                } @paths
            ];
        },
        examples => sub {
            my @params =
                (seed => 7, examples => [ [ 1, 2 ], [ 500, 400 ], [ 5000, 3 ], [ 7, 90000 ] ]);

            return [
                map { _summary($_) } fc->check(_small_pairs, @params, verbose => 2),
                    fc->check(_small_pairs, @params, path => '3'),
                    fc->check(
                        fc->property(fc->nat, fc->nat, sub (@) { 1 }),
                        @params,
                        num_runs => 6,
                        verbose  => 2
                    ),
            ];
        },
        examples_unmappers => sub {
            my $property = fc->property(
                fc->nat,
                fc->nat->map(sub ($v) { "$v" }),
                fc->nat->map(sub ($v) { "$v" }, sub ($v) { $v + 0 }),
                fc->nat->filter(sub ($v) { $v % 2 == 0 }),
                sub ($x, $y, $z, $t) { $x + $y + $z + $t < 30 },
            );

            my @examples = ([ 1, '2', '3', 4 ], [ 5, '6', '7', 8 ], [ 9, '10', '11', 12 ]);
            return _summary(
                fc->check($property, seed => 42, verbose => 2, examples => \@examples)
            );
        },
        seeds => sub {
            my %out;

            for my $seed (
                '0',
                '0.5',
                '-0.25',
                '1e-10',
                '4294967301',
                '1099511627779',
                '-4294967296',
                '1e+300',
                '12345.678'
            ) {
                my $used;
                my $spy = sub ($index, $store) {
                    return { on_all_runs_complete => sub ($d) { $used = $d->{seed} } };
                };

                my @values =
                    fc->sample(fc->integer, seed => $seed, num_runs => 3, plugins => [$spy]);

                $out{$seed} = [ $used, \@values ];
            }

            return \%out;
        },
        unbiased => sub {
            return [
                map { _text($_) } fc->sample(
                    fc->array(fc->integer),
                    seed     => 3,
                    num_runs => 20,
                    plugins  => [ fc->unbiased ]
                )
            ];
        },
        skip_equal_values => sub {
            my $property = fc->property(fc->nat(6), sub ($n) { 1 });

            return _summary(
                fc->check(
                    $property,
                    seed     => 3,
                    num_runs => 7,
                    verbose  => 2,
                    plugins  => [ fc->skip_equal_values ]
                )
            );
        },
        ignore_equal_values => sub {
            my $num_calls = 0;

            my $property = fc->property(
                fc->nat(6),
                sub ($n) {
                    ++$num_calls;
                    return;
                }
            );

            my $d = fc->check(
                $property,
                seed     => 3,
                num_runs => 50,
                plugins  => [ fc->ignore_equal_values ]
            );

            return [ $num_calls, _summary($d) ];
        },
        life_cycle => sub {
            my @log;
            my $say = sub ($s) {
                sub { push @log, $s }
            };

            fc->check(
                fc->property(fc->nat(9), sub ($n) { push @log, 'run' }),
                seed     => 3,
                num_runs => 2,
                plugins  => [
                    fc->before_each(sub {
                        push @log, 'b1';
                        $say->('t1');
                    }),
                    fc->after_each($say->('a1')),
                    fc->before_each(sub {
                        push @log, 'b2';
                        $say->('t2');
                    }),
                    fc->unbiased,
                    fc->after_each($say->('a2')),
                    fc->before_each($say->('b3')),
                ],
            );

            return \@log;
        },
        statistics => sub {
            my $s = fc->statistics(
                fc->nat(100),
                fc->nat(9),
                sub ($x, $y) { $x < 10 ? ('small', 'b' . $y % 2) : 'large' },
                seed     => 11,
                num_runs => 500
            );

            my @lines;
            fc->log_statistics($s, sub ($line) { push @lines, $line });

            return [ @$s{ qw(counts num_values) }, \@lines ];
        },
        sample_property => sub {
            my $property = fc->property(
                fc->nat(9),
                sub ($n) {
                    fc->pre($n % 2 == 0);
                    1;
                }
            );

            return [ map { _text($_) } fc->sample($property, seed => 11, num_runs => 5) ];
        },
        base_size => sub {
            my %out;

            for my $size (qw(xsmall small medium large)) {
                fc->configure_global(base_size => $size);
                $out{$size} = [ map { _text($_) }
                    fc->sample(fc->array(fc->nat(9)), seed => 9, num_runs => 5) ];
            }

            fc->configure_global(default_size_to_max_when_max_specified => 1);
            $out{max} = [ map { _text($_) }
                fc->sample(fc->array(fc->nat(9), max_length => 50), seed => 9, num_runs => 5) ];
            fc->reset_configure_global;

            return \%out;
        },
        commands => sub {
            return [
                (map { _run_commands({}, seed => $_) } 42, 1, 2, 3, 4),
                _run_commands({ max_commands => 40, size => 'max' }, seed => 42),
            ];
        },
        commands_replay => sub {
            my (undef, undef, undef, $path, undef, $replay_path) =
                @{ _run_commands({}, seed => 42) };

            return [
                $path,
                $replay_path,
                _run_commands(
                    { replay_path => $replay_path },
                    seed           => 42,
                    path           => $path,
                    end_on_failure => 1
                )
            ];
        },
        hash =>
            sub { [ map { fc->hash($_) } '', 'a', 'hello world', "\x{1f431}\x{e9}\0", 'x' x 300 ] },
    );
}

1;
