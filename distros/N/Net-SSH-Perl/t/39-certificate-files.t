#!/usr/bin/perl

use strict;
use warnings;

use Crypt::Misc ();
use File::Copy qw( copy );
use File::Spec;
use File::Temp qw( tempdir );
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Auth::PublicKey;
use Net::SSH::Perl::AuthMgr;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Key;
use Net::SSH::Perl::Packet;

=head1 NAME

39-certificate-files.t - log in with a certificate file next to a key

=head1 DESCRIPTION

B<ssh-keygen -s> writes a certificate for F<id_ed25519.pub> to
F<id_ed25519-cert.pub>. Like B<ssh>, the client tries the key in
F<id_ed25519>, then that certificate, and signs with the key for both.
The I<CertificateFile> option names other certificates, which it tries
after the key file that has their key.

This makes its own keys and certificates in a temporary directory, and plays
the part of the server. With a key file, the client sends the signature in
its first request. Each time it calls I<authenticate>, as it does when the
server says no, it tries the next one.

=cut

my $SUFFIX = '-cert-v01@openssh.com';
my $DIR    = tempdir( CLEANUP => 1 );

my $ca   = Net::SSH::Perl::Key->keygen('Ed25519');
my %keys = (
    rsa     => Net::SSH::Perl::Key->keygen( 'RSA', 1024 ),
    ed25519 => Net::SSH::Perl::Key->keygen('Ed25519'),
    map { ( "ecdsa$_" => Net::SSH::Perl::Key->keygen("ECDSA$_") ) } 256, 384, 521
    );
for my $name ( sort keys %keys ) {
    my $key = $keys{$name};
    $key->write_private( file("id_$name") );
    write_public( "id_$name.pub", $key->as_blob );
    write_public( "id_$name-cert.pub", certificate($key) );
    }
write_public( 'anyone-cert.pub', certificate( $keys{ed25519}, principals => [] ) );
write_public( 'host-cert.pub', certificate( $keys{ed25519}, cert_type => 2 ) );

my @sent;
my $reads = 0;
{
    no warnings 'redefine';
    *Net::SSH::Perl::Packet::send = sub { push @sent, $_[0]->{data}->bytes; 1 };
    my $read = \&Net::SSH::Perl::Key::read_private_pem;
    *Net::SSH::Perl::Key::read_private_pem = sub { $reads++; $read->(@_) };
    }

my @tests = (
    # key file  server's list                  algorithm
    [ 'ed25519',  'ssh-ed25519',                 'ssh-ed25519'         ],
    [ 'rsa',      'rsa-sha2-256,rsa-sha2-512',   'rsa-sha2-512'        ],
    [ 'rsa',      undef,                         'ssh-rsa'             ],
    [ 'ecdsa256', 'ecdsa-sha2-nistp256',         'ecdsa-sha2-nistp256' ],
    [ 'ecdsa384', 'ecdsa-sha2-nistp384',         'ecdsa-sha2-nistp384' ],
    [ 'ecdsa521', 'ecdsa-sha2-nistp521',         'ecdsa-sha2-nistp521' ],
    );

for my $test (@tests) {
    my( $name, $list, $algorithm ) = @$test;
    subtest "id_$name, server has " . ( $list // 'no list' ) => sub {
        my @requests = log_in( { identity_files => [ file("id_$name") ] }, $list );
        is scalar @requests, 2, 'tries two things' or return;
        my( $plain, $cert ) = @requests;

        is $plain->{algorithm}, $algorithm, 'first, the plain key';
        is $plain->{blob}, blob("id_$name.pub"), 'and its public key';
        ok public_key($name)->verify( @$plain{qw( signature signed )} ),
            'with a good signature';

        is $cert->{algorithm}, "$algorithm$SUFFIX", 'then the certificate algorithm';
        is $cert->{blob}, blob("id_$name-cert.pub"), 'and the certificate';
        is $cert->{signature_type}, $algorithm, 'the signature has the plain name';
        ok public_key($name)->verify( @$cert{qw( signature signed )} ),
            'the key in the file made the signature';

        is $reads, 1, 'reads the key file once';
        };
    }

subtest 'CertificateFile' => sub {
    # anyone-cert.pub is for the key in id_ed25519
    my @expected = (
        [ 'rsa-sha2-512',           blob('id_rsa.pub') ],
        [ 'rsa-sha2-512' . $SUFFIX, blob('id_rsa-cert.pub') ],
        [ 'ssh-ed25519',            blob('id_ed25519.pub') ],
        [ 'ssh-ed25519' . $SUFFIX,  blob('id_ed25519-cert.pub') ],
        [ 'ssh-ed25519' . $SUFFIX,  blob('anyone-cert.pub') ],
        );
    my @files = ( file('id_rsa'), file('id_ed25519') );
    my %ways = (
        'certificate_files' => { identity_files => \@files,
            certificate_files => [ file('anyone-cert.pub') ] },
        'the option' => { identity_files => \@files,
            options => [ 'CertificateFile ' . file('anyone-cert.pub') ] },
        );

    for my $way ( sort keys %ways ) {
        my @requests = log_in( $ways{$way}, 'ssh-ed25519,rsa-sha2-512' );
        is_deeply [ map { [ @$_{qw( algorithm blob )} ] } @requests ], \@expected,
            "with $way, tries it only with the key it's for";
        is $reads, 2, '  and reads each key file once';
        }

    my @requests = log_in( { identity_files => [ file('id_ed25519') ],
        certificate_files => [ file('id_ed25519-cert.pub') ] }, 'ssh-ed25519' );
    is scalar @requests, 2, "doesn't try the same certificate twice";
    };

subtest 'certificates it skips' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    my $key = File::Spec->catfile( $dir, 'id_ed25519' );
    copy( file('id_ed25519'), $key ) or die "Can't copy: $!";

    my %bad = (
        'for another key' => sub { copy( file('id_rsa-cert.pub'), shift ) },
        'a host certificate' => sub { copy( file('host-cert.pub'), shift ) },
        'a plain public key' => sub { copy( file('id_ed25519.pub'), shift ) },
        'not base64' => sub { write_file( shift, "ssh-ed25519$SUFFIX !!!!\n" ) },
        'truncated' => sub {
            my( $type, $base64 ) = split ' ', read_file( file('id_ed25519-cert.pub') );
            write_file( shift, "$type " . substr( $base64, 0, 100 ) . "\n" );
            },
        'the wrong type' => sub {
            my( undef, $base64 ) = split ' ', read_file( file('id_ed25519-cert.pub') );
            write_file( shift, "ssh-rsa$SUFFIX $base64\n" );
            },
        'empty' => sub { write_file( shift, '' ) },
        );

    for my $name ( sort keys %bad ) {
        $bad{$name}->("$key-cert.pub");
        my @requests = log_in( { identity_files => [$key] }, 'ssh-ed25519' );
        is_deeply [ map { $_->{algorithm} } @requests ], ['ssh-ed25519'],
            "$name: tries only the plain key";
        }
    };

done_testing;

# Log in with these options, and return each request that the client
# sends, until it runs out of things to try
sub log_in {
    my( $options, $list ) = @_;
    @sent  = ();
    $reads = 0;

    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull,
        %$options );
    $ssh->set_protocol(2);
    $ssh->session_id('session');
    $ssh->config->set( 'user', 'someone' );
    $ssh->config->set( 'interactive', 0 );
    $ssh->{'server-sig-algs'} = $list;
    $ssh->{datafellows} = 0;

    my $mgr  = bless { ssh => $ssh }, 'Net::SSH::Perl::AuthMgr';
    my $auth = Net::SSH::Perl::Auth::PublicKey->new($ssh);
    $auth->mgr($mgr);
    for ( 1 .. 10 ) { $auth->authenticate or last }

    map { parse($_) } @sent;
    }

# Take apart a publickey request
sub parse {
    my $packet = buffer(shift);
    $packet->get_int8;                 # message type
    $packet->get_str for 1 .. 3;       # user, service, method
    my $has_signature = $packet->get_int8;

    my %request;
    $request{$_} = $packet->get_str for qw( algorithm blob );
    return \%request unless $has_signature;

    # it signs the session ID and everything before the signature
    my $signed = buffer();
    $signed->put_str('session');
    $signed->append( $packet->bytes( 0, $packet->offset ) );
    $request{signed}         = $signed->bytes;
    $request{signature}      = $packet->get_str;
    $request{signature_type} = buffer( $request{signature} )->get_str;
    \%request;
    }

# Make a certificate for a key, signed by the test CA
sub certificate {
    my( $key, %args ) = @_;
    my $plain = buffer( $key->as_blob );
    my $type  = $plain->get_str . $SUFFIX;

    my $principals = buffer();
    $principals->put_str($_) for @{ $args{principals} || ['someone'] };

    my $cert = buffer();
    $cert->put_str($type);
    $cert->put_str( 'n' x 32 );                         # nonce
    $cert->append( $plain->bytes( $plain->offset ) );    # the public key
    $cert->put_int32($_) for 0, 7;                      # serial
    $cert->put_int32( $args{cert_type} || 1 );          # user certificate
    $cert->put_str('test key');                         # key ID
    $cert->put_str( $principals->bytes );
    $cert->put_int32($_) for 0, 0;                      # valid after
    $cert->put_int32($_) for 0xffffffff, 0xffffffff;    # valid before
    $cert->put_str('') for 1 .. 3;    # critical options, extensions, reserved
    $cert->put_str( $ca->as_blob );
    $cert->put_str( $ca->sign( $cert->bytes ) );
    $cert->bytes;
    }

# The format of a .pub file
sub write_public {
    my( $name, $blob ) = @_;
    write_file( file($name), join( ' ', buffer($blob)->get_str,
        Crypt::Misc::encode_b64($blob), 'test key' ) . "\n" );
    }

sub file { File::Spec->catfile( $DIR, shift ) }

sub blob {
    my( undef, $base64 ) = split ' ', read_file( file(shift) );
    Crypt::Misc::decode_b64($base64);
    }

sub public_key {
    Net::SSH::Perl::Key->new_from_blob( blob( 'id_' . shift() . '.pub' ) );
    }

sub read_file {
    my $file = shift;
    open my $fh, '<', $file or die "Can't open $file: $!";
    local $/;
    <$fh>;
    }

sub write_file {
    my( $file, $content ) = @_;
    open my $fh, '>', $file or die "Can't write $file: $!";
    print {$fh} $content;
    close $fh or die "Can't close $file: $!";
    }

sub buffer {
    my $buffer = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $buffer->append(shift) if @_;
    $buffer;
    }
