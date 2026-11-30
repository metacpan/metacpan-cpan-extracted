use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# once_per's own promises, as the fork and MCE prototypes tried them,
# with the functions it runs named in t/lib/Work.pm; and every stage's
# argument checks.

use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use lib "$Bin/lib";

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
# by the pool: kill 0 can't say on Windows, where a pid is soon another
# process's.
sub all_reaped () {
    return !grep { ($Ekorn::Pipeline::Workers::REAPED{$_} // 0) != $_ }
        @Ekorn::Pipeline::Workers::FORKED;
}


# The lines the workers logged, each to $log.PID.
sub logged ($log) {
    return map {
        open my $fh, '<', $_ or die $!;
        map { chomp; $_ } <$fh>
    } glob "$log.*";
}


# Rows, as from a CSV: an id, and a postcode shared with other rows.
my @rows = map { {id => $_, postcode => 'PC' . ($_ % 10)} } 1 .. 100;

my $enrich = sub ($row, $geo) { return {%$row, geo => $geo} };

subtest 'every stage\'s arguments' => sub {
    like dies { in_workers(0, 'Work::same') },
        qr( Expected\ a\ number\ of\ workers )x, 'no workers';
    like dies { in_workers(undef, 'Work::same') },
        qr( Expected\ a\ number\ of\ workers )x, 'no number';
    like dies { in_workers(4, 'Work::same', window => 2) },
        qr( Expected\ a\ window\ at\ least )x,
        'a window smaller than the pool';
    like dies { in_workers(2, 'Work::same', init_args => 'dsn') },
        qr( Expected\ init_args\ to\ be\ an\ array\ reference )x,
        'init_args not a list';
    like dies { in_workers(2, 'No::Such::Module::fn') },
        qr( Expected\ the\ function's\ module,\ No::Such::Module,\ to\ load:\ Can't\ locate )x,
        'a name whose module won\'t load';
    like dies { in_workers(2, 'not_a_name') },
        qr( Expected\ the\ function\ to\ be\ given\ by\ name )x,
        'a name without a module';
    like dies { once_per('key', 2, 'Work::same') },
        qr( Expected\ a\ code\ reference\ for\ the\ key )x,
        'a key that isn\'t code';
    like dies {
        once_per(sub { $_ }, 2, 'Work::same', join => 'join')
    },
        qr( Expected\ a\ code\ reference\ to\ join )x, 'a join that isn\'t code';
    like dies {
        Ekorn::Pipeline->new(once_per(sub { undef }, 2, 'Work::same'))->(1)
    }, qr( Expected\ a\ key )x,
        'a key that\'s undef';
};

subtest 'a key asked for while it\'s in flight waits for that lookup' => sub {
    my $log = "$dir/flight.log";
    my @got = Ekorn::Pipeline->new(once_per(
        sub { 'same' }, 4, 'Work::slow_lookup', init => 'Work::log_path',
        init_args => [$log],
    ))->(1 .. 20);
    is \@got,          [('geo:same') x 20], 'twenty results';
    is [logged($log)], ['same'],            'from one lookup';
};

subtest 'distinct keys concurrently' => sub {
    my @got = Ekorn::Pipeline->new(once_per(
        sub { $_->{postcode} },   10,                             'Work::timed_lookup',
        init => 'Work::log_path', init_args => ["$dir/many.log"], join => $enrich,
    ))->(@rows);
    is scalar @got, 100, 'every row';
    my @lookups = map { [split] } logged("$dir/many.log");
    is [sort map { $_->[0] } @lookups], [sort map { "PC$_" } 0 .. 9],
        'each key looked up once';
SKIP:
    {
        skip 'under Devel::Cover, which slows every worker', 1 unless $timed;

        # Every lookup started before any had ended, so all ten ran at
        # once. Timed by the lookups themselves, not the run, as starting
        # ten workers on Windows can take as long as the lookups do
        # (2026-0065's wash-up).
        my($last_start) = sort { $b <=> $a } map { $_->[1] } @lookups;
        my($first_end)  = sort { $a <=> $b } map { $_->[2] } @lookups;
        ok $last_start < $first_end,
            sprintf 'the last started %.2fs before the first ended',
            $first_end - $last_start;
    }
};

subtest 'unordered: a slow key holds up only its own values' => sub {
    my @got = Ekorn::Pipeline->new(once_per(
        sub { $_->{postcode} }, 4, 'Work::slow_pc1',
        init    => 'Work::log_path', init_args => ["$dir/any.log"], join => $enrich,
        ordered => 0,
    ))->(@rows);
    is [sort { $a->{id} <=> $b->{id} } @got],
        [map { +{%$_, geo => "geo:$_->{postcode}"} } @rows],
        'every row, enriched';
    is [map { $_->{postcode} } @got[-10 .. -1]], [('PC1') x 10],
        'the slow key\'s rows come last';
};

subtest 'a stop after it' => sub {
    my $log = "$dir/take.log";
    my @got = Ekorn::Pipeline->new(
        once_per(
            sub { $_ }, 4, 'Work::logged', init => 'Work::log_path',
            init_args => [$log],
        ),
        take(3),
    )->(1 .. 1000);
    is \@got, [1, 2, 3], 'the first three';
    ok logged($log) <= 3 + 8, scalar(logged($log)) . ' of 1000 looked up';
    ok all_reaped(),          'every worker reaped';
};

subtest 'errors and stops in the block' => sub {
    my @seen;
    my $failing = Ekorn::Pipeline->new(
        once_per(sub { $_ % 5 }, 2, 'Work::no_key_3'),
        sub { push @seen, $_; $_ },
    );
    like dies { $failing->(1 .. 20) }, qr( no\ key\ 3 )x, 'the worker\'s error';
    # Values taken in the flush before the error are lost with the run, so
    # those that went on are 1 and 2, or fewer: never one from key 3 on.
    is \@seen, [(1, 2)[0 .. $#seen]],
        'only values before the first with that key went on: ' . join ',', @seen;
    is [Ekorn::Pipeline->new(once_per(sub { $_ }, 1, 'Work::stop_at_four'))
            ->(1 .. 50)
        ], [1, 2, 3, 'last'],
        'a stop: the values before it, then its own';
    # Each key's lookup is sent before the flush, which joins 1, 2 and 3
    # as each is back, then meets 4's stop (2026-0065's D17), whose
    # values aren't joined.
    is [
        Ekorn::Pipeline->new(once_per(
            sub { $_ }, 4, 'Work::staggered_stop', join => sub ($v, @r) { "@r!" },
        ))->(1 .. 4)
        ],
        ['1!', '2!', '3!', 'stop'],
        'a stop in the flush, with all the flush joined';
    ok all_reaped(), 'every worker reaped';
};

subtest 'values wait in bounded numbers behind a slow key' => sub {
    my $feed = Ekorn::Pipeline->new(once_per(
        sub { $_ == 1 ? 'slow' : 'quick' }, 2, 'Work::slow_or_quick',
        hold => 50,
    ))->feed;
    my($peak, $out) = (0, 0);
    for my $i (1 .. 500) {
        $out  += () = $feed->push($i);
        $peak  = $i - $out if $i - $out > $peak;
    }
    $out += () = $feed->close;
    is $out, 500, 'every value';
    ok $peak <= 50, "at most $peak waiting at once";
};

subtest 'context in the block: the first value with the key\'s' => sub {
    my $source = source {
        my $i = 0;
        return {
            step     => sub { $i < 4 ? ++$i : () }, context => 'COLS',
            original => sub { "row $i" },
        };
    };
    my @got = Ekorn::Pipeline->new(once_per(sub { $_ % 2 }, 2, 'Work::where'))
        ->iterator($source)
        ->all;
    is [map { [$_->[1], $_->[2]] } @got],
        [
            ['COLS', 'row 1'], ['COLS', 'row 2'], ['COLS', 'row 1'],
            ['COLS', 'row 2'],
        ],
        'each value given its key\'s, from the first value that asked';
};

subtest 'nested in itself' => sub {
    is [
        Ekorn::Pipeline->new(once_per(sub { $_ % 3 }, 3, 'Work::nested_once_per'))
            ->(1 .. 6)
        ],
        [map { my $k = $_ % 3; [($k % 2) * 100, (($k + 1) % 2) * 100] } 1 .. 6],
        'a lookup that runs a once_per of its own';
    ok all_reaped(), 'every worker reaped';
};

done_testing;
