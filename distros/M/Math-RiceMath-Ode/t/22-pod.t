package main;
use strict;
use warnings;
use Carp qw(croak);
use File::Find;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Pod::Checker;
require Test2::V0;    # Runtime load keeps perl -c independent of test dependencies.
Test2::V0->import;

# This test runs in the repository and in an unpacked tarball.
my $root = File::Spec->catdir( $Bin,  q{..} );
my $lib  = File::Spec->catdir( $root, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Ode.pm) );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

my @modules;
File::Find::find(
    { wanted => sub { push @modules, $File::Find::name if /[.]pm\z/msx }, no_chdir => 1 }, $lib );

# Check 1: Pod::Checker finds no error and no warning.
for my $file ( sort @modules ) {
    my $out     = q{};
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $fh, '>', \$out or croak "Cannot open string: $!";
    $checker->parse_from_file( $file, $fh );
    close $fh or croak "Cannot close string: $!";
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "podchecker clean: $file" )
        or diag $out;
}

# Check 2: the 13 required sections, in order.
my $text   = read_text($main);
my @wanted = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
my @sections = $text =~ /^=head1[ ]+(.+?)[ ]*$/gmsx;
is( \@sections, \@wanted, 'the 13 =head1 sections are present, in order' );
like( $text, qr{https://justanyone[.]com}msx, 'the license section names justanyone.com' );

# Check 3: POD coverage of @EXPORT_OK.
require Math::RiceMath::Ode;
my %documented;
my @blocks = split /^=head2[ ]+/msx, $text;
shift @blocks;
for my $block (@blocks) {
    my ( $name, $body ) = split /\n/msx, $block, 2;
    $name =~ s/\s+\z//msx;
    $body =~ s/^=(?:head1|cut).*//msx;
    $documented{$name} = $body // q{};
}
for my $name ( sort @Math::RiceMath::Ode::EXPORT_OK ) {
    ok( exists $documented{$name} && $documented{$name} =~ /\S/msx, "documented: $name" );
}

# Check 4: the SYNOPSIS runs and prints something other than the version.
my ($synopsis) = $text =~ /^=head1[ ]+SYNOPSIS\n(.*?)^=head1/msx;

# The unindented Output paragraph ends the executable example.
($synopsis) = split /^\S/msx, $synopsis // q{}, 2;
my @code = ( $synopsis // q{} ) =~ /^[ ]{4}(.*)$/gmx;
my $code = join "\n", @code;
unlike( $code, qr/^\s*print\w*\s+.*\$VERSION/msx, 'the SYNOPSIS does not only print $VERSION' );
like( $code, qr/\buse\s+Math::RiceMath::Ode\b/msx, 'the SYNOPSIS loads the module' );

# An explicit override must run, so an invalid path fails instead of skipping.
my $have_lib = length( $ENV{RICEMATH_ODE_LIB} // q{} )
    || eval { Math::RiceMath::Ode::FFI::library_path() };
SKIP: {
    skip( 'no native library on this machine', 2 ) if !$have_lib;
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'synopsis.pl' );
    open my $out, '>', $file or croak "Cannot write $file: $!";
    print {$out} $code, "\n" or croak "Cannot print: $!";
    close $out or croak "Cannot close $file: $!";
    open my $pipe, '-|', $^X, "-I$lib", $file or croak "Cannot run $file: $!";
    my $result = do { local $/ = undef; <$pipe> }
        // q{};
    my $success = close $pipe;
    ok( $success,       'the SYNOPSIS exits 0' ) or diag($result);
    ok( length $result, 'the SYNOPSIS prints output' );
}

# Check 5: Changes mentions the current version.
my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -e $changes, 'Changes exists' );
( my $version = $Math::RiceMath::Ode::VERSION ) =~ s/\Av//msx;
like( read_text($changes), qr/\Q$version\E/msx, 'Changes mentions the version' );

done_testing();
1;
