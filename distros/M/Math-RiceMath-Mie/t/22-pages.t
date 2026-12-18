package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Cwd  qw(abs_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;

# Given the page docs/perl.md, when each perl block that is followed by a text block runs,
# then the printed output equals the text block.
my $dist    = abs_path( File::Spec->catdir( $FindBin::Bin, '..' ) );
my $doc     = File::Spec->catfile( $dist, '..', 'docs', 'perl.md' );
my $lib_dir = File::Spec->catdir( $dist, 'lib' );
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $dist, '..', '.git' );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

my $text    = slurp($doc);
my $fence   = q{```};
my $perl_rx = qr/${fence}perl\n(.*?)\n${fence}\n\n/xms;
my $note_rx = qr/(?:<!--[^\n]*-->\n)?/xms;
my $text_rx = qr/${fence}text\n(.*?)\n${fence}/xms;
my @pairs   = $text =~ m/$perl_rx$note_rx$text_rx/gxms;
my $count   = @pairs / 2;
ok( $count >= 46, "The page has $count example pairs (2 in Quick start and 44 functions)" );

my $dir = tempdir( CLEANUP => 1 );
for my $i ( 0 .. $count - 1 ) {
    my ( $code, $want ) = @pairs[ 2 * $i, 2 * $i + 1 ];
    my $file = File::Spec->catfile( $dir, "example$i.pl" );
    open my $out, '>', $file or croak "Cannot write $file: $!";
    print {$out} $code, "\n" or croak "Cannot write $file: $!";
    close $out or croak "Cannot close $file: $!";
    open my $pipe, '-|', $^X, "-I$lib_dir", $file or croak "Cannot run $file: $!";
    my $got = do { local $/ = undef; <$pipe> };
    close $pipe or croak "Example $i failed";
    $got =~ s/\n+\z//xms;
    is( $got, $want, "Example $i prints the text block of the page" );
}

done_testing();

1;
