package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use File::Spec;
use File::Temp                ();
use FindBin                   qw($Bin);
use autodie                   qw(open close);
use Math::RiceMath::Stability ();

sub contents {
    my ($path) = @_;
    open my $file, '<', $path;
    my $text = do { local $/ = undef; <$file> };
    close $file;
    return $text;
}

plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $Bin, qw(.. .. .git) );

my $dist   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $root   = File::Spec->catdir( $dist, '..' );
my $doc    = contents( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $dist, 'examples', 'example.pl' );

# Given the document, when checked, then its Perl block is the executable example.
my ($source) = $doc =~ /^```perl\n(.*?)^```/xmsg;
is( $source, contents($script), 'document Perl block equals example.pl' );

# Given the example, when run, then each documented output line matches.
open my $child, '-|', $^X, '-I' . File::Spec->catdir( $dist, 'lib' ), $script;
my $output = do { local $/ = undef; <$child> };
close $child;
is( $?, 0, 'example exits successfully' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E \s* ```text\n(.*?)^```/xms;
ok( defined $expected, 'expected output marker and text block exist' );
my @expected = split /\n/xms, $expected // q{}, -1;
my @actual   = split /\n/xms, $output, -1;
is( scalar @actual, scalar @expected, 'output line count matches' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given the exports, when documented, then each name has a section or a call line in the Functions part.
my ($api) = $doc =~ /^ [#]{2} [ ] Functions \n (.*?) ^ [#]{2} [ ] Errors $/xms;
ok( defined $api, 'Functions section exists' );
for my $name (@Math::RiceMath::Stability::EXPORT_OK) {
    my $pattern = $name =~ /_f32\z/xms ? qr/`\Q$name\E[(]/xms : qr/^ [#]{3} [ ] `\Q$name\E`/xms;
    like( $api // q{}, $pattern, "$name is documented in the Functions section" );
}

# Given the page, when its Perl examples are read, then each one prints the text block after it.
my @pairs;
my $open_code = qr/^([ ]*)```perl\n/xms;
my $code_body = qr/((?:(?!\1```)[^\n]*\n)*)\1```\n\n/xms;
my $text_body = qr/\1```text\n(.*?)^\1```/xms;
while ( $doc =~ /$open_code$code_body$text_body/xmsg ) {
    my ( $indent, $code, $text ) = ( $1, $2, $3 );
    for my $part ( $code, $text ) {
        $part =~ s/^\Q$indent\E//xmsg;
    }
    push @pairs, [ $code, $text ];
}
is( scalar @pairs, 41, 'the page has 41 Perl examples' );
my $number = 0;
for my $pair (@pairs) {
    $number++;
    my $file = File::Temp->new( SUFFIX => '.pl' );
    print {$file} $pair->[0];
    close $file;
    open my $run, '-|', $^X, '-I' . File::Spec->catdir( $dist, 'lib' ), $file->filename;
    my $printed = do { local $/ = undef; <$run> };
    close $run;
    is( $printed, $pair->[1], "Perl example $number prints the page text" );
}

done_testing;

1;
