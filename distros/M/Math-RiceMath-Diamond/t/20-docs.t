package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use NativeLib;

# Tests run from the repository root (prove -I perl/lib -r perl/t).
my $root = -d 'perl' ? q{.} : q{..};
plan( skip_all => 'repository checkout required' ) if !-d "$root/.git" && !-f "$root/.git";

# Given no native library or no FFI::Platypus, the examples cannot run: skip with the reason.
my $why = NativeLib::skip_reason();
plan( skip_all => $why ) if $why;
my $lib    = File::Spec->rel2abs("$root/perl/lib");
my $script = "$root/perl/examples/example.pl";

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "$path: $!";
    return $text;
}

my $page   = slurp("$root/docs/perl.md");
my $source = slurp($script);

open my $run, '-|', $^X, ( map {"-I$_"} $lib, @INC ), $script or croak "run: $!";
my $got = do { local $/ = undef; <$run> };
close $run or croak "example failed: $?";

my $marker  = '<!-- expected output of perl/examples/example.pl -->';
my $mpos    = index $page, $marker;
my $after   = $mpos < 0 ? q{} : substr $page, $mpos + length $marker;
my ($shown) = $after =~ /\A\n```text\n(.*?)```/sx;
ok( defined $shown, 'the page has the marker and a text block' );
my @want = split /\n/x, $shown // q{};
my @have = split /\n/x, $got;
for my $i ( 0 .. ( $#want > $#have ? $#want : $#have ) ) {
    is( $have[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the page' );
}

my $before = $mpos < 0 ? q{} : substr $page, 0, $mpos;
my ($code) = $before =~ /.*```perl\n(.*?)```\n\n\z/sx;
is( $code, $source, 'the perl block of the page equals perl/examples/example.pl' );

require Math::RiceMath::Diamond;

# Each function has a twin with the end _f32; the page names the twin once, in the API section.
my @names = @Math::RiceMath::Diamond::EXPORT_OK;
ok( index( $page, '_f32' ) >= 0, 'the page names the _f32 twins' );
@names = grep { !/_f32\z/x } @names;
ok( scalar @names, 'the module exports names' );
is( [ grep { index( $page, "`$_`" ) < 0 && index( $page, "`$_(" ) < 0 } @names ],
    [], 'the page names every name of @EXPORT_OK' );

done_testing;
1;
