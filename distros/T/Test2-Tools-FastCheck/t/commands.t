use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

# Counterpart of test/{ModelBased,ReplayCommands}.spec.ts and src/check/model/*.spec.ts

package My::Command {
    sub new {
        my ($class, $v) = @_;
        bless { v => $v }, $class;
    }

    sub check { 1 }

    sub run { }
}

package My::Push {
    our @ISA = 'My::Command';

    sub run {
        my ($s, $m, $r) = @_;
        $r->push($s->{v});
        push @{ $m->{list} }, $s->{v};
    }

    sub to_string { "push($_[0]{v})" }
}

package My::Pop {
    our @ISA = 'My::Command';

    sub check { @{ $_[1]{list} } > 0 }

    sub run {
        my ($s, $m, $r) = @_;
        my ($e, $g)     = (pop @{ $m->{list} }, $r->pop);
        die "pop: got $g, expected $e\n" if $e != $g;
    }

    sub to_string { 'pop' }
}

package My::Size {
    our @ISA = 'My::Command';

    sub run {
        my ($s, $m, $r) = @_;
        die "wrong size\n" if $r->size != @{ $m->{list} };
    }

    sub to_string { 'size' }
}

package My::List {
    sub new { bless [], shift }

    sub push { push @{ $_[0] }, $_[1] }

    sub pop { pop @{ $_[0] } }

    sub size { scalar @{ $_[0] } }
}

package My::CircularList {
    sub new {
        my ($class, $size) = @_;
        bless { end => 0, size => $size, data => [] }, $class;
    }

    sub push {
        my ($s, $v) = @_;
        $s->{data}[ $s->{end} ] = $v;
        $s->{end}               = ($s->{end} + 1) % $s->{size};
    }

    sub pop {
        my ($s) = @_;
        $s->{end} = ($s->{end} - 1) % $s->{size};
        $s->{data}[ $s->{end} ];
    }

    sub size { $_[0]{end} }
}

package main;

my @commands = (
    fc->integer->map(sub ($v) { My::Push->new($v) }),
    fc->constant(My::Pop->new),
    fc->constant(My::Size->new)
);

subtest 'correct implementation' => sub {
    ok lives {
        fc->assert(
            fc->property(
                fc->commands(\@commands, size => '+1'),
                sub ($cmds) {
                    fc->model_run(
                        sub { +{ model => { list => [] }, real => My::List->new } },
                        $cmds
                    );
                }
            )
        );
    }, 'no issue' or diag $@;
};

sub circular (%params) {
    return fc->property(
        fc->commands(\@commands, max_commands => 60, size => 'max', %params),
        sub ($cmds) {
            fc->model_run(
                sub { +{ model => { list => [] }, real => My::CircularList->new(3) } },
                $cmds
            );
        }
    );
}

package My::Described {
    our @ISA = 'My::Command';

    sub to_string { 'to_string' }

    sub FC_TO_STRING { 'FC_TO_STRING' }
}

subtest 'text of a command' => sub {
    my sub text_of ($command) {
        my $arb = fc->commands([ fc->constant($command) ], max_commands => 1, size => 'max');
        my ($cmds) = grep { $_->commands } fc->sample($arb, seed => 1, num_runs => 20);
        fc->model_run(sub { +{ model => { list => [] }, real => My::List->new } }, $cmds);
        return fc->stringify($cmds) =~ s{ ?/\*.*}{}r;
    }

    is text_of(My::Push->new(3)), 'push(3)', 'to_string';
    is text_of(My::Described->new(3)), 'FC_TO_STRING', 'FC_TO_STRING comes first';
    is text_of(My::Command->new(3)), 'bless({"v"=>3}, "My::Command")', 'neither of them';
};

subtest 'wrong implementation' => sub {
    my $details = fc->check(circular(), seed => 11);
    is $details->{failed}, 1, 'fails';
    is $details->{error_instance}, "wrong size\n", 'error';
    is $details->{counterexample}[0] =~ s{ /\*.*}{}r, 'push(0),push(0),push(0),size',
       'only the useful commands';
    is [ map { $_->has_ran } $details->{counterexample}[0]->commands ], [ T(), T(), T(), T() ],
       'has_ran';
};

subtest replay => sub {
    my $details = fc->check(circular(), seed => 11);
    my ($replay_path) = $details->{counterexample}[0] =~ m{/\*replay_path=>"(.*)"\*/}
            or return fail 'no replay_path';

    my $replayed = fc->check(
        circular(replay_path => $replay_path),
        seed => 11,
        path => $details->{counterexample_path}
    );

    is $replayed->{counterexample_path}, $details->{counterexample_path}, 'path';
    is "$replayed->{counterexample}[0]", "$details->{counterexample}[0]", 'counterexample';
    is $replayed->{num_runs}, 1, 'a single run';
    unlike fc->check(circular(disable_replay_log => 1), seed => 11)->{counterexample}[0],
           qr/replay_path/, 'disable_replay_log';
};

subtest 'ReplayPath' => sub {
    my $class = 'Test2::Tools::FastCheck::ReplayPath';
    is $class->stringify, ':', 'empty';

    fc->assert(
        fc->property(
            fc->array(fc->boolean, max_length => 300, size => 'max'),
            sub ($path) {
                my $string = $class->stringify(@$path);
                join('', map { $_ ? 1 : 0 } $class->parse($string)) eq
                    join('', map { $_ ? 1 : 0 } @$path);
            }
        )
    );

    pass 'round trip';
    like dies { $class->parse('?:A') }, qr/Invalid replay_path/, 'invalid';
};

subtest model_run => sub {
    my @log;

    my $command = mock(
        {} => add => [
            check => sub ($s, $m) {
                push @log, 'check';
                $m->{ok};
            },
            run => sub ($s, $m, $r) { push @log, "run $r" }
        ]
    );

    for my $ok (0, 1) {
        @log = ();

        my ($cmds) = fc->sample(
            fc->commands([ fc->constant($command) ], max_commands => 1, size => 'max')
                ->filter(sub ($c) { $c->commands }),
            seed     => 1,
            num_runs => 1
        );

        fc->model_run(sub { +{ model => { ok => $ok }, real => 'real' } }, $cmds);
        is \@log, [ 'check', $ok ? 'run real' : () ], $ok ? 'executed' : 'skipped by check';
    }
};

done_testing;
