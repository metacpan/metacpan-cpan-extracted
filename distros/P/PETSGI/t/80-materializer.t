use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

use PETSGI::Materializer::File;

my $materializer = PETSGI::Materializer::File->new(
    root => tempdir(CLEANUP => 1),
    ttl => 60,
);
my $calls = 0;
my $first = $materializer->get_or_create(
    key => 'one', refresh => 1, create => sub { return 'V' . ++$calls },
);
my $second = $materializer->get_or_create(
    key => 'one', refresh => 0, create => sub { return 'V' . ++$calls },
);
is $first, 'V1', 'fresh materialization created';
is $second, 'V1', 'cached materialization reused';
is $calls, 1, 'provider not repeated';
my $third = $materializer->get_or_create(
    key => 'one', refresh => 1, create => sub { return 'V' . ++$calls },
);
is $third, 'V2', 'refresh replaces materialization';

done_testing;
