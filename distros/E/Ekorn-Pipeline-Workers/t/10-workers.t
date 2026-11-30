use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use lib "$Bin/lib";
use Time::HiRes qw(time);

use Ekorn::Pipeline;
use Ekorn::Pipeline::Tooling qw(:core :flow :sources :context source);
use Ekorn::Pipeline::Workers qw(in_workers in_workers_as_ready once_per);
use Work;

my $dir = tempdir(CLEANUP => 1);

# Under Devel::Cover every worker, a fresh perl, loads it too, which on
# a runner of few cores makes starting them, and the work, far slower:
# a time measured then says nothing of the stages, so it isn't checked.
my $timed = !$INC{'Devel/Cover.pm'};


# Every worker started so far has been reaped, by waitpid's answer, kept
# by the pool: kill 0 can't say on Windows, where a pid is soon
# another process's. Each that wasn't is noted, with what waitpid said.
sub all_reaped () {
    my @not = grep { ($Ekorn::Pipeline::Workers::REAPED{$_} // 0) != $_ }
        @Ekorn::Pipeline::Workers::FORKED;
    note sprintf 'pid %s: waitpid said %s', $_,
        $Ekorn::Pipeline::Workers::REAPED{$_} // 'nothing'
        for @not;
    return !@not;
}


# The lines the workers logged, each to $log.PID.
sub logged ($log) {
    return map {
        open my $fh, '<', $_ or die $!;
        map { chomp; $_ } <$fh>
    } glob "$log.*";
}


subtest
    'a block is a name, or a code reference to a named sub, never a closure' =>
    sub {
        like dies {
            in_workers(2, sub { 1 })
        },
        qr( Expected\ the\ function\ to\ be\ a\ named\ sub\ in\ a\ module,\ not\ an\ anonymous\ one )x,
        'an anonymous sub';
        like dies { in_workers(2, \&in_the_script) },
        qr( Expected\ the\ function\ to\ be\ a\ sub\ in\ a\ module,\ not\ the\ program's\ main::in_the_script )x,
        'a sub of the program\'s script';
        like dies { in_workers(2, 'Work::nothing_here') },
        qr( Expected\ the\ function\ to\ exist,\ but\ there's\ no\ Work::nothing_here )x,
        'a name of nothing';
        like dies { in_workers(2, \&Work::nothing_here) },
        qr( there's\ no\ Work::nothing_here )x, 'a code reference to nothing';
        like dies {
            in_workers(2, 'Work::same', init => sub { 1 })
        }, qr( Expected\ init\ to\ be\ a\ named\ sub )x, 'init';
        like dies { in_workers(2, ['Work::same']) },
        qr( Expected\ the\ function\ to\ be\ given\ by\ name )x,
        'something else';
        # What no worker can load, found as the stage is made, not as
        # every worker fails to (2026-0065's D21).
        like dies { in_workers(2, 'main::in_the_script') },
        qr( Expected\ the\ function\ to\ be\ a\ sub\ in\ a\ module,\ not\ the\ program's\ main::in_the_script )x,
        'a sub of the program\'s script, by name';
        like dies { in_workers(2, 'Script::Local::look') },
        qr( Expected\ the\ function\ to\ be\ a\ sub\ in\ a\ module,\ not\ the\ program's\ Script::Local::look )x,
        'one in another package of the script, by name';
        like dies { in_workers(2, \&Script::Local::look) },
        qr( not\ the\ program's\ Script::Local::look )x, 'and by code reference';
        like dies { in_workers(2, 'Work::Error::message') },
        qr( Expected\ the\ function\ to\ be\ in\ a\ module\ of\ its\ own\ name,\ Work::Error,\ which\ a\ worker\ can\ load )x,
        'one in a second package of a module';
        like dies {
            in_workers(2, 'Work::same', done => 'Script::Local::look')
        }, qr( Expected\ done\ to\ be\ a\ sub\ in\ a\ module )x, 'done too';
    };

subtest 'init_args only with an init' => sub {
    # Without one, they'd be given to nothing (2026-0065's D23).
    like dies { in_workers(2, 'Work::same', init_args => [1]) },
        qr( \A Expected\ init\ with\ init_args\ at\ \Q${\ __FILE__ }\E )x,
        'croaks, at the caller\'s line';
    like dies {
        once_per(sub { $_ }, 2, 'Work::same', init_args => [1])
    },
        qr( \A Expected\ init\ with\ init_args\  )x, 'once_per too';
};

subtest 'options checked as the stage is made' => sub {
    # So that a misspelt one croaks, rather than giving the default
    # (2026-0065's D19); ordered is once_per's alone (D20).
    for my $stage (\&in_workers, \&in_workers_as_ready) {
        like dies { $stage->(2, 'Work::same', windw => 4) },
            qr( \A Expected\ no\ option\ windw\ at\ \Q${\ __FILE__ }\E )x,
            'a misspelt option, at the caller\'s line';
        like dies { $stage->(2, 'Work::same', $_ => 0) },
            qr( \A Expected\ no\ option\ $_\  )x, "once_per's $_"
            for qw(ordered hold join);
        like dies { $stage->(2, 'Work::same', window => 'abc') },
            qr( \A Expected\ window\ to\ be\ a\ whole\ number\  )x,
            'a window that isn\'t a number';
    }
    like dies {
        once_per(sub { $_ }, 2, 'Work::same', hold => 2.5)
    },
        qr( \A Expected\ hold\ to\ be\ a\ whole\ number\  )x,
        'a hold that isn\'t a whole number';
    like dies {
        once_per(sub { $_ }, 2, 'Work::same', wait => 1)
    },
        qr( \A Expected\ no\ option\ wait\  )x, 'once_per\'s own checked too';
    like dies { in_workers(2, 'Work::same', window => 1) },
        qr( \A Expected\ a\ window\ at\ least\ the\ number\ of\ workers\  )x,
        'a window too small';
    ok lives {
        once_per(sub { $_ }, 2, 'Work::same', ordered => 0, hold => 0)
    },
        'once_per\'s ordered, and a hold of 0';
};

subtest 'a module that won\'t load says why' => sub {
    like dies { in_workers(2, 'No::Such::module') },
        qr( \A Expected\ the\ function's\ module,\ No::Such,\ to\ load:\ Can't\ locate\ No/Such\.pm\ in\ \@INC )x,
        'one not found';
    my $broken = "$dir/broken";
    mkdir $broken or die "Can't make $broken: $!";
    open my $fh, '>', "$broken/Broken.pm"
        or die "Can't write $broken/Broken.pm: $!";
    print { $fh }
        "package Broken;\nuse v5.36;\n\nsub f (\$x) { return \$x + }\n\n1;\n";
    close $fh;
    local @INC = ($broken, @INC);
    like dies { in_workers(2, 'Work::same', init => 'Broken::f') },
        qr( \A Expected\ init's\ module,\ Broken,\ to\ load:\ syntax\ error\ at\ \S+Broken\.pm\ line\ 4 )x,
        'one that doesn\'t compile';
};

subtest 'a code reference to a named sub, as its name' => sub {
    is [Ekorn::Pipeline->new(in_workers(3, \&Work::times_ten))->(1 .. 6)],
        [10, 20, 30, 40, 50, 60],
        'the block';
    my $log = "$dir/coderef-init.log";
    is [
        Ekorn::Pipeline->new(in_workers(
            2, \&Work::greet, init => \&Work::log_init, init_args => [$log, 'hi'],
            done => \&Work::log_done,
        ))->(1 .. 4)
        ],
        [map { "hi $_" } 1 .. 4], 'init and done too';
    is scalar(grep { m( \A done\ )x } logged($log)), 2, 'done in each worker';
    is [
        Ekorn::Pipeline->new(in_workers_as_ready(2, \&Work::times_ten))->(1 .. 3)]
        ->@*, 3, 'unordered';
    my @rows = map { {id => $_, key => $_ % 2} } 1 .. 4;
    is [
        Ekorn::Pipeline->new(once_per(
            sub { $_->{key} }, 2, \&Work::times_ten,
            join => sub ($row, $got) { $row->{id} . ":$got" },
        ))->(@rows)
        ],
        ['1:10', '2:0', '3:10', '4:0'], 'once_per';
    ok all_reaped(), 'every worker reaped';
};

subtest 'the block\'s results, in order' => sub {
    is [Ekorn::Pipeline->new(in_workers(4, 'Work::jittery'))->(1 .. 40)],
        [map { $_ * 10 } 1 .. 40], 'in order';
    is [Ekorn::Pipeline->new(in_workers(3, 'Work::odd_dropped_even_twice'))
            ->(1 .. 6)
        ], [2, 2, 4, 4, 6, 6],
        'drops and many';
    ok all_reaped(), 'every worker reaped';
};

subtest 'in new perls, not this one' => sub {
    my @got = Ekorn::Pipeline->new(in_workers(2, 'Work::whose'))->(1 .. 4);
    ok !(grep { m( from\ $$ \z )x } @got), 'none from this process';
};

subtest 'faster, for work that waits' => sub {
    my $start = time;
    my @got   = Ekorn::Pipeline->new(in_workers(8, 'Work::nap'))->(1 .. 32);
    my $took  = time - $start;
    is \@got, [1 .. 32], 'all the values';
SKIP:
    {
        skip 'under Devel::Cover, which slows every worker', 1 unless $timed;

        # Halfway to the 3.2s one at a time would take, for room to start
        # eight workers, which on Windows can take half a second or more.
        ok $took < 2.4,
            sprintf 'took %.2fs, against 3.2s one at a time, starting included', $took;
    }
};

subtest 'nothing started for a run without values' => sub {
    my $before = @Ekorn::Pipeline::Workers::FORKED;
    is [Ekorn::Pipeline->new(in_workers(4, 'Work::same'))->()], [],
        'no results';
    is scalar @Ekorn::Pipeline::Workers::FORKED, $before, 'no worker started';
};

subtest 'a stop after it cuts the work short' => sub {
    my $log = "$dir/take.log";
    my $how;
    my $source = source {
        my $i = 0;
        return (sub { $i < 1000 ? ++$i : () }, sub ($h) { $how = $h });
    };
    my @got = Ekorn::Pipeline->new(
        in_workers(
            4, 'Work::logged', init => 'Work::log_path', init_args => [$log],
        ),
        take(3),
    )->iterator($source)->all;
    is \@got, [1, 2, 3], 'the first three';
    ok logged($log) <= 3 + 8, scalar(logged($log)) . ' of 1000 started';
    is $how, 'stopped', 'the source told';
    ok all_reaped(), 'every worker reaped';
};

subtest 'errors and stops in the block, in their turn' => sub {
    like dies {
        Ekorn::Pipeline->new(in_workers(4, 'Work::bad_at_five'))->(1 .. 20)
    }, qr( bad\ 5 )x, 'the error';
    is [Ekorn::Pipeline->new(in_workers(3, 'Work::stop_at_four'))->(1 .. 50)],
        [1, 2, 3, 'last'], 'the stop';
    # All four are sent before the flush, which takes 1, 2 and 3 as each
    # is back, then meets 4's stop (2026-0065's D17).
    is [Ekorn::Pipeline->new(in_workers(4, 'Work::staggered_stop'))->(1 .. 4)],
        [1, 2, 3, 'stop'], 'a stop in the flush, with all the flush took';
    is [Ekorn::Pipeline->new(in_workers(1, 'Work::hash_stop_at_two'))->(1 .. 4)
        ],
        [1], 'a stop that isn\'t an array, carrying nothing (D18)';
    ok all_reaped(), 'every worker reaped';
};

subtest 'an error object crosses as it was' => sub {
    my $hash
        = dies { Ekorn::Pipeline->new(in_workers(2, 'Work::dies_with_hash'))->(7) };
    is $hash, {code => 42, value => 7}, 'a hash';
    my $object = dies {
        Ekorn::Pipeline->new(in_workers(2, 'Work::dies_with_object'))->(7)
    };
    isa_ok $object, ['Work::Error'], 'an object';
    is $object->message, 'no 7', 'with its methods';
    is
        dies { Ekorn::Pipeline->new(in_workers(2, 'Work::dies_with_handle'))->(7) },
        "Pipeline stage #1 failed at ${\ __FILE__ } line ${\ (__LINE__ - 1) }:\n"
        . "    Work::Error: a handle for 7\n",
        'one that can\'t be frozen, as its message, with no line of the stage\'s';
    ok all_reaped(), 'every worker reaped';
};

subtest 'a worker\'s token is in its environment, not its command line' => sub {
    # A command line is readable by every user of the computer, an
    # environment only by its own (Ekorn-Pipeline's 2026-0065, D16).
    my($seen) = Ekorn::Pipeline->new(in_workers(2, 'Work::started_with'))->(1);
    is $seen->{argv}, [match qr( \A \d+ \z )x],
        'only the port on the command line';
    is $seen->{token_in_env}, 0, 'and the token taken out of %ENV once read';
    ok !exists $ENV{EKORN_PIPELINE_WORKERS_TOKEN},
        'never in the program\'s own';
    ok all_reaped(), 'every worker reaped';
};

subtest 'a worker that dies hard is that value\'s error' => sub {
    like dies {
        Ekorn::Pipeline->new(in_workers(2, 'Work::exits_at_two'))->(1 .. 6)
    },
        qr( ^ \s* in_workers\ lost\ worker\ -?\d+,\ which\ exited,\ status\ \d+,\ with\ value\ \#2 $ )xm,
        'says which value';
    like dies {
        Ekorn::Pipeline->new(in_workers_as_ready(2, 'Work::exits_at_two'))->(1 .. 6)
    },
        qr( ^ \s* in_workers_as_ready\ lost\ worker\ -?\d+,\ which\ exited, )xm,
        'naming the stage that ran it (2026-0065\'s D22)';
    ok all_reaped(), 'every worker reaped';
};

subtest 'what can\'t cross' => sub {
    like dies {
        Ekorn::Pipeline->new(in_workers(2, 'Work::same'))->(sub { 1 })
    },
        qr( in_workers\ can't\ send\ value\ \#1\ to\ a\ worker:\ Can't\ store\ CODE\ items\ at\ \S+\ line\ \d+\.\n \z )x,
        'a code reference given';
    like dies { Ekorn::Pipeline->new(in_workers(2, 'Work::gives_code'))->(1) },
        qr( in_workers\ can't\ send\ back\ the\ results\ of\ value\ \#1:\ Can't\ store\ CODE\ items\n \z )x,
        'a code reference returned';
    # once_per sends keys, and says so, and which stage it is (D22).
    like dies {
        Ekorn::Pipeline->new(once_per(
            sub {
                sub { 1 }
            },
            2,
            'Work::same',
        ))->(1)
    },
        qr( once_per\ can't\ send\ key\ \#1\ to\ a\ worker:\ Can't\ store\ CODE\ items )x,
        'a key that can\'t be frozen';
    like dies {
        Ekorn::Pipeline->new(once_per(sub { $_ }, 2, 'Work::gives_code'))->(1)
    },
        qr( once_per\ can't\ send\ back\ the\ results\ of\ key\ \#1: )x,
        'a key\'s results that can\'t be frozen';
    ok all_reaped(), 'every worker reaped';
};

subtest 'each worker set up once, given arguments; done as it leaves' => sub {
    my $log = "$dir/init.log";
    my @got = Ekorn::Pipeline->new(in_workers(
        3, 'Work::greet', init => 'Work::log_init', init_args => [$log, 'hello'],
        done => 'Work::log_done',
    ))->(1 .. 12);
    is \@got, [map { "hello $_" } 1 .. 12],
        'the block given what init returned';
    my @lines = logged($log);
    is scalar(grep { m( \A init\ )x } @lines), 3,
        'init once in each of three workers';
    is scalar(grep { m( \A done\ )x } @lines), 3, 'done once in each';
    like dies {
        Ekorn::Pipeline->new(in_workers(
            2, 'Work::same', init => 'Work::no_database',))->(1 .. 5)
    },
        qr( in_workers\ couldn't\ set\ up\ a\ worker:\ no\ database\ at\ \S+\ line\ \d+\.\n \z )x,
        'a failed init is the run\'s error';
    ok all_reaped(), 'every worker reaped';
};

subtest 'the block sees where its value stands' => sub {
    my $source = source {
        my @rows = map { "line $_" } 1 .. 3;
        my $i    = 0;
        return {
            step     => sub { $i < @rows ? $i++ : () },
            original => sub { $rows[$i - 1] },
            context  => {file => 'f.txt'},
        };
    };
    my @got = Ekorn::Pipeline->new(in_workers(2, 'Work::where'))
        ->iterator($source)
        ->all;
    is [map { $_->[1]{file} } @got], ['f.txt', 'f.txt', 'f.txt'],
        'the run\'s context';
    is [map { $_->[2] } @got], ['line 1', 'line 2', 'line 3'],
        'each its own original';
    is [map { $_->[3] } @got], [1, 1, 1],
        'its number as it arrived: none had left the run';
};

subtest 'unordered: as they finish' => sub {
    my $start = time;
    my @got
        = Ekorn::Pipeline->new(in_workers_as_ready(4, 'Work::slow_first'))
        ->(1 .. 20);
    my $took = time - $start;
    is [sort { $a <=> $b } @got], [1 .. 20], 'every value';
    is $got[-1],                  1,         'the slow one last';
};

subtest 'each result says where it came from, after the stage' => sub {
    is [
        Ekorn::Pipeline->new(
            in_workers_as_ready(3, 'Work::jittery'), sub { result_original . '=' . $_ },
        )->(1 .. 9)]
        ->@*, 9, 'nine';
    my @got = Ekorn::Pipeline->new(
        in_workers_as_ready(3, 'Work::jittery'),
        sub { result_original . '=' . $_ },
    )->(1 .. 9);
    is [sort @got], [sort map { "$_=" . $_ * 10 } 1 .. 9],
        'each its own value\'s';
};

subtest 'once_per: each key once' => sub {
    my $log  = "$dir/geo.log";
    my @rows = map { {id => $_, postcode => 'PC' . ($_ % 5)} } 1 .. 20;
    my @got  = Ekorn::Pipeline->new(once_per(
        sub { $_->{postcode} }, 5, 'Work::geo',
        init      => 'Work::log_path',
        init_args => [$log],
        join      => sub ($row, $geo) { +{%$row, geo => $geo} },
    ))->(@rows);
    is \@got, [map { +{%$_, geo => "geo:$_->{postcode}"} } @rows],
        'every row, joined';
    is [sort { $a cmp $b } logged($log)], [map { "PC$_" } 0 .. 4],
        'five lookups for twenty rows';
};

subtest 'nested in itself' => sub {
    is [Ekorn::Pipeline->new(in_workers(2, 'Work::nested'))->(1, 10)],
        [[10, 20, 30], [100, 110, 120]],
        'a run of it inside its block';
    ok all_reaped(), 'every worker reaped';
};

subtest 'iterated, fed, and let go' => sub {
    my $iter = Ekorn::Pipeline->new(in_workers(2, 'Work::times_ten'))
        ->iterator(from_array(1 .. 5));
    my @got;
    while (defined(my $v = $iter->next)) { push @got, $v }
    is \@got, [10, 20, 30, 40, 50], 'next, one at a time';
    my $early = Ekorn::Pipeline->new(in_workers(2, 'Work::times_ten'))
        ->iterator(from_array(1 .. 100));
    is $early->next, 10, 'one taken';
    undef $early;
    ok all_reaped(), 'every worker reaped, once let go';
};

done_testing;


# A sub of the program's script, which no worker loads.
sub in_the_script ($x) { return $x }

package Script::Local {
    sub look ($x) { return $x }
}
