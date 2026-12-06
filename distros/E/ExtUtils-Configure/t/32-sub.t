use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

my $compiler = ExtUtils::Configure::Compiler->new(runner => sub { return (0, '') });

my @seen;
my $got = Fixture::probe([
    { name => 'first', sub => sub { return { libs => '-lwebkit', cflags => '-I/w', version => '4.1' } }, define => 'HAVE_W' },
    { name => 'second', sub => sub { push @seen, $_[0]; return 0 }, absent => 'NO_SECOND' },
    { name => 'third', sub => sub { push @seen, $_[0]; return 'yes' } },
    { name => 'fourth', sub => sub { return { found => 0 } } },
], compiler => $compiler);

my $first = $got->{answers}{first};
ok($first->{found}, 'a sub that returns a hash answers yes');
is($first->{libs}, '-lwebkit', 'its libs are kept');
is($first->{cflags}, '-I/w', 'its cflags are kept');
is($first->{version}, '4.1', 'and anything else it gave');
is($first->{define}, 'HAVE_W', "and the probe's name is set");

ok(!$got->{answers}{second}{found}, 'a sub that returns false answers no');
is($got->{answers}{second}{define}, 'NO_SECOND', 'and the absent name is set');
ok($got->{answers}{third}{found}, 'a sub that returns a true value answers yes');
ok(!$got->{answers}{fourth}{found}, 'a hash that says found 0 answers no');

is_deeply([ sort keys %{ $seen[0] } ], ['first'], 'the second is handed the answer before it');
is_deeply([ sort keys %{ $seen[1] } ], [ 'first', 'second' ], 'and the third both');
is($seen[0]{first}{version}, '4.1', 'with what they held');

done_testing;
