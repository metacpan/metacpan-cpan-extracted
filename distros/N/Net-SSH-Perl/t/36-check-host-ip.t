#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use File::Temp qw( tempdir );
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Key;

=head1 NAME

36-check-host-ip.t - check that CheckHostIP checks any host name

=head1 DESCRIPTION

With I<CheckHostIP>, which is on unless it's turned off, I<check_host_key>
also checks the host's IP address in F<known_hosts>. It adds the address
if it isn't there, and it asks before going on if the address has a
different key, which can mean that someone spoofed the name.

It did that only for a name that matches C</[a-z][A-Z]+/>, a lowercase
letter and then a capital, such as C<localHost>. It skipped most names,
such as C<localhost>. The other code that looks up the address uses
C</[a-zA-Z]+/>, any name with a letter in it.

This test uses C<localhost> and C<localHost>, which are 127.0.0.1
without a name server. For each one, F<known_hosts> already has the
host's key, and the test checks that:

=over 4

=item * When the address isn't there, I<check_host_key> adds it.

=item * When the address has a different key, I<check_host_key> asks
before it goes on.

=back

A host with no IPv4 address, such as one with only IPv6, has no address
to check, and that isn't an error. When the host is already an address,
such as C<2001:db8::a>, there's nothing else to check, so it doesn't look
it up, even though it has letters in it.

=cut

my $dir = tempdir( CLEANUP => 1 );
my $known = File::Spec->catfile( $dir, 'known_hosts' );
my( $key, $other ) = map { server_key() } 1, 2;

my @prompts;
{
    no warnings 'redefine';
    *Net::SSH::Perl::_read_yes_or_no = sub { push @prompts, $_[0]; 0 };
    }

for my $host ( qw( localhost localHost ) ) {
    subtest $host => sub {
        my $ssh = connection($host);
        write_known( "$host " . $key->dump_public );
        ok eval { $ssh->check_host_key($key); 1 }, 'the host is known' or diag $@;
        is_deeply [ hosts_in($known) ], [ $host, '127.0.0.1' ], 'the address is added';

        write_known( "$host " . $key->dump_public, '127.0.0.1 ' . $other->dump_public );
        @prompts = ();
        my $error = eval { $ssh->check_host_key($key); 1 } ? '' : $@;
        like $prompts[0] // '', qr/\AThe host key for IP address '127\.0\.0\.1' does not match that for '\Q$host\E'/,
            'it asks when the address has a different key';
        like $error, qr/\AAborted by user!/, 'it stops when the answer is no';
        };
    }

subtest 'a host with no IPv4 address' => sub {
    my $host = 'ipv6only';
    no warnings 'redefine';
    local *Net::SSH::Perl::inet_aton = sub { undef };
    local *Net::SSH::Perl::Util::Hosts::inet_aton = sub { undef };
    my $ssh = connection($host);
    write_known( "$host " . $key->dump_public );
    ok eval { $ssh->check_host_key($key); 1 }, 'the host is known' or diag $@;
    is_deeply [ hosts_in($known) ], [ $host ], 'there is no address to add';
    };

subtest 'an IPv6 address' => sub {
    my $host = '2001:db8::a';
    my @looked_up;
    no warnings 'redefine';
    my $inet_aton = \&Net::SSH::Perl::inet_aton;
    local *Net::SSH::Perl::inet_aton = sub { push @looked_up, $_[0]; $inet_aton->(@_) };
    my $ssh = connection($host);
    write_known( "$host " . $key->dump_public );
    ok eval { $ssh->check_host_key($key); 1 }, 'the host is known' or diag $@;
    is_deeply \@looked_up, [], 'it does not look up the address';
    is_deeply [ hosts_in($known) ], [ $host ], 'there is no other address to add';
    };

done_testing;

sub connection {
    my $host = shift;
    my $ssh = Net::SSH::Perl->new( $host,
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull,
        options     => [
            "UserKnownHostsFile $known",
            'GlobalKnownHostsFile ' . File::Spec->catfile( $dir, 'none' ),
            ] );
    $ssh->set_protocol(2);
    $ssh;
    }

# The server sends only the public part
sub server_key {
    my $key = Net::SSH::Perl::Key->keygen('Ed25519');
    Net::SSH::Perl::Key->new_from_blob( $key->as_blob );
    }

sub write_known {
    open my $fh, '>', $known or die "Can't write $known: $!";
    print {$fh} map { "$_\n" } @_;
    close $fh or die "Can't close $known: $!";
    }

sub hosts_in {
    my $file = shift;
    open my $fh, '<', $file or return;
    map { ( split / / )[0] } <$fh>;
    }
