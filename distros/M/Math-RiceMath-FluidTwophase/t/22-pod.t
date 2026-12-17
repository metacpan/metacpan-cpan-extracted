package main;
use strict;
use warnings;
use Carp           qw(croak);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Find     qw(find);
use File::Spec;
use File::Temp qw(tempfile);
use Pod::Checker;
use Test2::V0;
use Math::RiceMath::FluidTwophase::FFI;

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "cannot open $path: $!";
    my $text = do { local $/ = undef; <$handle> };
    close $handle or croak "cannot close $path: $!";
    return $text;
}
local $SIG{ALRM} = sub { croak 'POD checks exceeded 45 seconds' };
alarm 45;
my $dist  = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $lib   = File::Spec->catdir( $dist, 'lib' );
my $main  = File::Spec->catfile( $lib, 'Math', 'RiceMath', 'FluidTwophase.pm' );
my ($pod) = read_text($main) =~ / ^ __END__ \n (.*) /msx;
my @modules;
find( { wanted => sub { push @modules, $File::Find::name if / \.pm \z /x }, no_chdir => 1 }, $lib );

for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($file);
    is( $checker->num_errors,   0, "$file has no POD errors" );
    is( $checker->num_warnings, 0, "$file has no POD warnings" );
}
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
my @headings = $pod =~ / ^ =head1 [ ] ([^\n]+) /mgx;
is( \@headings, \@required, 'all 13 CPAN sections appear in order' );
like( $pod, qr{https://justanyone[.]com}x, 'copyright includes the required website' );
my $missing = dies { Math::RiceMath::FluidTwophase::FFI::find_library() };
if ($missing) {
    croak $missing
        if $ENV{RICEMATH_FLUIDTWOPHASE_LIB}
        || $ENV{RICEMATH_FLUID_TWOPHASE_LIB};
    isa_ok( $missing, ['Math::RiceMath::FluidTwophase::Error::LibraryNotFound'] );
    local *Math::RiceMath::FluidTwophase::FFI::load   = sub {return};
    local *Math::RiceMath::FluidTwophase::FFI::attach = sub {return};
    require Math::RiceMath::FluidTwophase;
}
require Math::RiceMath::FluidTwophase;
my %entries = $pod =~ / ^ =head2 [ ] (\w+) \n (.*?) (?= ^ =head[12] | ^ =cut | \z ) /msgx;
for my $name (@Math::RiceMath::FluidTwophase::EXPORT_OK) {
    like( $entries{$name} // q{}, qr/\S/x, "$name has nonempty head2 documentation" );
}
my $version = $Math::RiceMath::FluidTwophase::VERSION;
$version =~ s/ \A v //x;
like( read_text("$dist/Changes"), qr/(?<![\d.])v?\Q$version\E(?![\d.])/x, 'Changes version' );
my ($synopsis) = $pod =~ / ^ =head1 [ ] SYNOPSIS \n (.*?) (?= ^ =head1 ) /msx;
my @code       = ( $synopsis // q{} ) =~ / ^ [ ]{4} ([^\n]*) /mgx;
my $code       = join "\n", @code;
unlike( $code, qr/\$VERSION/x, 'synopsis does not just print VERSION' );
SKIP: {
    skip 'native library is not installed on this machine', 2 if $missing;
    my ( $out, $file ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$out} $code, "\n";
    close $out or croak "cannot close synopsis: $!";
    open my $run, '-|', $^X, '-I', $lib, $file or croak "cannot run synopsis: $!";
    my $output = do { local $/ = undef; <$run> };
    close $run;
    is( $?, 0, 'extracted synopsis exits successfully' );
    like( $output // q{}, qr/\S/x, 'extracted synopsis prints results' );
}
alarm 0;
done_testing;
1;
