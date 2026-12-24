#!/usr/bin/perl

# Other behavior fixed in 3.000.

use strict;
use warnings;

use Test2::V0;
use Net::Netmask;

sub block { return Net::Netmask->new2( $_[0] ) }

# Leading zeros in a prefix length
for my $net ( '10.0.0.0/08', '10.0.0.0/00', '10.0.0.0/032', '::/00', '2001:db8::/032' ) {
    is( scalar block($net), U(), "$net rejected" );
    is( Net::Netmask->errstr, "could not parse $net", "$net error" );
}
for my $net ( '10/08', '10.0/08', '10.0.0/08' ) {
    is( scalar Net::Netmask->new2( $net, shortnet => 1 ), U(), "$net rejected with shortnet" );
}
for my $net ( '0.0.0.0/0', '10.0.0.0/8', '10.0.0.0/10', '::/0', '2001:db8::/100' ) {
    is( block($net)->desc, $net, "$net accepted" );
}
is( Net::Netmask->new2( '10/8', shortnet => 1 )->desc, '10.0.0.0/8', 'shortnet /8 accepted' );

# cidrs2contiglists must not mix address families
my @lists =
  cidrs2contiglists( map { block($_) } '::/8', '0.0.0.0/0', '10.0.0.0/8', '100::/8' );
is(
    [ map { [ map { $_->desc } @$_ ] } @lists ],
    [ [ '0.0.0.0/0', '10.0.0.0/8' ], [ '::/8', '100::/8' ] ],
    'cidrs2contiglists separates IPv4 and IPv6'
);

# dumpNetworkTable must not change the table
my $table = {};
block($_)->storeNetblock($table) for '10.0.0.0/8', '2001:db8::/32';
my @keys = sort keys %$table;
is( [ map { $_->desc } dumpNetworkTable($table) ], [ '10.0.0.0/8', '2001:db8::/32' ], 'dump' );
is( [ sort keys %$table ], \@keys, 'dumpNetworkTable leaves the table alone' );

# Overloaded comparison with a string
my $block = block('10.0.0.0/8');
ok( $block eq '10.0.0.0/8',             'eq string' );
ok( '10.0.0.0/8' eq $block,             'string eq' );
ok( $block == '10.0.0.0/8',             '== string' );
ok( $block eq '10.0.0.0/255.0.0.0',     'eq an equivalent form' );
ok( !( $block eq '10.0.0.0/9' ),        'eq a different block' );
ok( $block ne '::/0',                   'ne an IPv6 block' );
ok( $block lt '11.0.0.0/8',             'lt string' );
ok( '9.0.0.0/8' lt $block,              'string lt (swapped)' );
ok( !( '11.0.0.0/8' lt $block ),        'string not lt (swapped)' );
is( ( '11.0.0.0/8' <=> $block ), 1,     'string <=> (swapped)' );
is( ( $block cmp '11.0.0.0/8' ), -1,    'cmp string' );

for my $bad ( 'garbage', '', undef ) {
    my $name = defined $bad ? "'$bad'" : 'undef';
    like(
        dies { my $r = $block eq $bad },
        qr/\Acannot compare: invalid argument: .+ at \Q${\ __FILE__ }\E line /,
        "eq $name croaks at the caller"
    );
}

block('bogus');
ok( $block eq '10.0.0.0/8', 'eq after a failed parse' );
is( Net::Netmask->errstr, 'could not parse bogus', 'eq does not change errstr' );

# cidrs2inverse used to hang here
{
    local $SIG{ALRM} = sub { die "timed out\n" };
    alarm 10;
    my @inverse = eval { cidrs2inverse('2001:db8::/32') };
    alarm 0;
    is( [ map { $_->desc } @inverse ], ['2001:db8::/32'], 'IPv6 inverse without exclusions' );
}

done_testing;
