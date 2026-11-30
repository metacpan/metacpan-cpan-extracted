use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# Skips without what callers bring, as the distribution needs only Future.
BEGIN {
    for my $module (qw(Future::AsyncAwait Mojolicious Future::Mojo)) {
        eval "require $module; 1" or skip_all("needs $module");
    }
}

# Mojolicious: Mojo::UserAgent's promises, given to the stage as they
# are, from Mojo's own async and await, and through Future::Mojo; real
# HTTP to an app on Mojo's loop, in this process, as the user agent's
# own server runs it.

use Mojo::Base -async_await;
use Future::Mojo;
use Mojo::IOLoop;
use Mojo::Promise;
use Mojo::UserAgent;
use Mojolicious;
use Time::HiRes qw(time);

use Ekorn::Pipeline;
use Ekorn::Pipeline::Tooling qw(:flow :taps :context);
use Ekorn::Pipeline::Futures qw(in_futures in_futures_as_ready);

$SIG{ALRM} = sub { die "hung\n" };
alarm 60;

# Answers /page/N?ms=M with "page N", after M milliseconds.
my $app = Mojolicious->new;
$app->log->level('fatal');
$app->routes->get(
    '/page/:n' => sub ($c) {
        $c->render_later;
        Mojo::IOLoop->timer(($c->param('ms') // 0) / 1000 =>
            sub { $c->render(text => 'page ' . $c->stash('n')) },);
    },
);
my $ua = Mojo::UserAgent->new;
$ua->server->app($app);


sub urls ($ms, @n) {
    return map { "/page/$_?ms=" . (ref $ms ? $ms->($_) : $ms) } @n;
}


subtest 'Mojo::Promise, as get_p gives it' => sub {
    my $start = time;
    my @got   = Ekorn::Pipeline->new(in_futures(
        20,
        sub ($url) {
            $ua->get_p($url)->then(sub ($tx) {
                $tx->res->body;
            });
        },
    ))->(urls(100, 1 .. 40));
    my $took = time - $start;
    is \@got, [map { "page $_" } 1 .. 40], 'every page, in order';
    ok $took < 1.5,
        sprintf
        'took %.2fs, against 4s one at a time: a connection each, as it comes',
        $took;
};

subtest "Mojo's own async and await" => sub {
    my $block = async sub ($url) {
        my $tx = await $ua->get_p($url);
        return $tx->res->body;
    };
    is [Ekorn::Pipeline->new(in_futures(10, $block))->(urls(20, 1 .. 10))],
        [map { "page $_" } 1 .. 10],
        'an async sub giving a Mojo::Promise';
};

subtest 'through Future::Mojo' => sub {
    my $block = sub ($url) {
        my $f = Future::Mojo->new;
        # The callbacks return nothing: a Future returned would be taken as a
        # promise to follow.
        my $relay = $ua->get_p($url)
            ->then(
                sub ($tx) { $f->done($tx->res->body); return },
                sub ($e) { $f->fail($e); return },
            );
        return $f;
    };
    is [Ekorn::Pipeline->new(in_futures(10, $block))->(urls(20, 1 .. 10))],
        [map { "page $_" } 1 .. 10],
        'a Future on Mojo\'s loop';
};

subtest 'unordered' => sub {
    my $start = time;
    my @got   = Ekorn::Pipeline->new(in_futures_as_ready(
        10,
        sub ($url) {
            $ua->get_p($url)->then(sub ($tx) {
                $tx->res->body;
            });
        },
    ))->(urls(sub ($n) { $n == 1 ? 400 : 20 }, 1 .. 20));
    my $took = time - $start;
    is $got[-1],    'page 1',                         'the slow page last';
    is [sort @got], [sort map { "page $_" } 1 .. 20], 'every page';
    ok $took < 0.7, sprintf 'took %.2fs', $took;
};

subtest 'a rejected promise in its turn' => sub {
    my @seen;
    my $block = sub ($x) {
        Mojo::Promise->timer($x == 3 ? 0.05 : 0.01)
            ->then(sub { die "bad $x\n" if $x == 3; $x });
    };
    like dies {
        Ekorn::Pipeline->new(in_futures(4, $block), peek { push @seen, $_ })
            ->(1 .. 10)
    }, qr( bad\ 3 )x,
        'the rejection, as it was';
    is \@seen, [1, 2], 'the results before it went on first';
    my $error = dies {
        Ekorn::Pipeline->new(in_futures(2, sub { Mojo::Promise->reject('bad') }))
            ->(1)
    };
    like $error, qr( ^ \s+ bad \n )xm,
        'a rejection that\'s a string, such as "Connection refused", on a line of its own';
    unlike $error, qr( Futures\.pm )x, 'without the stage\'s own line';
};

subtest 'each result says where it came from' => sub {
    my $block = sub ($x) {
        Mojo::Promise->timer($x % 3 ? 0.03 : 0.001)->then(sub { "r$x" });
    };
    is [
        Ekorn::Pipeline->new(
            in_futures(4, $block), sub { result_original . "=$_" },
        )->(1 .. 9)
        ],
        [map { "$_=r$_" } 1 .. 9], 'ordered';
};

subtest 'cut short: a promise is left to settle' => sub {
    my @promises;
    my $block = sub ($url) {
        my $p = $ua->get_p($url)->then(sub ($tx) {
            $tx->res->body;
        });
        push @promises, $p;
        return $p;
    };
    my $start = time;
    my @got   = Ekorn::Pipeline->new(in_futures_as_ready(10, $block), take(1))
        ->(urls(sub ($n) { $n == 1 ? 10 : 300 }, 1 .. 10));
    my $took = time - $start;
    is \@got, ['page 1'], 'the first page';
    ok $took < 0.25, sprintf 'took %.2fs: not waiting for the rest', $took;
    my $left = grep { !$_->AWAIT_IS_READY } @promises;
    ok $left > 0, "$left left in flight, as a Mojo::Promise can't be cancelled";
    Mojo::Promise->all(@promises[1 .. $#promises])->wait;
    ok !(grep { !$_->AWAIT_IS_READY } @promises),
        'they settle when the loop next runs';
};

subtest 'inside a running loop' => sub {
    for my $kind ('Mojo::Promise', 'Future::Mojo') {
        my $block = $kind eq 'Mojo::Promise'
            ? sub ($x) {
                Mojo::Promise->timer(0.01)->then(sub { $x });
            }
            : sub ($x) {
                my $f = Future::Mojo->new;
                Mojo::IOLoop->timer(0.01 => sub { $f->done($x) });
                $f;
            };
        my $error;
        Mojo::IOLoop->next_tick(sub {
            $error = dies { Ekorn::Pipeline->new(in_futures(4, $block))->(1 .. 10) };
            Mojo::IOLoop->stop;
        });
        Mojo::IOLoop->start;
        # A Mojo::Promise's loop is asked, so it's known to be running; a
        # Future::Mojo is a Future the stage can't see into, so it's
        # still waiting after its wait (D2, as amended).
        my $want
            = $kind eq 'Mojo::Promise'
            ? qr( Can't\ wait\ for\ a\ result:\ its\ event\ loop\ is\ already\ running )x
            : qr( Can't\ wait\ for\ a\ result:\ it\ was\ still\ waiting\ after\ its\ wait )x;
        like $error, $want, "$kind: croaks";
    }
};

alarm 0;
done_testing;
