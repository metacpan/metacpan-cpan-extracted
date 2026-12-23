use strict;
use warnings;
use Config;
BEGIN {
    unless ($Config{useithreads}) {
        print "1..0 # SKIP perl without ithreads\n";
        exit 0;
    }
}
use threads;
use Test::More;
use Time::ToHash qw(format_datetime);

format_datetime(0);

my @threads = map {
    my ($zone, $offset) = @$_;
    threads->create(sub {
        my $bad = 0;
        for (1 .. 5000) {
            my $r = format_datetime(0, $zone);
            $bad++ unless $r && $r->{rfc822} =~ /\Q$offset\E$/;
        }
        return $bad;
    });
} ([ 'UTC', '+0000' ], [ 'Asia/Tokyo', '+0900' ]) x 2;

is($_->join, 0, 'thread got its own results') for @threads;
is(format_datetime(0)->{year}, 1970, 'parent still works');

done_testing();
