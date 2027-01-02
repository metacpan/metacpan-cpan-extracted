#!/usr/bin/perl

use strict;
use warnings;

use Crypt::PK::DH;
use File::Spec;
use File::Temp;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Constants qw( :kex :msg2 :proposal );
use Net::SSH::Perl::Kex;
use Net::SSH::Perl::Packet;

=head1 NAME

24-host-key-types.t - check the types of host keys that the module accepts

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/61>

C<HostKeyAlgorithms> can have types that C<ssh> supports but this module
doesn't, such as certificates. The module offered them to the server
anyway. If the server chose one, the module couldn't read the key, and
died with C<Can't call method "ssh_name" on an undefined value>.

Now the module offers only the types that it supports. This test looks at
what it would send to the server. As with C<ssh>, it's an error if the
setting has a type that C<ssh> doesn't know either.

The server has to send a key of the type that they agreed on. The last
part pretends to be a server that doesn't, and checks that the module
refuses the key, as C<ssh> does. There are three classes that read the
host key.

=cut

my $certificate = 'ssh-ed25519-cert-v01@openssh.com';
my $security_key = 'sk-ssh-ed25519@openssh.com';

subtest 'what the module offers' => sub {
    my @cases = (
        [ 'the default',             undef,                                     KEX_DEFAULT_PK_ALG ],
        [ 'all supported',           'ssh-rsa,ssh-ed25519',                     'ssh-rsa,ssh-ed25519' ],
        [ 'one that is off',         '+ssh-dss',                                KEX_DEFAULT_PK_ALG . ',ssh-dss' ],
        [ 'a certificate first',     "$certificate,ssh-ed25519,ssh-rsa",        'ssh-ed25519,ssh-rsa' ],
        [ 'unsupported ones around', "$security_key,rsa-sha2-512,$certificate", 'rsa-sha2-512' ],
        [ 'a wildcard',              'ssh-rsa,ecdsa*',                          'ssh-rsa,ecdsa-sha2-nistp521,ecdsa-sha2-nistp384,ecdsa-sha2-nistp256' ],
        [ 'a space at the end',      'ssh-ed25519 ',                            'ssh-ed25519' ],
        );
    for my $case (@cases) {
        my($name, $setting, $expected) = @$case;
        my($offered, $error) = offer($setting);
        is $offered, $expected, $name;
        is $error, "stopped\n", "$name, there is no error";
        }

    my($offered, $error) = offer("$certificate,$security_key");
    is $offered, undef, 'nothing is sent if none are supported';
    like $error, qr/^None of the HostKeyAlgorithms are supported: \Q$certificate,$security_key\E/,
        'the error has the setting';
    };

subtest 'types that ssh does not know' => sub {
    for my $setting ( 'typo', 'ssh-ed25519,typo', '+typo', 'typo*' ) {
        ok !eval { connection("HostKeyAlgorithms $setting"); 1 }, "$setting is an error";
        like $@, qr/^Bad key types '\Q$setting\E'/, 'the error is like the one from ssh';
        }
    for my $setting ( '-typo', '+ssh-dss', '^ssh-rsa', 'ssh-mldsa44-ed25519-cert', 'webauthn-sk-ecdsa-sha2-nistp256@openssh.com' ) {
        ok eval { connection("HostKeyAlgorithms $setting"); 1 }, "$setting is not an error" or diag $@;
        }

    my $file = File::Temp->new;
    print {$file} "Port 22\nHostKeyAlgorithms ssh-ed25519,typo\n";
    close $file or die "Can't write the config file: $!";
    my $name = $file->filename;
    ok !eval { Net::SSH::Perl->new( 'dummy', settings( user_config => $name ) ); 1 }, 'it is an error in a config file';
    like $@, qr/^\Q$name\E line 2: Bad key types 'ssh-ed25519,typo'/, 'the error has the file and line';
    };

for my $class ( qw( C25519 DH14SHA256 DHGEXSHA256 ) ) {
    subtest "$class, the server's key" => sub {
        my @wrong = (
            [ 'ssh-ed25519',  $certificate,          $certificate ],
            [ 'ssh-ed25519',  'ecdsa-sha2-nistp256', 'ecdsa-sha2-nistp256' ],
            [ 'rsa-sha2-512', 'ssh-ed25519',         'ssh-ed25519' ],
            [ 'ssh-ed25519',  "bad\e[2Jtype\n",      'bad?[2Jtype?' ],
            );
        for my $wrong (@wrong) {
            my($agreed, $sent, $shown) = @$wrong;
            ( my $expected = $agreed ) =~ s/^rsa-sha2-512$/ssh-rsa/;
            like exchange( $class, $agreed, $sent ),
                qr/^key type does not match: expected \Q$expected\E, but the server sent \Q$shown\E at /,
                "the algorithm is $agreed and the key is $shown";
            }
        # This gets past the type, but the rest of the key isn't real
        unlike exchange( $class, $_, 'ssh-rsa' ), qr/key type|ssh_name/, "an RSA key is right for $_"
            for qw( ssh-rsa rsa-sha2-256 rsa-sha2-512 );
        };
    }

done_testing;

sub settings {
    return (
        _test       => 1,
        protocol    => 2,
        privileged  => 0,
        user_config => File::Spec->devnull,
        @_ );
    }

sub connection {
    my $ssh = Net::SSH::Perl->new( 'dummy', settings( options => [ @_ ] ) );
    $ssh->set_protocol(2);
    $ssh->{datafellows} = 0;
    $ssh;
    }

# Stop when the module has the lists ready to send
sub offer {
    my($setting) = @_;
    my $offered;
    no warnings 'redefine';
    local *Net::SSH::Perl::Kex::kexinit = sub {
        $offered = $_[1][PROPOSAL_SERVER_HOST_KEY_ALGS];
        die "stopped\n";
        };
    my $ssh = connection( defined $setting ? "HostKeyAlgorithms $setting" : () );
    eval { Net::SSH::Perl::Kex->new($ssh)->exchange };
    ( $offered, $@ );
    }

# Do the key exchange with a server that sends this type of host key
sub exchange {
    my($class, $agreed, $type) = @_;
    $class = "Net::SSH::Perl::Kex::$class";
    eval "use $class; 1" or die $@;

    no warnings 'redefine';
    local *Net::SSH::Perl::Packet::send = sub { 1 };
    local *Net::SSH::Perl::Packet::read_expect = sub {
        my $expected = pop;
        my $reply = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
        # The other classes use the same number for the host key
        if( $class =~ /DHGEX/ and $expected == SSH2_MSG_KEX_DH_GEX_GROUP ) {
            my $group = Crypt::PK::DH->new->generate_key('ike2048')->params2hash;
            $reply->put_mp_int( pack 'H*', $group->{$_} ) for qw( p g );
            }
        else {
            my $key = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
            $key->put_str($_) for $type, 'the rest of the key';
            $reply->put_str( $key->bytes );
            }
        $reply;
        };
    my $ssh = connection();
    my $kex = $class->new($ssh);
    $kex->{hostkeyalg} = $agreed;
    eval { $kex->exchange };
    $@;
    }
