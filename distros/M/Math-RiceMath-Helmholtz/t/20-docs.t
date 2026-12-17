package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Spec                ();
use FindBin                   ();
use Math::RiceMath::Helmholtz ();

my $checkout = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $checkout, '.git' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "cannot close $path: $!";
    return $text;
}

my $root   = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my $doc    = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );

# Given the document, when checked, then its Perl block is the complete runnable example.
my ($code) = $doc =~ /```perl\n(.*?)```/xms;
is( $code, read_text($script), 'document Perl block equals example.pl' );
for my $name (@Math::RiceMath::Helmholtz::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/xms, "$name documented" );
}

# Given every exported function, when the page is read, then it has its own section with all 7 fields.
my ($setup) = $doc =~ /^[#]{3}[ ]Data[ ]for[ ]the[ ]examples\n.*?```perl\n(.*?)```/xms;
ok( defined $setup, 'shared example data exists' );
my $program = $setup // q{};
my @examples;
my @outputs;
my @fields = ( 'In plain words', 'Call', 'Inputs', 'Result', 'Errors', 'Example', 'Method' );
my ($functions) = $doc =~ /^[#][#][ ]Functions\n(.*?)^[#][#][ ]Errors\n/xms;
ok( defined $functions, 'Functions section exists' );

for my $name (@Math::RiceMath::Helmholtz::EXPORT_OK) {
    my ($section) = ( $functions // q{} ) =~ /^[#]{3}[ ]`\Q$name\E`\n(.*?)(?=^[#]{2,3}[ ]|\z)/xms;
    ok( defined $section, "$name has its own section" );
    next if !defined $section;
    for my $field (@fields) {
        like( $section, qr/^-[ ]\*\*\Q$field\E:\*\*/xms, "$name has $field" );
    }
    my $columns = qr/[|][ ]Name[ ][|][ ]Type[ ][|]/xms;
    my $units   = qr/[ ]Unit[ ][|][ ]Meaning[ ][|][ ]Limits[ ][|]/xms;
    like( $section,   qr/$columns$units/xms,                  "$name has an inputs table" );
    like( $functions, qr/\[`\Q$name\E`\]\([#]\Q$name\E\)/xms, "$name has an index link" );
    my ($example) = $section =~ /```perl\n(.*?)```/xms;
    my ($output)  = $section =~ /```text\n(.*?)```/xms;
    ok( defined $example && defined $output, "$name has runnable code and expected output" );
    next if !defined $example || !defined $output;
    $example =~ s/^[ ]{2}//xmsg;
    $output  =~ s/^[ ]{2}//xmsg;
    $example =~ s/\s+\z/\n/xms;
    $output  =~ s/^[ ]+\z//xms;
    like( $example, qr/Math::RiceMath::Helmholtz::\Q$name\E[(]/xms, "$name call is qualified" );
    $program .= "\n{\n$example}\n" . 'print "\x1e";' . "\n";
    push @examples, $name;
    push @outputs,  $output;
}

# Given the short error programs, when run, then each prints the documented caught error.
for my $heading ( 'Quick start', 'Errors' ) {
    my ($body)     = $doc =~ /^[#]{2}[ ]\Q$heading\E\n(.*?)(?=^[#]{2}[ ]|\z)/xms;
    my $perl_block = qr/```perl\n(.*?)```/xms;
    my $text_block = qr/```text\n(.*?)```/xms;
    my @pairs      = ( $body // q{} ) =~ /$perl_block\s*(?:<!--[^\n]*-->\s*)?$text_block/xmsg;
    ok( scalar @pairs >= 2, "$heading has code with expected output" );
    while (@pairs) {
        my $example = shift @pairs;
        my $output  = shift @pairs;
        $program .= "\n{\n$example}\n" . 'print "\x1e";' . "\n";
        push @examples, "$heading program";
        push @outputs,  $output;
    }
}

# Given all function examples and shared data, when run, then their printed outputs match.
open my $examples_pipe, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), '-e', $program
    or croak "cannot run function examples: $!";
my $example_output = do { local $/ = undef; <$examples_pipe> };
ok( close($examples_pipe), 'all function examples exit successfully' );
my @printed = split /\x1e/xms, $example_output // q{};
is( scalar @printed, scalar @outputs, 'one output per function example' );
for my $index ( 0 .. $#examples ) {
    is( $printed[$index], $outputs[$index], "$examples[$index] verified output" );
}

# Given the page, when read, then it has the marker, the footer, every heading and no internal term.
like( $doc, qr/^<!--[ ]user-page[ ]-->\n\z/xms, 'page ends with the user-page marker' );
like( $doc, qr{https://justanyone[.]com}xms,    'page has the home page footer' );
for my $heading (
    'Install',      'Quick start', 'Functions',     'Errors',
    'Number types', 'Accuracy',    'Release notes', 'Help',
    'Technical notes'
    )
{
    like( $doc, qr/^[#][#][ ]\Q$heading\E\n/xms, "heading $heading exists" );
}
like(
    $doc,
    qr/\A[#][ ][^\n]+\n\n\*\*Languages:\*\*[^\n]+\n/xms,
    'title and language bar start the page'
);
my @headings = $doc =~ /^[#]{2}[ ]([^\n]+)\n/xmsg;
is( \@headings,
    [   'Install',      'Quick start', 'Functions',     'Errors',
        'Number types', 'Accuracy',    'Release notes', 'Help',
        'Technical notes'
    ],
    'page sections have the required order'
);
for my $heading ( 'Status', 'Why this route', 'Lint and tests' ) {
    unlike( $doc, qr/^[#][#][ ]\Q$heading\E\n/xms, "no internal section $heading" );
}
for my $word ( 'PLAN.md', 'dev-0', 'mutants', 'fixture', 'route O', 'route X', 'names no overlap' )
{
    unlike( $doc, qr/\Q$word\E/xmsi, "no internal term $word" );
}

# Given the example, when run, then every output line equals the marked document block.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E\s*```text\n(.*?)```/xms;
ok( defined $expected, 'expected output block exists' );
open my $pipe, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "cannot run example: $!";
my $actual = do { local $/ = undef; <$pipe> };
ok( close($pipe), 'example exits successfully' );
my @expected = split /\n/xms, $expected // q{}, -1;
my @actual   = split /\n/xms, $actual   // q{}, -1;
is( scalar @actual, scalar @expected, 'output line count' );

for my $line ( 0 .. $#expected ) {
    is( $actual[$line], $expected[$line], 'example output line ' . ( $line + 1 ) );
}
done_testing;
1;
