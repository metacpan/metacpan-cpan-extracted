use v5.40;
use blib;
use Test2::V1 -ipP;
use Parataxis qw[
    run async fiber yield await await_sleep with_timeout with_cancel nursery pmap
];
use Parataxis::Actor;
use Parataxis::Channel;
use Parataxis::Compat;
use Parataxis::Local;
use Parataxis::RateLimiter;
use Parataxis::Sync::WaitGroup;
subtest 're-entrant spawn of an active sub does not clobber parent pad/CvDEPTH' => sub {
    my $worker;
    $worker = sub ($n) {
        my $mine = "depth-$n";
        if ( $n > 0 ) {
            my $child = fiber { $worker->( $n - 1 ) };
            yield();
            my $res = $child->await;
            is $mine, "depth-$n", "parent lexical preserved at n=$n";
            return "$mine/$res";
        }
        yield();
        return $mine;
    };
    my $out = async { $worker->(3) };
    is $out, 'depth-3/depth-2/depth-1/depth-0', 'recursive active CV spawn preserved all pads';
};
subtest 'shared sub original PADLIST survives alternating park/exit cycles' => sub {
    my $shared = sub ($tag) {
        my $x = $tag;
        yield();
        return "$x-done";
    };
    my $res = async {
        my $f1 = fiber { $shared->('A') };
        my $f2 = fiber { $shared->('B') };
        my $r1 = $f1->await;
        my $r2 = $f2->await;
        my $f3 = fiber { $shared->('C') };
        return [ $r1, $r2, $f3->await ];
    };
    is $res, [ 'A-done', 'B-done', 'C-done' ], 'shared sub cleanly reused across interleaved parks';
};
subtest 'pmap feeder does not hang when all workers fail early' => sub {
    my $err;
    try {
        async {
            pmap { concurrency => 2 }, sub ($x) {
                await_sleep(1);
                die "boom-$x\n";
            }, ( 1 .. 10 );
        };
    }
    catch ($e) { $err = $e }
    like $err, qr/^boom-/, 'pmap propagated worker error without feeder deadlock';
};
subtest 'interrupted sleep recall does not spuriously wake a subsequent wait' => sub {
    my $ch  = Parataxis::Channel->new( capacity => 1 );
    my $res = async {
        my $f = fiber {
            try {
                with_timeout 10, sub { await_sleep(500) };
            }
            catch ($e) {
                my ( $got_ch, $val ) = Parataxis::Channel->select( [ $ch, 'get' ], timeout => 50 );
                return defined($got_ch) ? 'spurious' : 'timed_out_cleanly';
            }
        };
        return $f->await;
    };
    is $res, 'timed_out_cleanly', 'recalled sleep did not wake subsequent park';
};
subtest 'Channel->select with timeout => 0 returns immediately without hanging' => sub {
    my $ch  = Parataxis::Channel->new( capacity => 1 );
    my $res = async {
        return [ Parataxis::Channel->select( [ $ch, 'get' ], timeout => 0 ) ];
    };
    is $res, [ undef, undef ], 'select(timeout => 0) returned (undef, undef) immediately';
};
subtest 'Channel::put_priority preserves semaphore capacity accounting' => sub {
    my $ch = Parataxis::Channel->new( capacity => 1 );
    my $ok = async {
        $ch->put_priority('prio');
        is $ch->try_put('should_fail'), 0,          'try_put respects capacity while priority item sits in channel';
        is $ch->get,                    'prio',     'got priority item';
        is $ch->try_put('now_fits'),    1,          'capacity restored after consuming priority item';
        is $ch->get,                    'now_fits', 'got normal item';
        return 1;
    };
    ok $ok, 'Channel::put_priority accounting is balanced';
};
subtest 'yield(undef) preserves undef payload' => sub {
    my $f = Parataxis->new(
        code => sub {
            yield(undef);
            yield( undef, 'second' );
            return 'end';
        }
    );
    my @first = $f->call;
    is \@first, [undef], 'yield(undef) preserved leading undef';
    my @second = $f->call;
    is \@second, [ undef, 'second' ], 'yield(undef, "second") preserved leading undef';
    is $f->call, 'end',               'generator finished cleanly';
};
subtest 'Actor::swap rejects non-CODE refs and Actor::DESTROY fails queued asks' => sub {
    async {
        my $a = Parataxis::Actor->spawn( sub ( $self, $v ) { $v * 2 } );
        like dies { $a->swap( { not => 'code' } ) }, qr/requires a CODE ref/, 'swap rejects hashref';
        $a->stop;
    };
    my $fut;
    async {
        my $started = Parataxis::Channel->new( capacity => 1 );
        my $gate    = Parataxis::Channel->new( capacity => 1 );
        my $actor   = Parataxis::Actor->spawn(
            sub ( $self, $v ) {
                $started->try_put(1);
                $gate->get;
                return $v;
            }
        );
        $actor->send('first');
        $started->get;
        $fut = $actor->ask('queued');
        undef $actor;
        $gate->put(1);
    };
    ok $fut->is_ready,         'queued ask future was settled when actor was dropped';
    ok defined( $fut->error ), 'queued ask future failed instead of hanging';
};
subtest 'RateLimiter::acquire($n) lets parked waiter pass on stop() and refunds on cancel' => sub {
    my $passed = 0;
    async {
        my $rl = Parataxis::RateLimiter->new( rate => 1, burst => 2 );
        $rl->acquire(2);
        my $f = fiber {
            $rl->acquire(3);
            $passed = 1;
        };
        yield();
        $rl->stop;
        $f->await;
    };
    is $passed, 1, 'acquire(3) did not wedge on tokens 2..3 after stop()';
    my $tokens_after = async {
        my $rl = Parataxis::RateLimiter->new( rate => 0.1, burst => 1 );
        try {
            with_timeout 15, sub { $rl->acquire(2) };
        }
        catch ($e) { }
        my $t = $rl->tokens;
        $rl->stop;
        return $t;
    };
    is $tokens_after, 1, 'cancelled multi-token acquire refunded partial tokens';
};
subtest 'WaitGroup->add negative check does not mutate count on error' => sub {
    my $wg = Parataxis::Sync::WaitGroup->new( count => 1 );
    like dies { $wg->add(-5) }, qr/negative/, 'add(-5) croaked';
    is $wg->count, 1, 'WaitGroup count remained unchanged after croak';
};
subtest 'Compat::_store pads with NUL when offset exceeds current length' => sub {
    my $buf = 'ab';
    my $rc  = Parataxis::Compat::_store( \$buf, 5, 2, 'xy' );
    is $rc,  2,            'returned byte count';
    is $buf, "ab\0\0\0xy", '_store NUL-padded gap up to offset';
};
subtest 'Local stash cleaned up on inline-finished fibers' => sub {
    my $loc    = Parataxis::Local->new( default => 'd' );
    my $before = scalar keys %Parataxis::FIBER_LOCALS;
    async {
        my $f = fiber { $loc->set('val'); return 1 };
        is $f->result, 1, 'inline fiber returned';
    };
    my $after = scalar keys %Parataxis::FIBER_LOCALS;
    is $after, $before, 'no leftover FIBER_LOCALS entries after inline fiber exit';
};
done_testing;
