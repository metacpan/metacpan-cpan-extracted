package main;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
require Test2::V0;    # Runtime load keeps perl -c independent of test dependencies.
Test2::V0->import;

# Skip when the tests run from an unpacked tarball.
if ( !-e File::Spec->catfile( $Bin, q{..}, q{..}, '.git' ) ) {
    plan( skip_all => 'repository checkout required' );
}

my $root = File::Spec->catdir( $Bin, q{..}, q{..} );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

# Run Perl source in a fresh interpreter and return its output.
sub run_source {
    my ($source) = @_;
    my $dir      = tempdir( CLEANUP => 1 );
    my $file     = File::Spec->catfile( $dir, 'page.pl' );
    open my $out, '>', $file or croak "Cannot write $file: $!";
    print {$out} $source or croak "Cannot write source: $!";
    close $out           or croak "Cannot close $file: $!";
    open my $run, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $file
        or croak "Cannot run page example: $!";
    my $text = do { local $/ = undef; <$run> };
    my $ok   = close $run;
    return ( $ok, $text // q{} );
}

my $page   = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my ($head) = split /^\#\#\ Technical\ notes/msx, $page, 2;

# Given docs/perl.md, when read, then each public function has a section with every part.
my @names = $head =~ /^\#\#\#\ `(\w+)`$/gmsx;
is( scalar @names, 30, 'thirty function sections' );
for my $name (@names) {
    my ($body) = $head =~ /^\#\#\#\ `\Q$name\E`\n(.*?)(?=^\#\#\#\ |^\#\#\ )/msx;
    for my $part (
        '**In plain words:**', '**Call:**',    '**Inputs:**', '**Result:**',
        '**Errors:**',         '**Example:**', '**Method:**'
        )
    {
        ok( index( $body // q{}, $part ) >= 0, "$name has $part" );
    }
}

# Given the examples, when run with the binding, then their output equals the page.
my $ffi = eval { require FFI::Platypus; 1 };
my $lib = $ENV{RICEMATH_ODE_LIB}
    // File::Spec->catfile( $root, 'target', 'release', 'libricemath_ode_capi.so' );
SKIP: {
    skip( 'FFI::Platypus is not installed',  1 ) if !$ffi;
    skip( 'the shared library is not built', 1 ) if !-e $lib;
    my ($prelude) = $head =~ /<!--\ examples\ prelude\ -->\n```perl\n(.*?)^```$/msx;
    my $body      = qr/((?:(?!```).)*?)^```/msx;
    my @pairs     = $head =~ /```perl\n$body\n\n```text\n$body/gmsx;
    my $count     = 0;
    while ( my ( $code, $want ) = splice @pairs, 0, 2 ) {
        next if $code =~ /\Apackage\ main;/msx;    # checked by 20-docs.t
        my $source = $code =~ /\Ause\ strict;/msx ? $code : "$prelude\n{\n$code\n}\n1;\n";
        my ( $ok, $got ) = run_source($source);
        ok( $ok, 'example exits successfully' );
        is( $got, $want, 'example output equals the page' );
        $count++;
    }
    is( $count, 31, 'thirty function examples and one error program' );
}
done_testing();
1;
