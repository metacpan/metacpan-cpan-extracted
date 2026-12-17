package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use FindBin    qw($Bin);
use File::Spec ();

my $root = File::Spec->rel2abs("$Bin/../..");
plan( skip_all => 'repository checkout required' )
    if !-e "$root/.git" || !-f "$root/docs/perl.md";
require Math::RiceMath::Steam;

my $document = "$root/docs/perl.md";
my $example  = "$root/perl/examples/example.pl";

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "$path: $!";
    return $text;
}

# Given the document, when the example runs, then each output line matches.
my $doc = read_text($document);
my ($source) = $doc =~ / ^```perl\n (.*?) ^``` /xmsg;
is( $source, read_text($example), 'Perl block equals the complete example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my $offset = index $doc, $marker;
ok( $offset >= 0, 'expected output marker exists' );
my $after_marker = $offset >= 0 ? substr $doc, $offset + length $marker : q{};
my ($expected)   = $after_marker =~ /\A\n\s*```text\n (.*?) ^```/xms;
ok( defined $expected && length $expected, 'expected output block exists after marker' );

my $output;
{
    open my $pipe, '-|', $^X, "-I$root/perl/lib", $example or croak "example: $!";
    $output = do { local $/ = undef; <$pipe> };
    ok( close($pipe), 'example exits successfully' );
}
my @want = split /\n/xms, $expected // q{}, -1;
my @got  = split /\n/xms, $output   // q{}, -1;
is( scalar @got, scalar @want, 'output line count including final newline' );
for my $index ( 0 .. $#want ) {
    is( $got[$index], $want[$index], 'example output line ' . ( $index + 1 ) );
}

# Given the public exports, when reading the API table, then every name is listed.
for my $name (@Math::RiceMath::Steam::EXPORT_OK) {
    like( $doc, qr/^\|[^\n]*`\Q$name\E`/xms, "$name appears in the API table" );
}

# Given a function section, when its example runs, then the printed text equals the text block after it.
my %section_of;
while ( $doc =~ / ^\#\#\#[ ]`(\w+)`\n (.*?) (?= ^\#\#\#?[ ] | \z ) /xmsg ) {
    my ( $name, $body ) = ( $1, $2 );
    $section_of{$name} = 1;
    for my $label ( 'In plain words', 'Call', 'Inputs', 'Result', 'Errors', 'Example', 'Method' ) {
        like( $body, qr/^-[ ]\*\*\Q$label\E:\*\*/xms, "$name has $label" );
    }
    my ( $code, $want )
        = $body =~ / ^[ ]+```perl\n (.*?) ^[ ]+```\n\n[ ]+```text\n (.*?) ^[ ]+``` /xms;
    ok( defined $code && defined $want, "$name has an example and its output" ) or next;
    $code =~ s/^[ ]{2}//xmsg;
    $want =~ s/^[ ]{2}//xmsg;
    open my $pipe, '-|', $^X, "-I$root/perl/lib", '-e', $code or croak "example $name: $!";
    my $printed = do { local $/ = undef; <$pipe> };
    ok( close($pipe), "$name example exits successfully" );
    is( $printed, $want, "$name example output equals the page" );
}
for my $name (@Math::RiceMath::Steam::EXPORT_OK) {
    next if $name =~ /_f32\z/xms;
    ok( $section_of{$name}, "$name has its own section" );
}

done_testing;

1;
