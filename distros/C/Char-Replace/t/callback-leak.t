#!/usr/bin/perl -w

# Tests that replace() frees its output buffer when a callback result
# croaks on stringification (the error must reach the caller).

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use Char::Replace;

{
    package Boom;
    use overload '""' => sub { die "boom\n" };
}

sub rss_kb {
    my $r = `ps -o rss= -p $$ 2>/dev/null`;
    return defined $r && $r =~ /(\d+)/ ? $1 : undef;
}

my $in  = ( "b" x ( 1 << 20 ) ) . "a";
my $map = [ (undef) x 97, sub { bless {}, 'Boom' } ];

like dies { Char::Replace::replace( $in, $map ) }, qr/^boom/, "stringification error reaches the caller";

# ASan and valgrind hold freed memory back, so RSS does not reflect leaks
my $instrumented = $ENV{ASAN_OPTIONS} || ( $ENV{LD_PRELOAD} || '' ) =~ /valgrind|vgpreload/;

if ($instrumented) {
    note "memory checker detected: RSS check skipped";
}
elsif ( defined rss_kb() ) {
    eval { Char::Replace::replace( $in, $map ) } for 1 .. 20;    # warm up the allocator
    my $before = rss_kb();
    eval { Char::Replace::replace( $in, $map ) } for 1 .. 200;
    my $grown_mb = ( rss_kb() - $before ) / 1024;
    ok $grown_mb < 50, "200 failing calls on a 1 MiB input do not leak their output"
        or diag "RSS grew by $grown_mb MiB";
}
else {
    note "ps -o rss unavailable: memory check skipped";
}

done_testing;
