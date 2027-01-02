#!/usr/bin/perl

use strict;
use warnings;

use Crypt::Misc qw( encode_b64 );
use File::Spec;
use File::Temp qw( tempdir );
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Auth::PublicKey;
use Net::SSH::Perl::AuthMgr;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Key;

=head1 NAME

10-openssh-keys.t - check private keys in the OpenSSH format

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/74>

B<ssh-keygen> now writes every type of private key in the same format,
which starts with C<BEGIN OPENSSH PRIVATE KEY>. The type of the key is
inside the base64 text. This module used to treat all of these files as
Ed25519 keys, so a default RSA key died with C<Wrong key type>, and that
stopped C<login>.

=head2 Reading the keys

These subtests make an RSA and an ECDSA key, write each one in the
OpenSSH format, and check that C<read_private_pem> returns the same key.
The test makes the files itself so that it doesn't need B<ssh-keygen>,
and so that there are no private keys in the distribution.

=head2 Logging in

These subtests check which key C<login> would use, without a server.
They replace the method that sends the key, and the one that asks for a
passphrase.

=over 4

=item * A key file that can't be read doesn't stop the next one from
being tried.

=item * An encrypted key makes it ask for the passphrase. It used to die
before that.

=item * That key also gets the server's list of signature algorithms,
the same as one that doesn't need a passphrase.

=back

=head2 Signing with an RSA key

An RSA key can sign with SHA-1, SHA-256 or SHA-512. The server sends a
list of the ones it knows, but the order doesn't mean anything. Newer
versions of OpenSSH list SHA-1 first and then refuse it, so using the
first one in the list meant that no RSA key could log in. This subtest
checks that a key from a file uses the strongest one in the list.

=cut

my $dir = tempdir CLEANUP => 1;

subtest 'RSA key' => sub {
    my $key  = Net::SSH::Perl::Key->keygen('RSA', 1024);
    my $hash = $key->{rsa_priv}->key2hash;
    my $file = openssh_file( $key, sub {
        my $buffer = shift;
        $buffer->put_mp_int( from_hex( $hash->{$_} ) ) for qw( N e d qP p q );
        } );
    check_key( $file, $key, 'Net::SSH::Perl::Key::RSA' );
    };

subtest 'ECDSA key' => sub {
    my $key  = Net::SSH::Perl::Key->keygen('ECDSA256');
    my $file = openssh_file( $key, sub {
        my $buffer = shift;
        $buffer->put_str('nistp256');
        $buffer->put_str( $key->{ecdsa}->export_key_raw('public') );
        $buffer->put_mp_int( $key->{ecdsa}->export_key_raw('private') );
        } );
    check_key( $file, $key, 'Net::SSH::Perl::Key::ECDSA256' );
    };

subtest 'RSA signature algorithm' => sub {
    my $file = path('rsa');
    Net::SSH::Perl::Key->keygen('RSA', 1024)->write_private($file);
    my @tests = (
        # server's list                          expected
        [ 'ssh-rsa,rsa-sha2-256,rsa-sha2-512', 'rsa-sha2-512' ],
        [ 'ssh-rsa,rsa-sha2-256',              'rsa-sha2-256' ],
        [ 'ssh-ed25519,ssh-rsa',               'ssh-rsa'      ],
        [ undef,                               'ssh-rsa'      ],
        );
    for my $test (@tests) {
        my($list, $expected) = @$test;
        my $key = Net::SSH::Perl::Key->read_private_pem( $file, '', undef, $list );
        is $key->ssh_name, $expected, defined $list ? "from $list" : 'with no list';
        }
    };

my $sent;
{
    no warnings 'redefine';
    *Net::SSH::Perl::Auth::PublicKey::_sign_send_pubkey = sub { $sent = $_[1]; 1 };
    *Net::SSH::Perl::Auth::PublicKey::_read_passphrase  = sub { 'secret' };
    }

subtest 'login skips a key it cannot read' => sub {
    my $bad = path('bad');
    write_file( $bad, "-----BEGIN RSA PRIVATE KEY-----\nnope\n-----END RSA PRIVATE KEY-----\n" ); # nosecret
    my $key  = Net::SSH::Perl::Key->keygen('Ed25519');
    my $good = path('good');
    $key->write_private($good);

    $sent = undef;
    eval { authenticate( interactive => 0, files => [ $bad, $good ] ) };
    is $@, '', 'authenticate lives';
    ok $sent && $sent->equal($key), 'the next key is sent';
    };

subtest 'login asks for the passphrase' => sub {
    my $key  = Net::SSH::Perl::Key->keygen('RSA', 1024);
    my $file = path('encrypted');
    $key->write_private( $file, 'secret' );

    $sent = undef;
    eval { authenticate( interactive => 1, files => [ $file ] ) };
    is $@, '', 'authenticate lives';
    ok $sent && $sent->equal($key), 'the key is sent';
    is $sent && $sent->ssh_name, 'rsa-sha2-512', 'with an algorithm the server supports';
    };

done_testing;

sub authenticate {
    my %args = @_;
    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull,
        interactive => $args{interactive} );
    $ssh->config->set( 'identity_files', $args{files} );
    $ssh->{'server-sig-algs'} = 'ssh-ed25519,ssh-rsa,rsa-sha2-256,rsa-sha2-512';

    my $auth = Net::SSH::Perl::Auth::PublicKey->new($ssh);
    $auth->mgr( bless {}, 'Net::SSH::Perl::AuthMgr' );    # has no agent
    $auth->authenticate;
    }

sub check_key {
    my($file, $key, $class) = @_;
    my $copy = eval { Net::SSH::Perl::Key->read_private_pem( $file, '' ) };
    is $@, '', 'read_private_pem lives';
    is ref $copy, $class, 'the key has the right class';
    ok $copy && $copy->equal($key), 'it is the same key';
    }

# Write an unencrypted key file. The callback adds the private fields.
sub openssh_file {
    my($key, $add_fields) = @_;

    my $private = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $private->put_int32(1234) for 1 .. 2;    # these two have to match
    $private->put_str( $key->ssh_name );
    $add_fields->($private);
    $private->put_str('comment');
    my $pad = 0;
    $private->put_int8( ++$pad ) while $private->length % 8;

    my $buffer = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $buffer->put_chars("openssh-key-v1\0");
    $buffer->put_str($_) for 'none', 'none', '';    # cipher, kdf, kdf options
    $buffer->put_int32(1);                          # number of keys
    $buffer->put_str( $key->as_blob );
    $buffer->put_str( $private->bytes );

    ( my $base64 = encode_b64( $buffer->bytes ) ) =~ s/(.{1,70})/$1\n/g;
    my $file = path( $key->ssh_name );
    write_file( $file,
        "-----BEGIN OPENSSH PRIVATE KEY-----\n$base64-----END OPENSSH PRIVATE KEY-----\n" ); # nosecret
    $file;
    }

sub from_hex {
    my $hex = shift;
    $hex = "0$hex" if length($hex) % 2;
    pack 'H*', $hex;
    }

sub path { File::Spec->catfile( $dir, shift ) }

sub write_file {
    my($file, $content) = @_;
    open my $fh, '>', $file or die "Can't write to $file: $!";
    print $fh $content;
    close $fh or die "Can't close $file: $!";
    }
