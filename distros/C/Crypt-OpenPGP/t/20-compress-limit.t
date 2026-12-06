use strict;
use Test::More tests => 31;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Compressed;
use Crypt::OpenPGP::Message;
use Crypt::OpenPGP::PacketFactory;

## 4 MiB of zeros compresses to a few KiB.
my $big = "\0" x (4 * 1024 * 1024);

for my $cid (sort { $a <=> $b } keys %Crypt::OpenPGP::Compressed::ALG) {
    my $cdata = Crypt::OpenPGP::Compressed->new( Data => $big, Alg => $cid );
    isa_ok $cdata, 'Crypt::OpenPGP::Compressed';
    ok length($cdata->{data}) < 64 * 1024, 'data compresses well';

    my $out = $cdata->decompress;
    is length($out), length($big), 'default limit allows 4 MiB';

    $out = $cdata->decompress( MaxSize => 1024 * 1024 );
    ok !defined $out, 'MaxSize below output size fails';
    like $cdata->errstr, qr/exceeds 1048576 bytes/, 'error names the limit';

    {
        local $Crypt::OpenPGP::Compressed::MAX_SIZE = 1024 * 1024;
        ok !defined $cdata->decompress, 'package variable limit fails';
    }

    $out = $cdata->decompress( MaxSize => 0 );
    is length($out), length($big), 'MaxSize 0 disables the limit';

    ## A truncated stream never reaches Z_STREAM_END; decompress must
    ## stop once inflate makes no progress rather than loop forever,
    ## and must return an error rather than partial data.
    my $trunc = Crypt::OpenPGP::Compressed->new( Data => $big, Alg => $cid );
    substr $trunc->{data}, -100, 100, '';
    $out = eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 10;
        my $o = $trunc->decompress( MaxSize => 0 );
        alarm 0;
        $o;
    };
    is $@, '', 'truncated stream terminates';
    ok !defined $out, 'truncated stream returns error';
    like $trunc->errstr, qr/truncated/, 'error mentions truncation';
}

## The size limit does not help against a compressed packet that holds a
## very large number of very small packets: each takes far more time and
## memory to read than it is long. The number of packets in a message is
## limited as well.
{
    my $marker  = "\xca\x03PGP";       ## a marker packet
    my $unknown = "\xfc\x01x";         ## a packet of an unknown type
    my $max     = $Crypt::OpenPGP::Message::MAX_PACKETS;
    ok $max, 'there is a default limit on the number of packets';

    my $msg = Crypt::OpenPGP::Message->new( Data => $marker x $max );
    isa_ok $msg, 'Crypt::OpenPGP::Message';
    is scalar( $msg->pieces ), $max, 'a message at the limit is read';

    $msg = Crypt::OpenPGP::Message->new( Data => $marker x ( $max + 1 ) );
    ok !$msg, 'a message over the limit is refused';
    like( Crypt::OpenPGP::Message->errstr, qr/more than $max packets/,
          'error names the limit' );

    ## Packets of unknown types are skipped, but they count.
    $msg = Crypt::OpenPGP::Message->new(
               Data => $marker . $unknown x $max );
    ok !$msg, 'skipped packets count towards the limit';

    {
        local $Crypt::OpenPGP::Message::MAX_PACKETS = 5;
        ok( Crypt::OpenPGP::Message->new( Data => $marker x 5 ),
            'package variable sets the limit' );
        ok !Crypt::OpenPGP::Message->new( Data => $marker x 6 ),
            '... and a message over it is refused';
    }
    {
        local $Crypt::OpenPGP::Message::MAX_PACKETS = 0;
        $msg = Crypt::OpenPGP::Message->new( Data => $marker x ( $max + 1 ) );
        is scalar( $msg->pieces ), $max + 1, 'a limit of 0 disables it';
    }

    ## Through handle(): a few KiB of compressed data holding a million
    ## packets is refused, and quickly.
    my $flood = Crypt::OpenPGP::Compressed->new(
        Data => $marker x 1_000_000, Alg => 'Zlib' );
    my $raw = Crypt::OpenPGP::PacketFactory->save($flood);
    my $pgp = Crypt::OpenPGP->new;
    my $res = eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 20;
        my $r = $pgp->handle( Data => $raw );
        alarm 0;
        $r;
    };
    is $@, '', 'handle returns on a compressed packet flood';
    like $pgp->errstr, qr/more than $max packets/,
        '... with an error that names the limit';
}
