package main;
use strict;
use warnings;
use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp;
use Test2::V0;

BEGIN {
    require File::Basename;
    require File::Spec;
    my $root = File::Spec->catdir( File::Basename::dirname(__FILE__), '..', '..' );
    skip_all('repository checkout required') if !-e File::Spec->catfile( $root, '.git' );
}

use Math::RiceMath::FluidTwophase ();

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "cannot open $path: $!";
    my $text = do { local $/ = undef; <$handle> };
    close $handle or croak "cannot close $path: $!";
    return $text;
}

# Given the document, when checked, then its source and all exports match the binding.
my $root   = File::Spec->rel2abs( dirname(__FILE__) . '/../..' );
my $page   = read_text("$root/docs/perl.md");
my $script = read_text("$root/perl/examples/example.pl");
my ($full) = $page =~ / ^ \#\# \s Full \s example \n (.*?) ^ \#\# \s Release /msx;
ok( defined $full, 'the page has a Full example section' );
my @sources = ( $full // q{} ) =~ / ^ ```perl \n (.*?) ^ ``` $ /msgx;
is( \@sources, [$script], 'the Full example block equals the complete example script' );
my ($api) = $page =~ / ^ \#\# \s Functions \n (.*?) ^ \#\# \s Errors /msx;
ok( defined $api, 'Functions section precedes Errors' );

for my $name (@Math::RiceMath::FluidTwophase::EXPORT_OK) {
    next if $name =~ / _f32 \z /x;
    like( $api // q{}, qr/ ^ \| \s \[ ` \Q$name\E ` \] /mx, "$name has an index row" );
    like( $api // q{}, qr/ ^ \#\#\# \s ` \Q$name\E ` $ /mx, "$name has its own section" );
    like( $api // q{}, qr/ `\Q$name\E_f32` /x,              "$name names its f32 partner" );
}

# Given each example block of the page, when run, then its output equals the text block after it.
my $body  = qr/ (?: (?! [ ]* ``` ) [^\n]* \n )* /x;
my $gap   = qr/ [ ]* ``` \n \n (?: <!-- [^\n]* --> \n )? [ ]* ```text \n /x;
my @pairs = $page =~ / ^ [ ]* ```perl \n ( $body ) $gap ( $body ) [ ]* ``` $ /msgx;
ok( @pairs >= 100, 'the page has more than 50 runnable example pairs' );
my $tmp = File::Temp->newdir;
for ( my $i = 0; $i < @pairs; $i += 2 ) {
    my ( $code, $want ) = @pairs[ $i, $i + 1 ];
    $code =~ s/ ^ [ ]{2} //msgx if $code =~ / \A [ ]{2} /x;
    $want =~ s/ ^ [ ]{2} //msgx if $want =~ / \A [ ]{2} /x;
    my $file = "$tmp/example_$i.pl";
    open my $out, '>', $file or croak "cannot write $file: $!";
    print {$out} $code;
    close $out or croak "cannot close $file: $!";
    open my $run, '-|', $^X, '-I', "$root/perl/lib", $file or croak "cannot run $file: $!";
    my $got = do { local $/ = undef; <$run> };
    close $run;
    is( $?,   0,     'page example ' . ( $i / 2 + 1 ) . ' exits successfully' );
    is( $got, $want, 'page example ' . ( $i / 2 + 1 ) . ' output equals the page' );
}

# Given the example, when run, then every output line equals the marked document block.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my @blocks = $page =~ / \Q$marker\E \n+ ```text \n (.*?) ^ ``` $ /msgx;
is( scalar @blocks, 1, 'exactly one marked expected output block' );
ok( length( $blocks[0] // q{} ), 'expected output is nonempty' );
open my $child, '-|', $^X, '-I', "$root/perl/lib", "$root/perl/examples/example.pl"
    or croak "cannot run example: $!";
my @actual = <$child>;
close $child;
is( $?, 0, 'example exits successfully' );
my @expected = split /(?<=\n)/x, $blocks[0] // q{};
is( scalar @actual, scalar @expected, 'output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}
done_testing;
1;
