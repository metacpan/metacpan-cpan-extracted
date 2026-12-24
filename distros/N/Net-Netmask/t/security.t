#!/usr/bin/perl -w

# General security checks complement the individual CVE regression tests.

use strict;

use Test2::V0;
use Scalar::Util qw(refaddr);

use Net::Netmask;

Net::Netmask->debug(0);

# Validate addresses before returning a cross-family non-match.
for my $case (
    [ '0.0.0.0/0', '2001:db8::1', '2001:db8:::1' ],
    [ '::/0',      '192.0.2.1',   '192.0.2.256' ],
) {
    my ( $cidr, $valid, $invalid ) = @$case;
    my $block = Net::Netmask->new2($cidr);
    is( scalar $block->match($valid), undef, "$cidr does not match $valid" );
    like(
        dies { $block->match($invalid) },
        qr/\Acannot match on non-IP addresses/,
        "$cidr rejects malformed address $invalid"
    );
}

# These tests deliberately construct error objects with new().
no warnings 'deprecated';

# A block created from invalid input matched every address in 2.0003
like(
    dies { Net::Netmask->new('garbage')->match('8.8.8.8') },
    qr/\Acannot match on non-IP addresses at \Q${\ __FILE__ }\E line /,
    "'garbage'->match('8.8.8.8') properly dies at the caller"
);

# Blocks created from invalid input in list and enumeration functions
my $garbage = Net::Netmask->new('garbage');
for my $input ( '192.0.2.1/33', '2001:db8::1/129' ) {
    my $bad = Net::Netmask->new($input);
    ok( !$bad, "$input is false in boolean context" );
    like( $bad->{ERROR}, qr/illegal number of bits/, "$input retains its constructor error" );
    for my $method (qw(base first bits protocol size mask hostmask broadcast last next
                       maxblock inaddr inaddr4 inaddr6 nextblock split)) {
        my @args = $method eq 'split' ? (2) : $method eq 'nextblock' ? (0) : ();
        like(
            dies { $bad->$method(@args) },
            qr/\Acannot read network attributes: invalid block: illegal number of bits/,
            "$method rejects $input"
        );
    }
}
for my $route ( '0.0.0.0/0', '::/0' ) {
    my $block = Net::Netmask->new2($route);
    ok( $block ? 1 : 0, "$route is true in boolean context" );
    is( $block->base . '/' . $block->bits, $route, "valid $route retains its attributes" );
}

like( dies { $garbage->desc }, qr/\Acannot stringify: invalid block:/,
    'desc rejects an invalid block' );
ok( defined($garbage) && !$garbage, 'an invalid object is defined but false' );

{
    my $any = Net::Netmask->new2('0.0.0.0/0');
    for my $pair ( [ $garbage, $any, 'left' ], [ $any, $garbage, 'right' ] ) {
        my ( $left, $right, $side ) = @$pair;
        my $error = qr/\Acannot compare: invalid (?:block|argument):/;
        like( dies { my $r = $left <=> $right }, $error, "<=> rejects invalid $side operand" );
        like( dies { my $r = $left cmp $right }, $error, "cmp rejects invalid $side operand" );
        like( dies { my $r = $left == $right }, $error, "== rejects invalid $side operand" );
        like( dies { my $r = $left eq $right }, $error, "eq rejects invalid $side operand" );
    }
    is( "$any", '0.0.0.0/0', 'a valid default route still stringifies' );
    is( $any <=> Net::Netmask->new2('::/0'), -1, 'IPv4 still sorts before IPv6' );
}
ok( dies { $garbage->nth(2) }, "'garbage'->nth(2) dies properly" );
like(
    dies { $garbage->cidrs2cidrs() },
    qr/\ACannot call cidrs2cidrs with invalid ranges/,
    'cidrs2cidrs reports an invalid block'
);
{
    my @blocks = map { Net::Netmask->new2($_) }
      qw(::/128 192.0.2.0/25 ::/0 192.0.2.0/24 0.0.0.0/0 192.0.2.0/24 ::1/128);
    my @sorted = sort_network_blocks(@blocks);
    is(
        [ map { refaddr($_) } @sorted ],
        [ map { refaddr($_) } @blocks[4, 3, 5, 1, 2, 0, 6] ],
        'sort by family, base and prefix length, preserving equal blocks in input order'
    );
    is( scalar sort_network_blocks(@blocks), scalar @blocks, 'scalar sort returns block count' );
    is( [ sort_network_blocks() ], [], 'empty input returns an empty list' );
    like(
        dies { my @out = sort_network_blocks($garbage) },
        qr/\ACannot call sort_network_blocks with invalid ranges/,
        'sort rejects a single invalid block even without comparisons'
    );
    like(
        dies { my $count = sort_network_blocks( @blocks, $garbage ) },
        qr/\ACannot call sort_network_blocks with invalid ranges/,
        'scalar sort validates the entire list'
    );
}
like(
    dies { cidrs2contiglists( Net::Netmask->new2('10.0.0.0/8'), $garbage ) },
    qr/\ACannot call cidrs2contiglists with invalid ranges/,
    "cidrs2contiglists refuses an erroring netblock"
);
ok( dies { $garbage->cidrs2inverse() }, "'garbage'->cidrs2inverse() dies properly" );

{
    my $v4 = Net::Netmask->new2('192.0.2.0/24');
    my $v6 = Net::Netmask->new2('::/120');
    for my $pair ( [ $v4, $v6 ], [ $v6, $v4 ] ) {
        my ( $outer, $excluded ) = @$pair;
        like(
            dies { $outer->cidrs2inverse($excluded) },
            qr/\ACannot call cidrs2inverse with mixed protocol arguments/,
            "cidrs2inverse rejects excluding $excluded from $outer"
        );
        is(
            [ map { $_->desc } $outer->cidrs2inverse() ],
            [ $outer->desc ],
            "cidrs2inverse preserves $outer with no exclusions"
        );
    }
}

# Unparseable arguments to sameblock() and cmpblocks()
my @badblocks = (
    [ Net::Netmask->new2('::/0'),      'garbage' ],
    [ Net::Netmask->new2('0.0.0.0/0'), 'garbage' ],
);
for my $bad (@badblocks) {
    my ( $left, $right ) = @$bad;
    ok( dies { $left->sameblock($right) }, "$left->sameblock($right) properly dies" );
    ok( dies { $left->cmpblocks($right) }, "$left->cmpblocks($right) properly dies" );
}

# Make newlines visible in test names (raw newlines break TAP output)
sub _vis { my $s = join ' ', @_; $s =~ s/\n/\\n/g; return $s }

# Trailing newlines, trailing dots, partial matches and ignored masks.
# Each entry is the argument list for new()/new2()/safe_new()
my @badinputs = (
    ["1.2.3.4\n"],
    ["1.2.3.4."],
    ["10.0.0.0/8\n"],
    ["10.0.0.0/255.0.0.0\n"],
    ["10.0.0.0:255.0.0.0\n"],
    ["10.0.0.0#0.255.255.255\n"],
    [ "10.0.0.0\n", '255.0.0.0' ],
    [ '10.0.0.0',   "255.0.0.0\n" ],
    [ '1.2.3.0',    "0xffffff00\n" ],
    [ '1.2.3.4',    'zzz0x1' ],
    [ '1.2.3.4',    '0x0zzz' ],
    [ '192.0.2.0/24',              '255.255.255.128' ],
    [ '192.0.2.0/24',              '255.255.255.0' ],
    [ '192.0.2.0/255.255.255.0',   '0xffffff80' ],
    [ '192.0.2.0:255.255.255.0',   '0xffffff80' ],
    [ '192.0.2.0#0.0.0.255',       '0xffffff80' ],
    [ '192.0.2.0 - 192.0.2.255',   '0xffffff80' ],
    [ 'default', '255.0.0.0' ],
    [ 'any', '255.0.0.0' ],
    [ '10/8', '255.255.0.0', shortnet => 1 ],
    [ '10', '0', shortnet => 1 ],
    [ '192.0.2.0', '0' ],
    ["1.2.3.0\n-\n1.2.3.255"],
    ["1.2.3.0 - 1.2.3.255\n"],
    [ "10\n",   shortnet => 1 ],
    [ "10.1\n", shortnet => 1 ],
    [ "10.1.2\n", shortnet => 1 ],
    [ "10/8\n", shortnet => 1 ],
    ["2001:db8::1\n"],
    ["2001:db8::/32\n"],
    ["::ffff:1.2.3.4\n"],
);
for my $bad (@badinputs) {
    my $name   = _vis(@$bad);
    my $result = Net::Netmask->new(@$bad);
    is( $result->{ERROR}, D(), "$name is properly invalid with new()" );
    $result = Net::Netmask->new2(@$bad);
    is( $result, U(), "$name is properly invalid with new2()" );
    $result = Net::Netmask->safe_new(@$bad);
    is( $result, U(), "$name is properly invalid with safe_new()" );
}

# Sanity check: the newline-free forms still parse
my @goodinputs = (
    [ ['1.2.3.0 - 1.2.3.255'],       '1.2.3.0/24' ],
    [ ['1.2.3.0-1.2.3.255'],         '1.2.3.0/24' ],
    [ [ '1.2.3.0', '0xffffff00' ],   '1.2.3.0/24' ],
    [ [ '10.0.0.0', '255.0.0.0' ],   '10.0.0.0/8' ],
    [ [ '192.0.2.0', '0.0.0.0' ],    '0.0.0.0/0' ],
    [ [ '192.0.2.0', '0x0' ],        '0.0.0.0/0' ],
    [ [ '192.0.2.0/24', '' ],        '192.0.2.0/24' ],
    [ ['10.0.0.0#0.255.255.255'],    '10.0.0.0/8' ],
    [ [ '10/8', shortnet => 1 ],     '10.0.0.0/8' ],
    [ ['2001:db8::/32'],             '2001:db8::/32' ],
);
for my $good (@goodinputs) {
    my ( $args, $expected ) = @$good;
    my $result = Net::Netmask->new2(@$args);
    is( "$result", $expected, _vis(@$args) . " parses as $expected" );
}

is( Net::Netmask::quad2int("1.2.3.4\n"), U(), 'quad2int rejects trailing newline' );
is( Net::Netmask::quad2int("1.2.3.4."), U(), 'quad2int rejects trailing dot' );
is( Net::Netmask::ipv6ascii2int("2001:db8::1\n"),
    U(), 'ipv6ascii2int rejects trailing newline' );
is( Net::Netmask::ipv6NonCompacted("20010db8000000000000000000000001\n"),
    U(), 'ipv6NonCompacted rejects trailing newline on hex-string form' );

ok( dies { Net::Netmask->new('garbage')->storeNetblock() },
    "ensure we can't store erroring netblocks");

{
    my $table = {};
    Net::Netmask->new2('0.0.0.0/0')->storeNetblock($table);
    like(
        dies { Net::Netmask->new('garbage')->checkNetblock($table) },
        qr/\ACannot check a Netmask object with errors/,
        "ensure we can't check erroring netblocks"
    );
    like(
        dies { findOuterNetblock( Net::Netmask->new('garbage'), $table ) },
        qr/\ACannot call findOuterNetblock with an invalid block/,
        "findOuterNetblock refuses an erroring netblock"
    );
}

done_testing;
