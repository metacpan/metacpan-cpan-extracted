package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp    qw(croak);
use Cwd     qw(abs_path);
use FindBin qw($Bin);

# Given the Perl page, when each example runs, then its output equals the text printed under it.
# Without FFI::Platypus the examples cannot run; the Go test go/readme_test.go then compares
# the values of the page with the Go page, which uses the same numerical core.
skip_all('FFI::Platypus is not installed') if !eval { require FFI::Platypus; 1 };
skip_all('repository checkout required')   if !-e "$Bin/../../.git";

my $dist = abs_path("$Bin/..");

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$handle> };
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

my $doc   = read_text("$dist/../docs/perl.md");
my @found = $doc =~ /```perl\n((?:(?!```).)*)```\nPrints:\n```text\n(.*?)```/gxms;
ok( @found >= 44, 'the page has examples with printed output' );

while ( my ( $code, $printed ) = splice @found, 0, 2 ) {
    open my $child, '-|', $^X, "-I$dist/lib", '-e', $code or croak "Cannot run example: $!";
    my $actual = do { local $/ = undef; <$child> };
    ok( close($child), 'example exits successfully' );
    is( $actual, $printed, 'example output equals the page: ' . ( split /\n/xms, $code )[-1] );
}

done_testing;

1;
