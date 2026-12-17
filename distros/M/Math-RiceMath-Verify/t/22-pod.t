package main;

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use English    qw(-no_match_vars $EXECUTABLE_NAME $CHILD_ERROR $INPUT_RECORD_SEPARATOR);
use File::Find qw(find);
use File::Spec;
use File::Temp             qw(tempfile);
use FindBin                qw($Bin);
use Pod::Checker           ();
use Math::RiceMath::Verify ();
use Test2::V0;

my $dist = File::Spec->catdir( $Bin,  q{..} );
my $lib  = File::Spec->catdir( $dist, q{lib} );

sub slurp {
    my ($path) = @_;
    open my $input, q{<}, $path or croak "Cannot open $path: $!";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$input>;
    close $input or croak "Cannot close $path: $!";
    return $text;
}

# Given every library module, when POD is checked, then no errors or warnings occur.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $File::Find::name if -f && /[.]pm\z/msx },
    },
    $lib,
);
ok( scalar @modules, q{library modules found} );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($path);
    is( $checker->num_errors,   0, "$path has no POD errors" );
    is( $checker->num_warnings, 0, "$path has no POD warnings" );
}

# Given the main POD, when headings are read, then standard sections are in order.
my $module = slurp( File::Spec->catfile( $lib, qw(Math RiceMath Verify.pm) ) );
my ($pod) = $module =~ /^__END__\n(.*)\z/msx;
ok( defined $pod, q{main module has POD after code} );
$pod //= q{};
my @headings = $pod =~ /^=head1[ ]([^\n]+)$/gmsx;
is( \@headings,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    q{all 13 CPAN sections occur in order}
);
like( $pod, qr{https://justanyone[.]com}msx, q{copyright site included} );

# Given each export, when its section is read, then it contains documentation.
my %sections = $pod =~ /^=head2[ ]([^\n]+)\n(.*?)(?=^=head[12]|^=cut)/gmsx;
for my $name (@Math::RiceMath::Verify::EXPORT_OK) {
    ok( ( $sections{$name} // q{} ) =~ /\S/msx, "$name has a non-empty function section" );
}

# Given the release history, when checked, then it names the current version.
my $changes = File::Spec->catfile( $dist, q{Changes} );
ok( -f $changes, q{Changes exists} );
my $version = $Math::RiceMath::Verify::VERSION;
$version =~ s/\Av//msx;
like(
    slurp($changes),
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/msx,
    q{Changes names the current version}
);

# Given the SYNOPSIS, when extracted, then it is a complete program with real calls.
my ($synopsis) = $pod                 =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/msx;
my ($code)     = ( $synopsis // q{} ) =~ /^((?:[ ]{4}[^\n]*\n)+)/msx;
$code //= q{};
$code =~ s/^[ ]{4}//gmsx;
like( $code, qr/use[ ]strict;/msx,                       q{SYNOPSIS uses strict} );
like( $code, qr/use[ ]warnings;/msx,                     q{SYNOPSIS uses warnings} );
like( $code, qr/use[ ]Math::RiceMath::Verify[ ]qw\(/msx, q{SYNOPSIS imports functions} );
unlike( $code, qr/\$VERSION/msx, q{SYNOPSIS does more than print the version} );
my @calls = grep { $code =~ /\b\Q$_\E[ ]*\(/msx } @Math::RiceMath::Verify::EXPORT_OK;
ok( @calls >= 2 && @calls <= 3, q{SYNOPSIS calls two or three public functions} );
my $library = eval { Math::RiceMath::Verify::library_path() };
SKIP: {
    if ( !defined $library ) {
        my $error = $@;
        croak $error
            if !ref $error || !$error->isa('Math::RiceMath::Verify::Error::LibraryNotFound');
        croak $error if length( $ENV{RICEMATH_VERIFY_LIB} // q{} );
        skip( q{native library is not installed}, 2 );
    }
    my ( $script, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$script} "$code\n" or croak "Cannot write SYNOPSIS: $!";
    close $script             or croak "Cannot close SYNOPSIS: $!";
    open my $run, q{-|}, $EXECUTABLE_NAME, "-I$lib", $path
        or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$run> };
    close $run;
    is( $CHILD_ERROR, 0, q{SYNOPSIS exits successfully} );
    like( $output // q{}, qr/\S/msx, q{SYNOPSIS prints results} );
}

done_testing();

1;
