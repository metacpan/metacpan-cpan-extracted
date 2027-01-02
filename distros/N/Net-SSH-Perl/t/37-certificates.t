#!/usr/bin/perl

use strict;
use warnings;

use Crypt::Misc qw( decode_b64 );
use File::Spec;
use Test::More;

use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Key;

=head1 NAME

37-certificates.t - read OpenSSH user certificates

=head1 DESCRIPTION

The files in F<t/certs> come from B<ssh-keygen>, so this checks the
module against what OpenSSH makes, and not only against what the module
thinks a certificate looks like. A test certificate authority signed
each F<id_*.pub> to make F<id_*-cert.pub>, like this:

    ssh-keygen -s ca -I 'rsa user' -n someone,other -z 42 \
        -V 20260101000000Z:20360101000000Z id_rsa.pub

It also made F<anyone-cert.pub>, which has no principals and is always
valid, and F<host-cert.pub>, which is a host certificate. You can't log
in with a host certificate.

The fingerprints are from C<ssh-keygen -lf>. It gives a certificate the
fingerprint of the key in it.

=cut

my $SUFFIX = '-cert-v01@openssh.com';

my %fingerprints = (
    ed25519  => 'SHA256:BB3avZ7X3MfG5ewTNjdip5Kyr1qUmHP+/wE2xp695nA',
    rsa      => 'SHA256:oItip1vyt4iGBkgkqlwdsj4vWTu6qRCytqJEw/lZV7s',
    ecdsa256 => 'SHA256:tlFEKpUxU4SsBYwdbhkcvhyUKX1BlfotI1CL+OIaWOM',
    ecdsa384 => 'SHA256:A/jEPo5c52Hb56hWOoa76HvjyOYObZQ4lSQRoXTX114',
    ecdsa521 => 'SHA256:Dsucixw9OLL7ZQ49Q1Oo6RZzAvg28ISrkdx2ZFuLlXA',
    );

my %types = (
    ed25519  => 'ssh-ed25519',
    rsa      => 'ssh-rsa',
    ecdsa256 => 'ecdsa-sha2-nistp256',
    ecdsa384 => 'ecdsa-sha2-nistp384',
    ecdsa521 => 'ecdsa-sha2-nistp521',
    );

my $valid_after  = 1767225600;    # 2026-01-01T00:00:00Z
my $valid_before = 2082758400;    # 2036-01-01T00:00:00Z

for my $name ( sort keys %types ) {
    subtest $name => sub {
        my( $type, $blob ) = read_pub("id_$name-cert.pub");
        my( undef, $plain_blob ) = read_pub("id_$name.pub");
        is $type, "$types{$name}$SUFFIX", 'the file has the type of certificate';

        my $cert = Net::SSH::Perl::Key->new_identity_from_blob($blob);
        isa_ok $cert, 'Net::SSH::Perl::Key::Certificate' or return;
        is $cert->ssh_name, $type, 'ssh_name';
        is $cert->as_blob, $blob, 'as_blob is the whole certificate';
        is $cert->dump_public, join( ' ', $type, encode($blob) ), 'dump_public';

        is $cert->key_id, "$name user", 'key_id';
        is_deeply [ $cert->principals ], [qw( someone other )], 'principals';
        is $cert->serial, 42, 'serial';
        is $cert->cert_type, 1, 'a user certificate';
        is $cert->valid_after, $valid_after, 'valid_after';
        is $cert->valid_before, $valid_before, 'valid_before';
        ok !$cert->is_valid( $valid_after - 1 ), 'not valid before valid_after';
        ok $cert->is_valid($valid_after), 'valid at valid_after';
        ok !$cert->is_valid($valid_before), 'not valid at valid_before';

        my $plain = Net::SSH::Perl::Key->new_from_blob($plain_blob);
        ok $cert->key->equal($plain), 'has the key from the .pub file';
        is $cert->key->as_blob, $plain_blob, 'and the same blob';
        # ssh-keygen leaves off the base64 padding
        ( my $fingerprint = $cert->fingerprint ) =~ s/=+\z//s;
        is $fingerprint, $fingerprints{$name}, 'the fingerprint matches ssh-keygen';
        is $cert->fingerprint, $plain->fingerprint, 'and the plain key';
        is $cert->size, eval { $plain->size }, 'the size of the key';

        ok $cert->equal( Net::SSH::Perl::Key->new_identity_from_blob($blob) ),
            'equals another copy of itself';
        ok !$cert->equal($plain), "doesn't equal the plain key";

        is( Net::SSH::Perl::Key->new_from_blob($blob), undef,
            "new_from_blob, which host keys use, doesn't know certificates" );
        };
    }

subtest 'RSA signature algorithms' => sub {
    my( undef, $blob ) = read_pub('id_rsa-cert.pub');
    my @tests = (
        # server-sig-algs                                     expected
        [ undef,                                               'ssh-rsa'      ],
        [ 'ssh-ed25519,ssh-rsa',                               'ssh-rsa'      ],
        [ 'ssh-rsa,rsa-sha2-256',                              'rsa-sha2-256' ],
        [ 'rsa-sha2-256,rsa-sha2-512',                         'rsa-sha2-512' ],
        [ "rsa-sha2-256$SUFFIX",                               'rsa-sha2-256' ],
        [ "ssh-rsa$SUFFIX,rsa-sha2-256$SUFFIX,rsa-sha2-512$SUFFIX", 'rsa-sha2-512' ],
        );
    for my $test (@tests) {
        my( $list, $expected ) = @$test;
        my $cert = Net::SSH::Perl::Key->new_identity_from_blob( $blob, undef, $list );
        is $cert->ssh_name, "$expected$SUFFIX", 'server has ' . ( $list // 'no list' );
        is $cert->key->ssh_name, $expected, '  and the key signs with that';
        is substr( $cert->as_blob, 4, 28 ), "ssh-rsa$SUFFIX", "  and the blob's type doesn't change";
        }
    };

subtest 'no principals, and always valid' => sub {
    my( undef, $blob ) = read_pub('anyone-cert.pub');
    my $cert = Net::SSH::Perl::Key->new_identity_from_blob($blob);
    isa_ok $cert, 'Net::SSH::Perl::Key::Certificate' or return;
    is_deeply [ $cert->principals ], [], 'no principals';
    is $cert->valid_after, 0, 'valid_after';
    ok $cert->valid_before >= 2**64 - 2**12, 'valid_before is the largest uint64';
    ok $cert->is_valid, 'valid now';
    ok $cert->is_valid(2**40), 'and much later';
    };

subtest 'a host certificate' => sub {
    my( undef, $blob ) = read_pub('host-cert.pub');
    is( Net::SSH::Perl::Key->new_identity_from_blob($blob), undef,
        "can't log in with it" );
    my $cert = Net::SSH::Perl::Key->new( 'Certificate', $blob );
    is $cert->cert_type, 2, 'but the class can read it';
    is_deeply [ $cert->principals ], ['host.example.com'], 'principals';
    };

subtest 'certificates that it skips' => sub {
    my( undef, $blob ) = read_pub('id_ed25519-cert.pub');
    my $rest = substr $blob, 4 + unpack 'N', $blob;

    for my $type ( "ssh-dss$SUFFIX", "sk-ssh-ed25519\@openssh.com$SUFFIX", $SUFFIX ) {
        is( Net::SSH::Perl::Key->new_identity_from_blob( pack( 'N/a', $type ) . $rest ),
            undef, "type $type" );
        }

    is( Net::SSH::Perl::Key->new_identity_from_blob( substr $blob, 0, -1 ),
        undef, 'a truncated certificate' );
    is( Net::SSH::Perl::Key->new_identity_from_blob( substr $blob, 0, 50 ),
        undef, 'a very truncated certificate' );
    is( Net::SSH::Perl::Key->new_identity_from_blob( $blob . "\0" ),
        undef, 'extra data after the certificate' );
    };

done_testing;

sub read_pub {
    my $file = File::Spec->catfile( 't', 'certs', shift );
    open my $fh, '<', $file or die "Can't open $file: $!";
    my( $type, $base64 ) = split ' ', scalar <$fh>;
    return $type, decode_b64($base64);
    }

sub encode { Crypt::Misc::encode_b64(shift) }
