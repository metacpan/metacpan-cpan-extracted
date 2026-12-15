package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Spec            ();
use FindBin               ();
use File::Temp            qw(tempfile);
use Math::RiceMath::Padic ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close $path: $!";
    return $text;
}

my $root = File::Spec->catdir( $FindBin::Bin, '..', '..' );
plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $root, 'docs', 'perl.md' )
    || !-f File::Spec->catfile( $root, 'perl', 'Makefile.PL' );
my $doc    = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my ($code) = $doc =~ m{```perl\n(.*?)```}msx;
is( $code, read_text($script), 'document Perl block equals the example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ m{\Q$marker\E\n\n```text\n(.*?)```}msx;
ok( defined $expected, 'expected output marker has a text block' );
open my $run, '-|', $^X, "-I$root/perl/lib", $script or croak "run example: $!";
my @actual = <$run>;
ok( close $run, 'example exits successfully' );
my @expected = split /(?<=\n)/msx, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );

for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'example output line ' . ( $i + 1 ) );
}

for my $module ( 'Math::RiceMath::Padic', @Math::RiceMath::Padic::EXPORT_OK ) {
    like( $doc, qr/\Q$module\E/msx, "$module documented" );
    next if $module eq 'Math::RiceMath::Padic';
    my $path      = File::Spec->catfile( $root, 'perl', 'lib', split /::/msx, $module ) . '.pm';
    my $source    = read_text($path);
    my ($exports) = $source =~ m{our\s+\@EXPORT_OK\s*=\s*qw\((.*?)\)}msx;
    my @names     = split /\s+/msx, $exports // q{};
    for my $name ( grep {length} @names ) {
        like( $doc, qr/`\Q$name\E`/msx, "$module export $name documented" );
    }
}

# Every example block followed by "Output:" and a text block runs and prints that text.
my @pairs = $doc =~ m{```perl\n((?:(?!```).)*)```\n\nOutput:\n\n```text\n(.*?)```}gmsx;
ok( scalar(@pairs) >= 2 * 51,
    'page has an example with output for each function and the quick start' );
while ( my ( $program, $printed ) = splice @pairs, 0, 2 ) {
    my ( $fh, $file ) = tempfile( 'example-XXXXXX', TMPDIR => 1, UNLINK => 1 );
    print {$fh} $program or croak "write $file: $!";
    close $fh            or croak "close $file: $!";
    open my $pipe, '-|', $^X, "-I$root/perl/lib", $file or croak "run example: $!";
    my $got = do { local $/ = undef; <$pipe> };
    close $pipe or croak "example failed: $program";
    is( $got, $printed,
        'page example output: ' . ( ( $program =~ m{(\w+)\(}msx )[0] // 'program' ) );
}

done_testing;
1;
