#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use File::Temp qw( tempdir );
use Test::More;

use Net::SSH::Perl::Key;

=head1 NAME

09-write-private.t - check the private keys that write_private makes

=head1 DESCRIPTION

This tests the fixes for two GitHub issues in C<write_private>.

=head2 Ed25519 keys on one line (#76)

L<https://github.com/briandfoy/net-ssh-perl/issues/76>

An Ed25519 key file is base64 text between a C<BEGIN> line and an
C<END> line. C<write_private> used to put all of the base64 on one long
line. This module and B<ssh-keygen> can read a file like that, but
CryptX can't. The base64 is now wrapped at 64 columns.

The C<Ed25519 file> subtest writes a key to a file, splits the file into
lines, and checks that none of them is longer than 64 characters. The
old code fails because its base64 line is much longer than that.

It then reads the key back and compares it to the original, to show that
the wrapping didn't damage it. That isn't enough by itself to catch the
issue, since this module can read the long line too.

The test doesn't load the file with CryptX, because older versions may
not support this file format.

The subtest also sets C<$\> while it writes the file. The old code
printed the file in pieces, so C<$\> added blank lines between them.

=head2 No file name (#59)

L<https://github.com/briandfoy/net-ssh-perl/issues/59>

The L<Net::SSH::Perl::Key> documentation says that C<write_private>
returns the key if there's no file name. It used to try to open a file
anyway, and died.

The C<without a file name> subtests call C<write_private> with no file
name for each key type. They check that it lives, that it returns
something that looks like a private key, and that the result reads back
as the same key. The RSA1 subtest needs L<Math::GMP>, and is skipped
without it.

=cut

my $dir = tempdir CLEANUP => 1;

my %make_key = (
    Ed25519  => sub { Net::SSH::Perl::Key->keygen('Ed25519') },
    RSA      => sub { Net::SSH::Perl::Key->keygen('RSA', 1024) },
    ECDSA256 => sub { Net::SSH::Perl::Key->keygen('ECDSA256') },
    DSA      => sub {
        my $key = Net::SSH::Perl::Key->new('DSA');
        $key->{dsa}->generate_key(20, 128);
        $key;
        },
    # keygen needs Crypt::RSA, so use a tiny key made by hand
    RSA1     => sub {
        srand 1;    # no Ctrl-Z in the check bytes, which ends a file on Windows
        my $key = Net::SSH::Perl::Key->new('RSA1');
        my %num = ( n => 3233, e => 17, d => 2753, u => 38, p => 61, q => 53 );
        $key->{rsa}{$_} = Math::GMP->new($num{$_}) for keys %num;
        $key->{rsa}{bits} = 12;
        $key;
        },
    );

foreach my $type (sort keys %make_key) {
    subtest "$type without a file name" => sub {
        plan skip_all => 'RSA1 keys need Math::GMP'
            if $type eq 'RSA1' && !eval { require Math::GMP };

        my $key = $make_key{$type}->();
        my $content = eval { $key->write_private };
        is $@, '', 'write_private lives';
        like $content, qr/PRIVATE KEY/, 'returns the key';
        ok same_key( $type, $key, $content ), 'the key reads back';
        };
    }

subtest 'Ed25519 without a file name, encrypted' => sub {
    my $key = $make_key{Ed25519}->();
    my $content = eval { $key->write_private(undef, 'secret') };
    is $@, '', 'write_private lives';
    ok same_key( 'Ed25519', $key, $content, 'secret' ), 'the key reads back';
    };

subtest 'Ed25519 file' => sub {
    my $key  = $make_key{Ed25519}->();
    my $file = File::Spec->catfile( $dir, 'ed25519' );
    {
        local $\ = "\n";
        $key->write_private($file);
        }
    my $content = slurp($file);
    my @long = grep { length > 64 } split /\n/, $content;
    is scalar @long, 0, 'no line is longer than 64 columns';
    unlike $content, qr/\n\n/, '$\ does not add blank lines';
    ok same_key( 'Ed25519', $key, $content ), 'the key reads back';
    };

done_testing;

sub same_key {
    my($type, $key, $content, $passphrase) = @_;
    return unless defined $content;
    my $file = File::Spec->catfile( $dir, 'copy' );
    open my $fh, '>', $file or die "Can't write to $file: $!";
    print $fh $content;
    close $fh or die "Can't close $file: $!";
    my $copy = eval {
        Net::SSH::Perl::Key->read_private( $type, $file, $passphrase );
        };
    $copy && $copy->equal($key);
    }

sub slurp {
    my($file) = @_;
    open my $fh, '<', $file or die "Can't open $file: $!";
    local $/;
    <$fh>;
    }
