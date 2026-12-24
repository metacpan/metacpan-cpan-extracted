use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready ();

sub subscribe { Future::Ready::_subscribe_ready(@_) }

for my $method (qw(done fail cancel)) {
    my $f = Future->new;
    my $original = $f;
    my @events;
    $f->on_ready(sub { undef $f });
    my $later;
    subscribe($f, sub {
        push @events, 'first';
        $later->remove;
        subscribe($original, sub { push @events, 'inline' });
    });
    $later = subscribe($f, sub { push @events, 'removed' });
    my $cb = sub { push @events, shift };
    my $one = subscribe($f, $cb);
    subscribe($f, $cb);
    $one->remove;
    $one->remove;
    $f->$method($method eq 'fail' ? ("failed\n") : ());
    is \@events, ['first', 'inline', exact_ref($original)], "$method delivers the original in order";
    subscribe($original, $cb)->remove;
    is scalar @events, 4, 'already-ready callback ran inline';
    is $events[-1], exact_ref($original), 'same source';
    $original->failure if $original->is_failed;
}

for my $immediate (0, 1) {
    my $f = Future->new;
    $f->done if $immediate;
    my (@warnings, $seen);
    {
        local $SIG{__WARN__} = sub { push @warnings, shift; die "warning failed\n" };
        subscribe($f, sub { die "observer died\n" });
        subscribe($f, sub { $seen = shift });
        $f->done unless $immediate;
    }
    like \@warnings, [match qr/observer died/], 'exception reported';
    is $seen, exact_ref($f), 'a throwing warning handler cannot prevent the next delivery';
    ok $f->is_done, 'outcome unchanged';
}

for my $reused (0, 1) {
    my $source = Future->new;
    my @order;
    subscribe($source, sub { die 'removed' })->remove if $reused;
    $source->on_ready(sub { push @order, 'direct' });
    subscribe($source, sub { push @order, 'viewer' });
    $source->done;
    is \@order, $reused ? [qw(viewer direct)] : [qw(direct viewer)],
        'dispatcher keeps its position relative to ordinary callbacks';
}
done_testing;
