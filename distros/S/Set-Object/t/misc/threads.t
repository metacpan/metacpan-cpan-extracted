use strict;
use warnings;
use Config;
use Test::More;
BEGIN {
    plan skip_all => 'threads missing' unless $Config{useithreads};
    plan skip_all => 'threads unstable < 5.10' if $] < 5.010;
}
use threads;
use threads::shared;
use Set::Object qw(set weak_set);

plan tests => 14;

my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };

my $obj = { name => "obj" };
my $set = set("a", "b", $obj);

# sets are cloned for each thread, like other perl data
my @got = threads->create({ context => 'list' }, sub {
    my @r = ($set->size, $set->includes($obj) ? 1 : 0);
    $set->insert("c", {});
    $set->remove("a", $obj);
    push @r, $set->size, join(",", sort grep { !ref } $set->members);
    @r;
})->join;
is_deeply(\@got, [3, 1, 3, "b,c"], "thread works on its own copy");
is($set->size, 3, "parent set unchanged");
ok($set->includes("a", "b", $obj), "parent members unchanged");

# the clone holds the thread's copies of the members
@got = threads->create({ context => 'list' }, sub {
    my ($member) = grep { ref } $set->members;
    ($member == $obj ? 1 : 0, $member->{name});
})->join;
is_deeply(\@got, [1, "obj"], "members are the thread's copies");

# weak sets
my $kept = { name => "kept" };
my $weak = weak_set($kept, $obj);
@got = threads->create({ context => 'list' }, sub {
    my @r = ($weak->size, $weak->is_weak ? 1 : 0);
    undef $kept;
    push @r, $weak->size;
    @r;
})->join;
is_deeply(\@got, [2, 1, 1], "weak set clone drops a member freed in the thread");
is($weak->size, 2, "parent weak set unchanged");
{
    my $tmp = {};
    $weak->insert($tmp);
}
is($weak->size, 2, "parent weak set still weak");

# keyed sets
my $keyed = set({ k => 1 }, { k => 2 })->key_by(sub { $_[0]{k} });
@got = threads->create({ context => 'list' }, sub {
    my @r = ($keyed->includes({ k => 1 }) ? 1 : 0);
    $keyed->remove({ k => 2 });
    push @r, $keyed->size, $keyed->insert({ k => 1 });
    @r;
})->join;
is_deeply(\@got, [1, 1, 0], "keyed set clone keeps its keys");
is($keyed->size, 2, "parent keyed set unchanged");

# a set created and destroyed in many threads
my @threads = map {
    threads->create({ context => 'list' }, sub {
        my $s = set(1 .. 100, map { {} } 1 .. 100);
        $s->remove(1 .. 50);
        $s->size + $set->size;
    })
} 1 .. 4;
is_deeply([map { $_->join } @threads], [(153) x 4], "concurrent threads");

# each iterator state is cloned too
my $iter = set(1, 2, 3);
my $first = $iter->each;
@got = threads->create({ context => 'list' }, sub {
    my @r; while (defined(my $e = $iter->each)) { push @r, $e } scalar @r
})->join;
is($got[0], 2, "each continues in the thread");

# threads::shared cannot share sets
my $shared = set(1);
share($shared);
eval { $shared->size };
like($@, qr/does not support threads::shared/, "shared sets croak");
undef $shared;

is(threads->list, 0, "all threads joined");
is_deeply(\@warnings, [], "no warnings");
