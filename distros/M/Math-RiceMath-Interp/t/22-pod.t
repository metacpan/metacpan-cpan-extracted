package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Find;
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Pod::Checker;
use lib "$Bin/../lib";
use Math::RiceMath::Interp ();

my $root = File::Spec->catdir( $Bin,  File::Spec->updir );
my $lib  = File::Spec->catdir( $root, 'lib' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "$path: $!";
    return $text;
}

my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f && /[.]pm\z/msx;
            return;
        },
    },
    $lib
);
ok( scalar @modules, 'found modules under lib' );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $path, File::Spec->devnull );
    is( $checker->num_errors,   0, "$path has no POD errors" );
    is( $checker->num_warnings, 0, "$path has no POD warnings" );
}

my $module = File::Spec->catfile( $lib, qw(Math RiceMath Interp.pm) );
my $text   = read_text($module);
my ($pod)  = $text =~ / ^__END__ \s* \n (.*) /msx;
$pod //= q{};
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
my @headings = $pod =~ /^=head1\s+([^\n]+)\n/gmsx;
is( \@headings, \@required, 'all 13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}msx, 'license links to justanyone.com' );

for my $name (@Math::RiceMath::Interp::EXPORT_OK) {
    my ($body) = $pod =~ /^=head2[ ]\Q$name\E\s*\n(.*?)(?=^=head[12]|^=cut|\z)/msx;
    like( $body // q{}, qr/\S/msx, "$name has a non-empty function section" );
}

my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\s*\n(.*?)(?=^=head1|\z)/msx;
my $code       = join q{}, map {s/^ [ ]{4}//msxr} grep {/^[ ]{4}\S|^[ ]{4}\s*$/msx}
    split /(?<=\n)/msx, $synopsis // q{};
like(
    $code,
    qr/use[ ]strict;.*use[ ]warnings;.*use[ ]Math::RiceMath::Interp/msx,
    'SYNOPSIS is a self-contained Perl program'
);
unlike( $code, qr/\$VERSION/msx, 'SYNOPSIS does not just print VERSION' );

SKIP: {
    my $available = eval { Math::RiceMath::Interp::FFI::find_library() };
    skip 'no native library on this machine', 2
        if !$available && !length( $ENV{RICEMATH_INTERP_LIB} // q{} );
    my ( $script, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$script} $code or croak $!;
    close $script         or croak $!;
    open my $output, '-|', $^X, "-I$lib", $path or croak $!;
    my $printed = do { local $/ = undef; <$output> };
    ok( close($output), 'extracted SYNOPSIS exits successfully' );
    like( $printed // q{}, qr/\S/msx, 'extracted SYNOPSIS prints results' );
}

my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists' );
( my $version = $Math::RiceMath::Interp::VERSION ) =~ s/\Av//msx;
like(
    read_text($changes),
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/msx,
    'Changes names the current version'
);
done_testing;

1;
