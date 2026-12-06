use strict;
use warnings;
use Test::More tests => 10;

use Crypt::OpenPGP::CFB;

## Crypt::OpenPGP::CFB processes a stream across any number of calls,
## buffering the keystream bytes a call does not use so the next call can
## pick up where it left off. It once stored that buffer with
##
##     my $out = $c->{unused} || '';
##
## which is wrong when exactly one keystream byte is left over and that
## byte is "0" (0x30): Perl treats the string "0" as false, so the byte
## was dropped and the next call regenerated the keystream one step out of
## alignment, corrupting everything from that point on. A message whose
## plaintext length leaves a single byte unused at a chunk boundary -- for
## a block size of 8, a length that is 5 more than a multiple of 8 -- was
## encrypted into ciphertext that no implementation could decrypt, for
## about one session key in 256. This exercises the boundary directly.

## A stand-in cipher that returns a fixed sequence of keystream blocks, so
## the boundary byte can be set to 0x30 and the following block made to
## differ from it. It ignores the feedback value it is passed; only the
## order of the blocks matters here.
{
    package Mock::Cipher;
    sub new {
        my($class, @blocks) = @_;
        bless { blocks => [ @blocks ], n => 0 }, $class;
    }
    sub blocksize { 8 }
    sub encrypt   { $_[0]->{blocks}[ $_[0]->{n}++ ] }
}

## Block 0 ends in 0x30; block 1 begins with a different byte. With the
## bug, encrypting across the one-byte boundary uses block 1's first byte
## where it should use block 0's last byte.
my $b0 = "\x01\x02\x03\x04\x05\x06\x07" . chr(0x30);
my $b1 = "\xaa" x 8;
my $b2 = "\xbb" x 8;
my $iv = "\x00" x 8;

my $new = sub { Crypt::OpenPGP::CFB->new( Mock::Cipher->new($b0, $b1, $b2), $iv ) };

## $a (7 bytes) consumes all but the last byte of block 0, leaving that
## 0x30 byte buffered; $b continues across the boundary.
my $a = "ABCDEFG";
my $b = "HIJKL";

## Encrypting the whole thing at once must equal encrypting it in two
## pieces split at the boundary: the buffered byte has to survive.
my $whole = $new->()->encrypt( $a . $b );
my $c = $new->();
my $split = $c->encrypt($a) . $c->encrypt($b);
is $split, $whole, 'encrypt: a one-byte keystream remainder of 0x30 is not dropped';
is length($whole), length($a) + length($b), 'encrypt: length is preserved';

## The same for decrypt, which shares the buffering logic.
my $dwhole = $new->()->decrypt( $a . $b );
my $d = $new->();
my $dsplit = $d->decrypt($a) . $d->decrypt($b);
is $dsplit, $dwhole, 'decrypt: a one-byte keystream remainder of 0x30 is not dropped';

## And a round trip across the boundary recovers the plaintext.
my $enc = $new->();
my $ct  = $enc->encrypt($a) . $enc->encrypt($b);
my $dec = $new->();
is $dec->decrypt($ct), $a . $b, 'round trip across a 0x30 boundary';

## The buffered byte is used, not regenerated: the first byte of $b is
## XORed with block 0's last byte (0x30), not block 1's first byte (0xaa).
is substr($split, length($a), 1), chr(ord('H') ^ 0x30),
    'the buffered 0x30 keystream byte encrypts the next byte';
isnt substr($split, length($a), 1), chr(ord('H') ^ 0xaa),
    'the next keystream block is not used in its place';

## A remainder that is not 0x30 always worked; confirm it still does.
{
    my $g0 = "\x01\x02\x03\x04\x05\x06\x07\x41";    # ends in 'A', truthy
    my $m  = sub { Crypt::OpenPGP::CFB->new( Mock::Cipher->new($g0, $b1, $b2), $iv ) };
    my $w  = $m->()->encrypt( $a . $b );
    my $cc = $m->();
    is $cc->encrypt($a) . $cc->encrypt($b), $w, 'a non-0x30 remainder is preserved too';
}

## No remainder at the boundary (a full block consumed) is the common
## case and must be unaffected.
{
    my $full = "ABCDEFGH";                          # exactly one block
    my $w = $new->()->encrypt( $full . $b );
    my $cc = $new->();
    is $cc->encrypt($full) . $cc->encrypt($b), $w, 'a flush block boundary is preserved';
}

## sync() clears the buffer to an empty string; that must still read as
## "no remainder", not be mistaken for data.
{
    my $c = $new->();
    $c->encrypt($a);
    $c->sync;
    is $c->{unused}, '', 'sync clears the keystream remainder';
    my $after = $c->encrypt($b);
    is length($after), length($b), 'encrypt after sync still produces output';
}
