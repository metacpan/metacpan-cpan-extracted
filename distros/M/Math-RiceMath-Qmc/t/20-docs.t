package main;
use 5.020;
use strict;
use warnings;
use autodie;
use File::Spec;
use FindBin qw($Bin);
use Test2::V0;
use Math::RiceMath::Qmc;

if ( !-e File::Spec->catfile( $Bin, q{..}, q{..}, '.git' ) ) {
    skip_all('repository checkout required');
}
my $root     = File::Spec->catdir( $Bin, q{..}, q{..} );
my $doc_path = File::Spec->catfile( $root, 'docs', 'perl.md' );
my $script   = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
ok( -f $doc_path, 'Given the binding, when inspected, then the Perl guide exists' );
ok( -f $script,   'Given the binding, when inspected, then the example exists' );
if ( !-f $doc_path || !-f $script ) { done_testing(); exit; }

open my $doc_file, '<', $doc_path;
my $doc = do { local $/ = undef; <$doc_file> };
close $doc_file;
open my $source_file, '<', $script;
my $source = do { local $/ = undef; <$source_file> };
close $source_file;
my ($printed_script) = $doc =~ / ^ ```perl \n (.*?) ^ ``` $ /xmsg;
is( $printed_script, $source,
    'Given the guide, when its Perl block is read, then it equals the example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ / ^ \Q$marker\E \n \s* ^ ```text \n (.*?) ^ ``` $ /xmsg;
ok( defined $expected, 'Given the guide, when read, then the marked output block exists' );
open my $child, '-|', $^X, "-I$root/perl/lib", $script;
my $actual  = do { local $/ = undef; <$child> };
my $success = close $child;
ok( $success, 'Given the example, when run, then it exits successfully' );

if ( defined $expected ) {
    my @expected_lines = split /\n/xms, $expected, -1;
    my @actual_lines   = split /\n/xms, $actual,   -1;
    my $last_line      = $#expected_lines > $#actual_lines ? $#expected_lines : $#actual_lines;
    for my $line ( 0 .. $last_line ) {
        is( $actual_lines[$line], $expected_lines[$line],
                  'Given the example, when run, then docs/perl.md output line '
                . ( $line + 1 )
                . ' matches' );
    }
}
for my $name (@Math::RiceMath::Qmc::EXPORT_OK) {
    like( $doc, qr/` \Q$name\E `/xms, "Given the exports, when documented, then $name is named" );
}
done_testing();
1;
