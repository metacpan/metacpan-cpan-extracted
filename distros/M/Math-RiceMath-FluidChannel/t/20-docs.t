package main;
use 5.020;
use strict;
use warnings;
use Carp                         qw(croak);
use Cwd                          qw(abs_path);
use English                      qw(-no_match_vars);
use FindBin                      qw($Bin);
use Math::RiceMath::FluidChannel ();
require Test2::V0;
Test2::V0->import;
if ( !-e "$Bin/../../.git" ) { plan( skip_all => 'repository checkout required' ); }

sub read_text {
    my ($path) = @_;
    open my $stream, '<', $path or croak "Cannot read $path: $OS_ERROR";
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$stream> };
    close $stream or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given the document, when the example runs, then every output line matches.
my $document   = read_text("$Bin/../../docs/perl.md");
my $marker     = q{<!-- expected output of perl/examples/example.pl -->};
my ($expected) = $document =~ m{\Q$marker\E\s*```text\n(.*?)```}xms;
ok( defined $expected, 'expected output block exists' );
my $library = abs_path("$Bin/../lib");
open my $example, '-|', $EXECUTABLE_NAME, "-I$library", "$Bin/../examples/example.pl"
    or croak "Cannot run example: $OS_ERROR";
my $output  = do { local $INPUT_RECORD_SEPARATOR = undef; <$example> };
my $success = close $example;
ok( $success, 'example exits successfully' );
my @expected = split /\n/xms, $expected // q{}, -1;
my @actual   = split /\n/xms, $output, -1;
is( scalar @actual, scalar @expected, 'output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given the example source, when compared, then the document contains it verbatim.
my ($source) = $document =~ m{```perl\n(.*?)```}xms;
is( $source, read_text("$Bin/../examples/example.pl"), 'Perl block equals example script' );

# Given the exports, when checked, then the API table names every precision explicitly.
for my $name (@Math::RiceMath::FluidChannel::EXPORT_OK) {
    ok( $document =~ qr/`\Q$name\E`/xms, "$name is documented" );
}

# Given the page examples, when each runs, then its output equals the text block after it.
# Stop at each closing fence; the quick-start output has a marker comment.
my $fenced_body = qr/((?:(?!^```).)*?)/xms;
my @pairs       = $document =~ m{
    ^```perl\n$fenced_body^```\n\n
    (?:<!--[^\n]*-->\n)?```text\n$fenced_body^```
}gxms;
my $names    = join q{ }, @Math::RiceMath::FluidChannel::EXPORT_OK;
my @snippets = ();
my @wanted   = ();
my $program  = 0;

while ( my ( $code, $want ) = splice @pairs, 0, 2 ) {
    if ( $code =~ m{use \s+ Math::RiceMath::FluidChannel}xms ) {
        $program++;
        open my $run, '-|', $EXECUTABLE_NAME, "-I$library", '-e', $code
            or croak "Cannot run program: $OS_ERROR";
        my $got = do { local $INPUT_RECORD_SEPARATOR = undef; <$run> };
        close $run or croak "Program failed: $OS_ERROR";
        is( $got, $want, "page program $program output" );
        next;
    }
    push @snippets, $code;
    push @wanted,   $want;
}
is( $program, 2, 'page has two complete quick-start programs' );
cmp_ok( scalar @snippets, '>=', 40, 'page has an example for every function' );
my $script = "use strict; use warnings; use Math::RiceMath::FluidChannel qw($names);\n";
for my $index ( 0 .. $#snippets ) {
    $script .= qq{print "--- $index\\n";\n\{\n$snippets[$index]\n\}\n};
}
open my $batch, '-|', $EXECUTABLE_NAME, "-I$library", '-e', $script
    or croak "Cannot run examples: $OS_ERROR";
my $batch_output = do { local $INPUT_RECORD_SEPARATOR = undef; <$batch> };
ok( close($batch), 'page examples run' );
my @got = split /^---\ \d+\n/xms, $batch_output;
shift @got;
is( scalar @got, scalar @wanted, 'page example count' );

for my $index ( 0 .. $#wanted ) {
    is( $got[$index], $wanted[$index], 'page example ' . ( $index + 1 ) );
}

done_testing();
1;
