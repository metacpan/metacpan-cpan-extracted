package main;
use strict;
use warnings;
use Test2::V0;
use Carp                         qw(croak);
use Cwd                          qw(abs_path);
use File::Spec                   ();
use File::Temp                   ();
use FindBin                      ();
use Math::RiceMath::FluidNetwork ();

plan skip_all => 'repository checkout required' if !-e "$FindBin::Bin/../../.git";

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "$path: $!";
    return $text;
}

my $perl_dir = abs_path( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $root     = File::Spec->catdir( $perl_dir, File::Spec->updir );
my $script   = File::Spec->catfile( $perl_dir, 'examples', 'example.pl' );
my $document = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );

# Given the document, when its Perl block is read, then it equals the runnable script.
my ($source) = $document =~ m{^```perl\n(.*?)^```$}gmsx;
is( $source, read_text($script), 'document Perl block equals example.pl' );

# Given the example, when it runs, then every documented output line agrees.
open my $example, '-|', $^X, '-I' . File::Spec->catdir( $perl_dir, 'lib' ), $script
    or croak "example.pl: $!";
my $output = do { local $/ = undef; <$example> };
ok( close($example), 'example exits successfully' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( undef, $marked ) = split /\Q$marker\E/msx, $document, 2;
my ($expected) = ( $marked // q{} ) =~ m{\A\n```text\n(.*?)^```$}msx;
ok( defined $expected, 'expected output marker and text block exist' );
my @got  = split /\n/msx, $output   // q{}, -1;
my @want = split /\n/msx, $expected // q{}, -1;
is( scalar @got, scalar @want, 'output line count' );

for my $index ( 0 .. $#want ) {
    is( $got[$index], $want[$index], 'example output line ' . ( $index + 1 ) );
}

# Given each Perl block of the page that a text block follows, when it runs, then it prints the text block.
my $perl_open  = qr{^```perl\n(.*?)^```\n}msx;
my $marker_cmt = qr{(?:\n<!--[^\n]*-->)?\n}msx;
my $text_block = qr{```text\n(.*?)^```$}msx;
my @pairs      = $document =~ m{$perl_open$marker_cmt$text_block}gmsx;
ok( @pairs >= 50, 'the page has a runnable example for each function' );
while ( my ( $code, $shown ) = splice @pairs, 0, 2 ) {
    my $file = File::Temp->new( SUFFIX => '.pl' );
    print {$file} $code or croak "temp file: $!";
    close $file         or croak "temp file: $!";
    open my $run, '-|', $^X, '-I' . File::Spec->catdir( $perl_dir, 'lib' ), $file->filename
        or croak "example: $!";
    my $printed = do { local $/ = undef; <$run> };
    ok( close($run), 'page example runs' );
    is( $printed, $shown, 'page example prints the text block that follows it' );
}

# Given the exported API, when the document is checked, then every name has a table entry.
# A single-precision name (`_f32`) shares the table row of its double-precision name.
for my $name (@Math::RiceMath::FluidNetwork::EXPORT_OK) {
    ( my $base = $name ) =~ s{_f32\z}{}msx;
    like( $document, qr{^\|[^\n]*`\Q$base\E`[^\n]*\|}msx, "$name is in the API table" );
}

done_testing;
1;
