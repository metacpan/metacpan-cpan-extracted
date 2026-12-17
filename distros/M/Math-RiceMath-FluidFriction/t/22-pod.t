package main;

use strict;
use warnings;
use Carp qw(croak);
use File::Find;
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Pod::Checker;
use Test2::V0;
use Math::RiceMath::FluidFriction;
my $root = File::Spec->catdir( $Bin,  File::Spec->updir );
my $lib  = File::Spec->catdir( $root, 'lib' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

# Given all modules, when POD is checked, then no error or warning is allowed.
my @modules;
find( { no_chdir => 1, wanted => sub { push @modules, $File::Find::name if /[.]pm\z/xms } }, $lib );
ok( @modules >= 3, 'distribution modules found' );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($path);
    is( $checker->num_errors,   0, "$path: no POD errors" );
    is( $checker->num_warnings, 0, "$path: no POD warnings" );
}
my $text = read_text( File::Spec->catfile( $lib, qw(Math RiceMath FluidFriction.pm) ) );
my ($pod) = $text =~ m{^__END__\s*\n(.*)}xms;
$pod //= q{};

# Given the public POD, when headings are read, then CPAN sections are in order.
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @headings = $pod =~ m{^=head1[ \t]+([^\n]+)}gxms;
is( \@headings, \@required, 'all 13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}xms, 'author home page' );
for my $name (@Math::RiceMath::FluidFriction::EXPORT_OK) {
    like(
        $pod,
        qr{^=head2[ \t]+\Q$name\E\s*\n\s*\n(?![=])\S}xms,
        "$name has a heading and non-empty documentation"
    );
}

# Given SYNOPSIS, when run by Perl, then it prints calculation results.
my ($synopsis) = $pod =~ m{^=head1\s+SYNOPSIS\s*\n(.*?)^=head1}xms;
my @code       = ( $synopsis // q{} ) =~ m{^[ \t]+([^\n]*)}gxms;
my $code       = join "\n", @code;
ok( @code > 0, 'SYNOPSIS has a verbatim code block' );
like( $code, qr{use\s+strict\s*;}xms,   'SYNOPSIS enables strict' );
like( $code, qr{use\s+warnings\s*;}xms, 'SYNOPSIS enables warnings' );
unlike( $code, qr{\$VERSION}xms, 'SYNOPSIS does not just print VERSION' );
my $library = eval { Math::RiceMath::FluidFriction::FFI::library_path() };
my $error   = $@;
SKIP: {
    my $bare
        = !defined $ENV{RICEMATH_FLUID_FRICTION_LIB}
        && ref $error
        && $error->isa('Math::RiceMath::FluidFriction::Error::LibraryNotFound');
    skip 'no native library on this machine', 3 if $bare;
    ok( defined $library, 'native library found' ) or diag "$error";
    my ( $fh, $script ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$fh} $code, "\n" or croak "write SYNOPSIS: $!";
    close $fh or croak "close SYNOPSIS: $!";
    open my $child, '-|', $^X, "-I$lib", $script or croak "run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$child> };
    ok( close($child), 'SYNOPSIS exits successfully' );
    like( $output // q{}, qr{\d}xms, 'SYNOPSIS prints numeric output' );
}

# Given Changes, when read, then it records the current module version.
my $version = $Math::RiceMath::FluidFriction::VERSION;
$version =~ s/\Av//xms;
like( read_text( File::Spec->catfile( $root, 'Changes' ) ),
    qr{\bv?\Q$version\E\b}xms, 'Changes names the current version' );

done_testing;
1;
