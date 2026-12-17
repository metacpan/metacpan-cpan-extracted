#!/usr/bin/perl
use strict;
use warnings;

use Carp       qw(croak);
use FindBin    ();
use File::Spec ();
use Test2::V0;
use Math::RiceMath::FluidParticles ();

plan( skip_all => 'repository checkout required' ) if !-e "$FindBin::Bin/../../.git";

sub read_text {
    my ($path) = @_;
    open my $in, q{<}, $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$in>;
    close $in or croak "Cannot close $path: $!";
    return $text;
}

my $root     = File::Spec->rel2abs("$FindBin::Bin/../..");
my $doc_path = "$root/docs/perl.md";
my $script   = "$root/perl/examples/example.pl";

# Given the checkout, when documentation is checked, then it contains the runnable script.
ok( -f $doc_path, 'the Perl document exists' );
ok( -f $script,   'the example exists' );
if ( !-f $doc_path || !-f $script ) {
    done_testing;
    exit;
}
my $doc = read_text($doc_path);
my ($code) = $doc =~ / ^```perl\n (.*?) ^```\s*$/xmsg;
is( $code, read_text($script), 'the Perl block equals the example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ / \Q$marker\E \s* ^```text\n (.*?) ^```\s*$/xmsg;
ok( defined $expected, 'the expected output follows its marker' );

# Given the example, when run, then every output line agrees with the document.
open my $run, q{-|}, $^X, "-I$root/perl/lib", $script or croak "Cannot run example: $!";
my @actual = <$run>;
close $run;
is( $?, 0, 'the example exits successfully' );
my @expected = defined $expected ? split( /(?<=\n)/xms, $expected ) : ();
is( scalar @actual, scalar @expected, 'the output line count agrees' );
my $last_line = $#actual > $#expected ? $#actual : $#expected;

for my $line ( 0 .. $last_line ) {
    is( $actual[$line], $expected[$line], 'example output line ' . ( $line + 1 ) );
}

# Given the exports, when checked, then the document names every precision variant.
for my $name (@Math::RiceMath::FluidParticles::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/xms, "the document names $name" );
}
done_testing;
