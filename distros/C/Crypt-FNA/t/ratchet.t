use strict;
use warnings;
use Test::More;
use Digest::SHA qw(hmac_sha256 sha256);
use Crypt::FNA 0.75;

# Public test vectors calculated independently with HMAC-SHA256 and
# RFC 5869 Expand. Holding the salt constant isolates the change of angles.
my $from_a = pack('C*', 0 .. 31);
my $from_b = pack('C*', 32 .. 63);
my $alice = bless { count=>16, send_chain=>$from_a, recv_chain=>$from_b }, 'Crypt::FNA::Session';
my $bob = bless { count=>16, send_chain=>$from_b, recv_chain=>$from_a }, 'Crypt::FNA::Session';
my $message = "ciao\0\xff";
my $salt = pack('C*', 0 .. 15);

sub expected_wire {
    my ($angles,$key_hex) = @_;
    my $geometry = Crypt::FNA::Exchange::Geometry->new({
        angle=>[@$angles], r=>7, square=>4096, magic=>4, salted=>'true',
    });
    my $body = "FNM2\0" . join("\n", $geometry->encrypt_scalar($message)) . "\n";
    my $key = pack('H*',$key_hex);
    my $inner = hmac_sha256("plain\0" . sha256($body) . $message, $key);
    return $body . $inner . hmac_sha256("wire\0" . $body . $inner, $key);
}

sub rejected {
    my ($session,$wire,$pattern,$label) = @_;
    my $before = $session->{recv_chain};
    my $ok = eval { $session->open_message($wire); 1 };
    ok(!$ok && $@ =~ $pattern && $session->{recv_chain} eq $before,$label) or diag($@);
}

{
    no warnings 'redefine';
    local *Crypt::FNA::Exchange::_random_bytes = sub {
        die 'unexpected salt length' unless $_[0] == length($salt);
        return $salt;
    };
    # Both senders can seal before either receiver opens a record.
    my $a1 = $alice->seal_message($message);
    my $b1 = $bob->seal_message($message);
    my $a2 = $alice->seal_message($message);
    is($a1,expected_wire([98,72,62,45,46,299,81,123,185,336,209,216,284,233,132,355],
        '2c24a38852a643cd6e05edd4c97b72cda3f3ccd19e5a9d3aa868bb7ac1424c06'),'Alice, first geometry and tags');
    is($a2,expected_wire([46,245,203,282,79,321,77,259,189,134,338,227,48,98,236,60],
        '3fdf5039d5b0670d1a5576dbb89be0ac0bd350f471fba80211bc8adacd0ef697'),'Alice, second geometry and tags');
    is($b1,expected_wire([339,178,297,306,313,30,309,281,38,267,257,321,345,323,58,256],
        'aa2cb7137feb09e759531af71bcedc60a6f50f795825485c72047b3cf74b4a12'),'Bob, first geometry and tags');
    is(unpack('H*',$alice->{send_chain}),
        '701f16e4abe50bb18b51304f46cf40eb9455ee93262253a2905e71e931fb8bae','chain advanced exactly twice');
    isnt(substr($a1,5,-64),substr($a2,5,-64),'different coordinates for identical plaintext and salt');
    rejected($bob,$a2,qr/authentication/,'out-of-order record leaves receive state intact');
    rejected($bob,"FNM2\1".substr($a1,5),qr/authentication/,'retry byte is authenticated');
    rejected($bob,"FNM2\x08".substr($a1,5),qr/Invalid FNA record/,'out-of-range retry rejected');
    is($bob->open_message($a1),$message,'delayed first message');
    rejected($bob,$a1,qr/authentication/,'duplicate rejected without consuming next key');
    is($bob->open_message($a2),$message,'second message after rejection');
    is($alice->open_message($b1),$message,'independent reverse direction');
    is($bob->{recv_chain},$alice->{send_chain},'Bob caught up with Alice');
    is($alice->{recv_chain},$bob->{send_chain},'Alice caught up with Bob');
}
done_testing();
