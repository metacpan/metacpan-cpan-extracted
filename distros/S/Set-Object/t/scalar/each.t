use strict;
use warnings;
use Test::More tests => 5;
use Set::Object;

my @a = ("a".."e", 0);
my $a = Set::Object->new(@a);

my ($e, %e);
while (defined($e = $a->each)) {
    $e{$e}++;
}
ok(!defined $e, "each ends with undef");
is_deeply(\%e, { map { $_ => 1 } @a }, "each returns every member once");

%e = ();
$e{$_}++ while defined($_ = $a->each);
is(scalar(keys %e), scalar(@a), "each restarts after the end");

my $obj = {};
my $s = Set::Object->new($obj);
is($s->each, $obj, "each returns objects");
ok(!defined(Set::Object->new->each), "each on an empty set");
