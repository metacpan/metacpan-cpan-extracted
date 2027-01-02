#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Agent;
use Net::SSH::Perl::Auth::PublicKey;
use Net::SSH::Perl::AuthMgr;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Constants qw( SSH2_MSG_USERAUTH_PK_OK );
use Net::SSH::Perl::Key;
use Net::SSH::Perl::Packet;

=head1 NAME

38-agent-certificates.t - log in with a certificate from ssh-agent

=head1 DESCRIPTION

B<ssh-add> puts a certificate in the agent as well as its key, if it
finds a F<-cert.pub> file next to the key. The agent lists each one
separately. To log in with the certificate, the client sends it instead
of the public key, and the agent signs with the key in it.

This test plays the parts of the agent and the server, like
F<t/11-agent-keys.t>. It makes the certificates itself, since it needs
the private keys to sign. F<t/37-certificates.t> checks that the module
reads the ones that B<ssh-keygen> makes.

It checks that:

=over 4

=item * Both packets have the certificate, and the name of its algorithm.
For RSA, that's the strongest one the server has.

=item * The agent gets the flag for that algorithm, and the signature has
the plain name, such as C<rsa-sha2-512>.

=item * The client skips a certificate it can't use, and tries the next
key in the agent.

=back

=cut

my $SUFFIX = '-cert-v01@openssh.com';

my( @identities, @sent, @flags );
my( $last_auth, $last_ssh );    # the auth object only has a weak copy of $ssh
{
    no warnings 'redefine';
    *Net::SSH::Perl::Agent::request = \&agent_reply;
    *Net::SSH::Perl::Packet::send   = sub { push @sent, $_[0]->{data}->bytes; 1 };
    }

my $ca      = Net::SSH::Perl::Key->keygen('Ed25519');
my $rsa     = Net::SSH::Perl::Key->keygen( 'RSA', 1024 );
my $ed25519 = Net::SSH::Perl::Key->keygen('Ed25519');
my( $p256, $p384, $p521 ) = map { Net::SSH::Perl::Key->keygen("ECDSA$_") } 256, 384, 521;

my @tests = (
    # key       server's list                                        algorithm       flags
    [ $rsa,     'ssh-ed25519,ssh-rsa,rsa-sha2-256,rsa-sha2-512',     'rsa-sha2-512', 4 ],
    [ $rsa,     'ssh-ed25519,rsa-sha2-256',                          'rsa-sha2-256', 2 ],
    [ $rsa,     "rsa-sha2-256$SUFFIX,rsa-sha2-512$SUFFIX",           'rsa-sha2-512', 4 ],
    [ $rsa,     'ssh-ed25519,ssh-rsa',                               'ssh-rsa',      0 ],
    [ $rsa,     undef,                                               'ssh-rsa',      0 ],
    [ $ed25519, 'ssh-ed25519,rsa-sha2-512',                          'ssh-ed25519',  0 ],
    [ $p256,    'ecdsa-sha2-nistp256',                               'ecdsa-sha2-nistp256', 0 ],
    [ $p384,    'ecdsa-sha2-nistp384',                               'ecdsa-sha2-nistp384', 0 ],
    [ $p521,    'ecdsa-sha2-nistp521',                               'ecdsa-sha2-nistp521', 0 ],
    );

for my $test (@tests) {
    my( $key, $list, $algorithm, $flags ) = @$test;
    my $cert = certificate($key);
    my $name = join ' ', $key->ssh_name, 'certificate,',
        defined $list ? "server has $list" : 'server sends no list';

    subtest $name => sub {
        my( $query, $request ) = log_in( $list, [ $cert, $key ] );

        is $query->{algorithm}, "$algorithm$SUFFIX", 'asks about the certificate algorithm';
        is $query->{blob}, $cert, 'sends the certificate';

        ok $request, 'sends a signature' or return;
        is $request->{algorithm}, "$algorithm$SUFFIX", 'signs with the certificate algorithm';
        is $request->{blob}, $cert, 'sends the certificate again';
        is_deeply \@flags, [$flags], 'gives the agent the right flags';
        is $request->{signature_type}, $algorithm, 'the signature has the plain name';
        ok $key->verify( @$request{qw( signature signed )} ),
            'the key in the certificate made the signature';

        is( Net::SSH::Perl::Key->new_identity_from_blob($cert)->fingerprint,
            $key->fingerprint, 'the fingerprint is the same as for the key' );
        };
    }

subtest 'skips certificates it can not use' => sub {
    my $dss  = certificate( $ed25519, type => "ssh-dss$SUFFIX" );
    my $sk   = certificate( $ed25519, type => "sk-ssh-ed25519$SUFFIX" );
    my $host = certificate( $ed25519, cert_type => 2 );
    my $bad  = substr certificate($ed25519), 0, -1;
    my( $query, $request ) = log_in( 'ssh-ed25519',
        [ $dss, $ed25519 ], [ $sk, $ed25519 ], [ $host, $ed25519 ], [ $bad, $ed25519 ],
        [ $ed25519->as_blob, $ed25519 ] );

    is $query->{algorithm}, 'ssh-ed25519', 'asks about the plain key';
    is $query->{blob}, $ed25519->as_blob, 'and sends it';
    ok $request && $ed25519->verify( @$request{qw( signature signed )} ),
        'signs with it';
    };

subtest 'tries the plain key after the certificate' => sub {
    my $cert = certificate($ed25519);
    my( $first ) = log_in( 'ssh-ed25519',
        [ $cert, $ed25519 ], [ $ed25519->as_blob, $ed25519 ] );
    is $first->{blob}, $cert, 'tries the certificate first';

    # if the server refuses that, the client goes on to the next key
    @sent = ();
    $last_auth->authenticate;
    my $second = parse( $sent[0] );
    is $second->{algorithm}, 'ssh-ed25519', 'then the plain key';
    is $second->{blob}, $ed25519->as_blob, 'and sends it';
    };

done_testing;

# Make a user certificate for a key, signed by the test CA
sub certificate {
    my( $key, %args ) = @_;
    my $plain = buffer( $key->as_blob );
    my $type  = $args{type} || $plain->get_str . $SUFFIX;

    my $principals = buffer();
    $principals->put_str('someone');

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

# Log in with the keys in the agent, and return the packets that the
# client sends when the server accepts the first one that it asks about.
# Each identity is a blob and the private key that signs for it.
sub log_in {
    my $list = shift;
    @identities = @_;
    @sent = @flags = ();

    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull,
        identity_files => [] );    # not the real ones in the home directory
    $ssh->set_protocol(2);
    $ssh->session_id('session');
    $ssh->config->set( 'user', 'someone' );
    $ssh->{'server-sig-algs'} = $list;
    $ssh->{datafellows} = 0;

    my $agent = bless { version => 2 }, 'Net::SSH::Perl::Agent';
    my $mgr   = bless { ssh => $ssh, agent => $agent }, 'Net::SSH::Perl::AuthMgr';
    my $auth  = Net::SSH::Perl::Auth::PublicKey->new($ssh);
    $auth->mgr($mgr);
    $last_auth = $auth;
    $last_ssh  = $ssh;
    $auth->authenticate;
    my $query = parse( $sent[0] ) or return;

    # the server accepts the key, and repeats what the client sent
    my $reply = Net::SSH::Perl::Packet->new( $ssh,
        type => SSH2_MSG_USERAUTH_PK_OK,
        data => buffer() );
    $reply->put_str( $query->{$_} ) for qw( algorithm blob );
    $mgr->handler_for(SSH2_MSG_USERAUTH_PK_OK)->( $mgr, $reply );

    return $query, $sent[1] && parse( $sent[1] );
    }

# Take apart a publickey request
sub parse {
    my $bytes = shift;
    return unless defined $bytes;
    my $packet = buffer($bytes);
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

# The agent's side, from draft-miller-ssh-agent
sub agent_reply {
    my $request = $_[1];
    my $reply   = buffer();
    my $type    = $request->get_int8;

    if( $type == 11 ) {                # SSH_AGENTC_REQUEST_IDENTITIES
        $reply->put_int8(12);          # SSH_AGENT_IDENTITIES_ANSWER
        $reply->put_int32( scalar @identities );
        for my $identity (@identities) {
            $reply->put_str( $identity->[0] );
            $reply->put_str('comment');
            }
        return $reply;
        }

    my( $blob, $data ) = map { $request->get_str } 1 .. 2;
    my $flags = $request->get_int32;
    push @flags, $flags;
    my( $identity ) = grep { $_->[0] eq $blob } @identities;
    if( $type != 13 or !$identity ) {
        $reply->put_int8(5);           # SSH_AGENT_FAILURE
        return $reply;
        }

    $reply->put_int8(14);              # SSH_AGENT_SIGN_RESPONSE
    $reply->put_str( agent_signature( $identity->[1], $data, $flags ) );
    $reply;
    }

sub agent_signature {
    my( $key, $data, $flags ) = @_;
    my %algorithms = (
        2 => [ 'rsa-sha2-256', 'SHA256' ],    # SSH_AGENT_RSA_SHA2_256
        4 => [ 'rsa-sha2-512', 'SHA512' ],    # SSH_AGENT_RSA_SHA2_512
        );
    return $key->sign($data) unless $flags;

    my( $name, $digest ) = @{ $algorithms{$flags} };
    my $signature = buffer();
    $signature->put_str($name);
    $signature->put_str( $key->{rsa_priv}->sign_message( $data, $digest, 'v1.5' ) );
    $signature->bytes;
    }

sub buffer {
    my $buffer = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $buffer->append(shift) if @_;
    $buffer;
    }
