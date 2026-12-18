package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use Cwd        qw(abs_path);
use File::Find qw(find);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin;
use Pod::Checker;
use Math::RiceMath::Mie      ();
use Math::RiceMath::Mie::FFI ();

my $dist = abs_path( File::Spec->catdir( $FindBin::Bin, '..' ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given the distribution modules, when Pod::Checker parses them, then no faults occur.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && /[.]pm\z/xms;
        },
    },
    $lib
);
ok( @modules >= 3, 'The distribution has its public and support modules' );
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($file);
    is( $checker->num_errors,   0, "$file has no POD errors" );
    is( $checker->num_warnings, 0, "$file has no POD warnings" );
}

# Given the main POD, when sections and exports are checked, then coverage is complete.
my $text = slurp( File::Spec->catfile( $lib, qw(Math RiceMath Mie.pm) ) );
my ($pod) = $text =~ /\n__END__\n(.*)/xms;
$pod //= q{};
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @headings = $pod =~ /^=head1[ ]([^\n]+)$/gxms;
is( \@headings, \@required, 'All 13 CPAN sections appear in order' );
like( $pod, qr{https://justanyone[.]com}xms, 'The POD links to the author home page' );
my %sections = $pod =~ /^=head2[ ](\w+)\n(.*?)(?=^=head[12]|^=cut|\z)/gxms;

for my $name (@Math::RiceMath::Mie::EXPORT_OK) {
    ok( exists $sections{$name}, "The POD has a heading for $name" );
    like( $sections{$name} // q{}, qr/\w/xms, "$name has documentation" );
}

# Given the SYNOPSIS, when run with Perl, then it prints results and exits successfully.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/xms;
my @code       = ( $synopsis // q{} ) =~ /^[ ]{4}([^\n]*)$/gxms;
my $code       = join "\n", @code;
like( $code, qr/use[ ]strict;/xms,                    'The SYNOPSIS enables strict' );
like( $code, qr/use[ ]warnings;/xms,                  'The SYNOPSIS enables warnings' );
like( $code, qr/use[ ]Math::RiceMath::Mie[ ]qw\(/xms, 'The SYNOPSIS imports functions' );
unlike( $code, qr/\$VERSION/xms, 'The SYNOPSIS does not just print the version' );
my @calls = grep { $code =~ /\b\Q$_\E\s*\(/xms } @Math::RiceMath::Mie::EXPORT_OK;
ok( @calls >= 2, 'The SYNOPSIS calls representative functions' );
my $native = eval { Math::RiceMath::Mie::FFI::library_path() };
SKIP: {
    skip 'No native library on this machine', 2
        if !defined $native && !( $ENV{RICEMATH_MIE_LIB} // q{} );
    check_program( $code, 'The extracted SYNOPSIS' );
}

sub check_program {
    my ( $program, $label ) = @_;
    my ( $handle,  $file )  = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$handle} $program, "\n" or croak "Cannot write SYNOPSIS: $!";
    close $handle or croak "Cannot close SYNOPSIS: $!";
    open my $pipe, '-|', $^X, "-I$lib", $file or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$pipe> };
    ok( close($pipe), "$label exits with zero" );
    like( $output // q{}, qr/\S/xms, "$label prints results" );
    return;
}

# Given Changes, when the current version is checked, then its release is recorded.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes is shipped' );
( my $version = $Math::RiceMath::Mie::VERSION ) =~ s/\Av//xms;
like(
    -f $changes ? slurp($changes) : q{},
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/xms,
    'Changes mentions the current version'
);

done_testing();

1;
