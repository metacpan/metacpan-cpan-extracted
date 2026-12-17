package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp             ();
use FindBin                qw($Bin);
use Math::RiceMath::HtConv ();
require Test2::V0;
Test2::V0->import();

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

# Given the document, when the example runs, then every output line and source byte agree.
my $root   = File::Spec->catdir( $Bin, '..', '..' );
my $doc    = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my $fenced = qr/ (?: (?! ``` ) . )* /xms;
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($code) = $doc =~ / ^ ```perl \n ( $fenced ) ^ ``` \n\n \Q$marker\E /xms;
is( $code, read_text($script), 'document Perl block equals example.pl' );
my ( undef, $output_section ) = split /\Q$marker\E/xms, $doc, 2;
my ($expected) = ( $output_section // q{} ) =~ / ^ ```text \n (.*?) ^ ``` $ /xmsg;
ok( defined $expected, 'marked expected output block exists' );
open my $run, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak 'Cannot run example.pl';
my @actual = <$run>;
ok( close($run), 'example.pl exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );

for my $line ( 0 .. $#expected ) {
    is( $actual[$line], $expected[$line], 'example output line ' . ( $line + 1 ) );
}

# Given a page example, when its program runs, then its output equals the text block after it.
my $pair_pattern = qr/ ^ ```perl \n ( $fenced ) ^ ``` \n\n ```text \n ( $fenced ) ^ ``` $ /xms;
my @pairs        = $doc =~ /$pair_pattern/xmsg;
ok( @pairs >= 2 * 56, 'page has an example pair for each function and the quick start' );
my $lib = File::Spec->catdir( $root, 'perl', 'lib' );
while ( my ( $program, $printed ) = splice @pairs, 0, 2 ) {
    my ($title) = $program =~ / qw [(] (\w+) /xms;
    my $file = File::Temp->new( SUFFIX => '.pl' );
    print {$file} $program or croak 'Cannot write the example';
    close $file            or croak 'Cannot close the example';
    open my $example_run, '-|', $^X, "-I$lib", $file->filename or croak 'Cannot run an example';
    my $got = do { local $/ = undef; <$example_run> };
    ok( close($example_run), "page example $title exits successfully" );
    is( $got, $printed, "page example $title prints the text block" );
}

# Given the exports, when the API table is read, then every function is named.
for my $name (@Math::RiceMath::HtConv::EXPORT_OK) {
    like( $doc, qr/ ^ [|] [^|\n]* `\Q$name\E` [^|\n]* [|] /xms, "API table names $name" );
}
done_testing();
1;
