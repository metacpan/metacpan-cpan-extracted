#!perl
use 5.010;
use strict;
use warnings;
use Config;
use Test::More;
use Template::Stencil;

# Fork is the production model (Hyperman workers): the child inherits
# the engine memory wholesale and renders independently. Windows has no
# fork - perl emulates it with an ithread, which exercises the clone path
# below rather than the COW-inherit path this block is here to check.
SKIP: {
    skip 'no real fork on this platform', 3 if $^O eq 'MSWin32';
    my $s = Template::Stencil->new;
    is($s->render('{% v %}', { v => 'pre' }), 'pre', 'parent warm');
    my $pid = open my $rd, '-|';
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        print $s->render('{% v %}', { v => 'child' });
        exit 0;
    }
    my $got = do { local $/; <$rd> };
    close $rd;
    is($got, 'child', 'render in forked child');
    is($s->render('{% v %}', { v => 'post' }), 'post',
       'parent still renders after child exit');
}

# ithreads: a cloned object lazily rebuilds its own engine (fresh
# cache) from its cloned options; the parent's engine is untouched.
SKIP: {
    skip 'no ithreads in this perl', 4
        unless $Config{useithreads} && eval { require threads; 1 };
    my $s = Template::Stencil->new(filters => { up => sub { uc $_[0] } });
    is($s->render('{% v | up %}', { v => 'a' }), 'A', 'parent renders');
    my $thr = threads->create(sub {
        my $out = eval { $s->render('{% v | up %}', { v => 'b' }) };
        return $@ ? "ERR:$@" : $out;
    });
    my $res = $thr->join;
    is($res, 'B', 'cloned object renders in thread');
    is($s->render('{% v | up %}', { v => 'c' }), 'C',
       'parent renders after join');
    my $thr2 = threads->create(sub { 1 });
    $thr2->join;
    pass('clone + join with no use does not crash');
}

# A switch in a forked child and in a thread: compiled regexes live in the
# program's own memory (no perl regex objects), so a child inheriting the
# warm engine and a thread rebuilding its own both run them; a data pattern
# is compiled per evaluation and a predicate is a perl call in the thread.
my $switch_tmpl = '{% for i in l %}{% switch i %}{% case /^\d+$/ %}n{% case =~ p %}p'
       . '{% case \&short %}s{% case [1 .. 9] %}r{% default %}.{% end %}{% end %}';
my %switch_data = (l => [ '12', 'xyz', 'ab', 'abcdef' ], p => qr/^x/);
my $want = 'nps.';
SKIP: {
    skip 'no real fork on this platform', 2 if $^O eq 'MSWin32';
    my $s = Template::Stencil->new(filters => { short => sub { length $_[0] < 3 } });
    is($s->render($switch_tmpl, \%switch_data), $want, 'switch in the parent');
    my $pid = open my $rd, '-|';
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        print $s->render($switch_tmpl, \%switch_data);
        exit 0;
    }
    my $got = do { local $/; <$rd> };
    close $rd;
    is($got, $want, 'switch in a forked child, on the inherited engine');
}
SKIP: {
    skip 'no ithreads in this perl', 2
        unless $Config{useithreads} && eval { require threads; 1 };
    my $s = Template::Stencil->new(filters => { short => sub { length $_[0] < 3 } });
    is($s->render($switch_tmpl, \%switch_data), $want, 'switch before the thread');
    my @res = map { $_->join } map {
        threads->create(sub {
            my $out = eval { join '', map { $s->render($switch_tmpl, \%switch_data) } 1 .. 50 };
            return $@ ? "ERR:$@" : $out;
        })
    } 1 .. 4;
    is_deeply(\@res, [ ($want x 50) x 4 ],
              'switch in four threads at once, each on its own rebuilt engine');
}

done_testing;
