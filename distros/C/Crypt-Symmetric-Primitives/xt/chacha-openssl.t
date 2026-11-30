#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Crypt::Symmetric::Primitives;

my $openssl = $ENV{OPENSSL} || 'openssl';
my $version = `$openssl version 2>&1` // '';
plan skip_all => 'OpenSSL 3 is not on the path' unless $version =~ /^OpenSSL (\d+)/ && $1 >= 3;

my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $file = "$dir/in";
sub put {
    open my $out, '>:raw', $file or die "cannot write $file: $!";
    print {$out} $_[0];
    close $out;
}

my (@stream, @tags);
for my $round (1 .. 100) {
    my ($key, $nonce) = (Crypt::Symmetric::Primitives::random_bytes(32), Crypt::Symmetric::Primitives::random_bytes(12));
    my $counter = int rand 1000;
    my $data    = Crypt::Symmetric::Primitives::random_bytes(1 + int rand 600);
    put($data);
    my $iv     = unpack 'H*', pack('V', $counter) . $nonce;
    my $theirs = `$openssl enc -chacha20 -K @{[ unpack 'H*', $key ]} -iv $iv -in "$file"`;
    push @stream, $round if $theirs ne Crypt::Symmetric::Primitives::_chacha20($key, $nonce, $counter, $data);

    (my $tag = `$openssl mac -macopt hexkey:@{[ unpack 'H*', $key ]} -in "$file" POLY1305`) =~ s/\s//g;
    push @tags, $round if lc $tag ne unpack 'H*', Crypt::Symmetric::Primitives::_poly1305($key, $data);
}
is_deeply(\@stream, [], '100 random ChaCha20 encryptions agree with OpenSSL');
is_deeply(\@tags, [], '100 random Poly1305 tags agree with OpenSSL');

done_testing;
