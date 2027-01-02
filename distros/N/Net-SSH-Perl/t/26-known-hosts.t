#!/usr/bin/perl

use strict;
use warnings;

use Test::More;

use Crypt::Misc qw( encode_b64 );
use File::Temp;

use Net::SSH::Perl::Constants qw( :hosts );
use Net::SSH::Perl::Key;
use Net::SSH::Perl::Util qw( :hosts );

=head1 NAME

26-known-hosts.t - check that odd lines in known_hosts don't matter

=head1 DESCRIPTION

A F<known_hosts> file can have lines that don't have a key we can use.
There are blank lines, comments, damaged lines, and types of keys that
this module doesn't support. C<ssh> skips all of those and doesn't say
anything.

The module tried to get a key out of each line. A blank line or a comment
gave warnings. A type that it didn't know gave it an undefined key, and
then it died because it called a method on that. A type such as
C<sk-ssh-ed25519@openssh.com> has the name of another type inside it, so
the module read the wrong thing as the key and said that the host's key
had changed.

This test puts each of those lines before the right key, and checks the
three functions that read the file. They have to find the right key, leave
the other line alone, and not warn. It also checks that a key which really
is different still counts as changed.

=head1 SEE ALSO

=over 4

=item * L<https://github.com/briandfoy/net-ssh-perl/issues/50>

=item * L<https://github.com/briandfoy/net-ssh-perl/issues/61>

=back

=cut

my $host = '192.0.2.1';
my $file = File::Temp->new->filename;
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my($key, $other) = map { server_key('Ed25519') } 1, 2;
my $public = $key->dump_public;
my $right  = "$host $public";

my @skipped = (
    [ 'a blank line',            '' ],
    [ 'a line of spaces',        '   ' ],
    [ 'a comment',               '# These are the hosts' ],
    [ 'only a host',             $host ],
    [ 'a type we do not know',   entry('unknown-type') ],
    [ 'a type with a known one inside', entry('sk-ssh-ed25519@openssh.com') ],
    [ 'a certificate',           entry('ssh-ed25519-cert-v01@openssh.com') ],
    [ 'an SSH1 key',             "$host 1024 35 1234567" ],
    [ 'a type without a key',    "$host ssh-ed25519" ],
    [ 'a key that is not base64', "$host ssh-ed25519 !!!!" ],
    [ 'a key that is cut off',   substr( $right, 0, -20 ) ],
    [ 'the wrong type of key',   "$host ssh-ed25519 " . blob('ssh-rsa') ],
    );
for my $skipped (@skipped) {
    my($name, $line) = @$skipped;
    subtest $name => sub {
        is check( $key, $line, $right ), HOST_OK, 'the right key is after it';
        is check( $key, $line ), HOST_NEW, 'it is not a key for the host';
        is_deeply [ all_keys( $line, $right ) ], [ $public ], 'only the right key is in the list';
        is_deeply [ remove( $key, $line, $right ) ], [ $line ], 'it stays when we remove the key';
        is_deeply \@warnings, [], 'there are no warnings';
        };
    }

my @used = (
    [ 'spaces before the host',    "  $right" ],
    [ 'tabs between the parts',    $right =~ /(\S+) (\S+) (\S+)/ ? "$1\t$2\t$3" : () ],
    [ 'a comment',                 "$right me\@example.com" ],
    [ 'a type in the comment',     "$right not the ssh-rsa, ssh-dss, or ecdsa-sha2-nistp256 key" ],
    );
for my $used (@used) {
    my($name, $line) = @$used;
    subtest $name => sub {
        is check( $key, $line ), HOST_OK, 'the key is right';
        is check( $other, $line ), HOST_CHANGED, 'another key is not';
        is_deeply [ all_keys($line) ], [ $public ], 'the key is in the list';
        is_deeply [ remove( $key, $line ) ], [], 'we can remove it';
        is_deeply \@warnings, [], 'there are no warnings';
        };
    }

for my $type ( ['Ed25519'], [ 'RSA', 1024 ], ['ECDSA256'], ['ECDSA384'], ['ECDSA521'] ) {
    my($class, @args) = @$type;
    my($first, $second) = map { server_key( $class, @args ) } 1, 2;
    my $line = "$host " . $first->dump_public;
    my($name, $data) = split / /, $first->dump_public;
    $data =~ s/=+\z//;    # the key is still whole without the padding
    my @used = grep { check( $first, "$host $name " . substr $data, 0, $_ ) ne HOST_NEW || @warnings } 1 .. length($data) - 1;
    is "@used", '', "$class, the key does not count if it is cut off anywhere";
    is check( $first, $line ), HOST_OK, "$class, the key is right";
    is check( $second, $line ), HOST_CHANGED, "$class, another key is not";
    }

subtest 'SSH1' => sub {
    plan skip_all => 'Math::GMP is not installed' unless eval { require Net::SSH::Perl::Key::RSA1 };
    my $ssh1 = Net::SSH::Perl::Key->new( 'RSA1', '1024 35 1234567' );
    is check( $ssh1, $right, "$host 1024 35 1234567" ), HOST_OK, 'the key is right';
    is check( $ssh1, "$host 1024 35 1234567 me\@example.com" ), HOST_OK, 'the key has a comment';
    is check( $ssh1, "$host 1024 35 7654321" ), HOST_CHANGED, 'another key is not';
    is check( $ssh1, $right ), HOST_NEW, 'an SSH2 key is a different type';
    };

is_deeply \@warnings, [], 'there are no warnings';

done_testing;

# The server sends only the public part
sub server_key {
    my $key = Net::SSH::Perl::Key->keygen(@_);
    Net::SSH::Perl::Key->new_from_blob( $key->as_blob );
    }

sub blob { encode_b64( pack 'N/a* N/a*', $_[0], 'x' x 32 ) }

sub entry { join ' ', $host, $_[0], blob( $_[0] ) }

sub write_file {
    @warnings = ();
    open my $fh, '>', $file or die "Can't write $file: $!";
    print {$fh} map { "$_\n" } @_;
    close $fh or die "Can't close $file: $!";
    }

# Each of these dies if the module does, so report that and keep going
sub check {
    my($key, @lines) = @_;
    write_file(@lines);
    my $status = eval { _check_host_in_hostfile( $host, 22, $file, $key ) };
    defined $status ? $status : "died: $@";
    }

sub all_keys {
    write_file(@_);
    my @keys = eval { _all_keys_for_host( $host, 22, $file ) };
    $@ ? "died: $@" : map { join ' ', ( split / /, $_->dump_public )[0,1] } @keys;
    }

sub remove {
    my($key, @lines) = @_;
    write_file(@lines);
    eval { _remove_host_from_hostfile( $host, 22, $file, $key ); 1 } or return "died: $@";
    open my $fh, '<', $file or die "Can't read $file: $!";
    chomp( my @left = <$fh> );
    @left;
    }

END { unlink $file, "$file.new" if defined $file }
