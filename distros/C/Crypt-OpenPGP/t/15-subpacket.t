use strict;
use warnings;

use Test::More;

use Crypt::OpenPGP::Buffer;
use Crypt::OpenPGP::Signature::SubPacket;

subtest 'SubPacket 100 (unknown)' => sub {
    my $type    = 100;
    my $payload = "\x00\xffunknown\x00subpacket";

    ok !exists $Crypt::OpenPGP::Signature::SubPacket::SUBPACKET_TYPES{$type},
        'test type is not registered';

    test( $type, $payload, $payload );
};

subtest 'SubPacket 29 (Reason for revocation)' => sub {
    # 1-byte code followed by human-readable reason.
    # https://datatracker.ietf.org/doc/html/rfc9580#reason-for-revocation
    my $code    = 2;
    my $reason  = 'Key material has been compromised';
    my $type    = 29;
    my $payload = pack( 'C', $code ) . $reason;

    test( $type, $payload, { code => $code, reason => $reason } );
};

sub test {
    my ( $type, $payload, $expected ) = @_;

    # Test both values of the critical bit.
    for my $critical (0, 0x80) {
        subtest "critical $critical" => sub {
            my $tag  = $type | $critical;
            my $wire = pack( 'C', $tag ) . $payload;

            my $buf = Crypt::OpenPGP::Buffer->new_with_init($wire);
            my $sp  = Crypt::OpenPGP::Signature::SubPacket->parse($buf);

            is $sp->{type}, $type, 'parse retains the type';
            is $sp->{critical}, $critical, 'parse retains the critical bit';
            is_deeply $sp->{data}, $expected, 'parse retains the expected payload';
            is $sp->save, $wire, 'save reproduces the original bytes';
        };
    }
}

## RFC 9580, section 5.2.3.7: a subpacket the signer marked critical and
## the verifier does not understand makes the signature invalid. The
## unhashed area is not signed, so a subpacket there is not held against
## the signer, as in GnuPG.
{
    use Crypt::OpenPGP;
    use Crypt::OpenPGP::Constants qw( DEFAULT_DIGEST );
    use Crypt::OpenPGP::Digest;
    use Crypt::OpenPGP::KeyRing;
    use Crypt::OpenPGP::PacketFactory;
    use Crypt::OpenPGP::Plaintext;
    use Crypt::OpenPGP::Signature;
    use Crypt::OpenPGP::UserID;
    use File::Spec;

    our $SAMPLES;
    unshift @INC, 't/';
    require 'test-common.pl';

    my $pass = 'foobar';
    my $uid  = 'Foo Bar <foo@bar.com>';
    my $text = "hello world\n";
    my $sample = sub { File::Spec->catfile( $SAMPLES, 'gpg', $_[0] ) };

    my $pubring = Crypt::OpenPGP::KeyRing->new( Filename => $sample->('ring.pub') );
    $pubring->read;
    my $secring = Crypt::OpenPGP::KeyRing->new( Filename => $sample->('ring.sec') );
    $secring->read;
    my($pub_kb) = $pubring->blocks;
    my($sec_kb) = $secring->blocks;
    my $primary = $sec_kb->key;
    $primary->unlock($pass) if $primary->is_protected;
    my $signer = $sec_kb->signing_key;
    $signer->unlock($pass) if $signer->is_protected;

    sub subpacket {
        my( $type, $data, $critical ) = @_;
        my $sp = Crypt::OpenPGP::Signature::SubPacket->new;
        $sp->{type}     = $type;
        $sp->{data}     = $data;
        $sp->{critical} = 0x80 if $critical;
        $sp;
    }

    ## A v4 signature as Crypt::OpenPGP::Signature->new makes one, with
    ## extra subpackets in the hashed or unhashed area.
    sub make_sig {
        my %arg = @_;
        my $cert = $arg{Key};
        my $sig  = Crypt::OpenPGP::Signature->new;
        $sig->{version}  = 4;
        $sig->{type}     = $arg{Type} || 0x00;
        $sig->{hash_alg} = DEFAULT_DIGEST;
        $sig->{pk_alg}   = $cert->key->alg_id;
        push @{ $sig->{subpackets_hashed} },
            subpacket( 2, time ), @{ $arg{Hashed} || [] };
        push @{ $sig->{subpackets_unhashed} },
            subpacket( 16, $cert->key_id ), @{ $arg{Unhashed} || [] };
        my $hash = $sig->hash_data( ref $arg{Data} eq 'ARRAY'
                                        ? @{ $arg{Data} } : $arg{Data} );
        $sig->{chk} = substr $hash, 0, 2;
        my $sd = $cert->key->sign( $hash,
                     Crypt::OpenPGP::Digest->alg( $sig->{hash_alg} ) );
        $sig->{$_} = $sd->{$_} for $cert->key->sig_props;
        $sig;
    }

    my $unknown = 100;
    my @cases = (
        [ 'no extra subpacket',              {},                                           1 ],
        [ 'unknown, hashed, not critical',   { Hashed   => [ subpacket( $unknown, 'x' ) ] },    1 ],
        [ 'unknown, hashed, critical',       { Hashed   => [ subpacket( $unknown, 'x', 1 ) ] }, 0 ],
        [ 'unknown, unhashed, critical',     { Unhashed => [ subpacket( $unknown, 'x', 1 ) ] }, 1 ],
        [ 'known (policy URL), hashed, critical',
                                             { Hashed   => [ subpacket( 26, 'https://example.com/', 1 ) ] }, 1 ],
    );

    subtest 'document signature' => sub {
        my $pgp = Crypt::OpenPGP->new( PubRing => $pubring );
        my $pt  = Crypt::OpenPGP::Plaintext->new( Data => $text );
        for my $case (@cases) {
            my( $name, $extra, $valid ) = @$case;
            my $sig = make_sig( Key => $signer, Data => $pt, %$extra );
            my $raw = Crypt::OpenPGP::PacketFactory->save( $sig, $pt );

            ## The flag survives a round trip through the wire format.
            my($parsed) = Crypt::OpenPGP::Message->new( Data => $raw )->pieces;
            is scalar( () = $parsed->unknown_critical_subpackets ), $valid ? 0 : 1,
                "$name: unknown_critical_subpackets after parse";

            my $result = $pgp->verify( Signature => $raw );
            if ($valid) {
                is $result, $uid, "$name: verifies";
            }
            else {
                ok !$result, "$name: does not verify";
                like $pgp->errstr, qr/unknown critical subpacket.* $unknown/,
                    "$name: error names the critical subpacket";
            }
        }
    };

    subtest 'user ID certification' => sub {
        my @packets = @{ $pub_kb->{order} };
        my $new_uid = Crypt::OpenPGP::UserID->new(
                          Identity => 'New <new@example.com>' );
        is scalar( () = $pub_kb->valid_uids ), 1, 'the key block has one user ID';
        for my $case (@cases) {
            my( $name, $extra, $valid ) = @$case;
            my $cert = make_sig( Key => $primary, Type => 0x13,
                                 Data => [ $pub_kb->key, $new_uid ], %$extra );
            my $ring = Crypt::OpenPGP::KeyRing->new(
                Data => Crypt::OpenPGP::PacketFactory->save(
                    ( grep { ref($_) ne 'Crypt::OpenPGP::Trust' } @packets ),
                    $new_uid, $cert ) );
            $ring->read;
            my($kb) = $ring->blocks;
            is scalar( () = $kb->valid_uids ), $valid ? 2 : 1,
                "$name: certified user IDs";
        }
    };
}

done_testing;
