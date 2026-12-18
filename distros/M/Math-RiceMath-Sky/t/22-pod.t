package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find ();
use File::Spec ();
use FindBin    ();
use Pod::Checker;
use Math::RiceMath::Sky;
use Math::RiceMath::Sky::FFI qw(find_library);

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $lib  = File::Spec->catdir( $root,         'lib' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

# Given the distribution modules, checking POD must find no errors or warnings.
my @modules;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $File::Find::name if -f $_ && /[.]pm\z/msx; },
    },
    $lib,
);
ok( @modules > 0, 'distribution contains modules' );
for my $path ( sort @modules ) {
    my $diagnostics = q{};
    open my $output, '>', \$diagnostics or croak "POD diagnostics: $!";
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $path, $output );
    close $output or croak "POD diagnostics: $!";
    is( $checker->num_errors,   0, "$path: zero POD errors" )   or diag $diagnostics;
    is( $checker->num_warnings, 0, "$path: zero POD warnings" ) or diag $diagnostics;
}

my $module = read_text( File::Spec->catfile( $lib, qw(Math RiceMath Sky.pm) ) );
my ( undef, $pod ) = split /^__END__\s*\n/msx, $module, 2;
$pod //= q{};
my @sections = $pod =~ /^=head1[ ]([^\n]+)$/gmsx;
is( \@sections,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE',
    ],
    'all 13 CPAN sections occur in order'
);
like( $pod, qr{https://justanyone[.]com}msx, 'POD links to the author site' );

# Given the public exports, each function must have its own nonempty POD section.
my %entries = $pod =~ /^=head2[ ](\w+)\n(.*?)(?=^=head[12][ ]|^=cut|\z)/gmsx;
for my $name (@Math::RiceMath::Sky::EXPORT_OK) {
    like( $entries{$name} // q{}, qr/\S/msx, "$name has a nonempty head2 section" );
}

my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1[ ])/msx;
my @code       = ( $synopsis // q{} ) =~ /^([ \t]+[^\n]*\n)/gmsx;
my $code       = join q{}, @code;
$code =~ s/^[ ]{4}//gmsx;
like( $code, qr/use[ ]strict;/msx,                    'SYNOPSIS uses strict' );
like( $code, qr/use[ ]warnings;/msx,                  'SYNOPSIS uses warnings' );
like( $code, qr/use[ ]Math::RiceMath::Sky[ ]qw\(/msx, 'SYNOPSIS imports functions' );
like( $code, qr/\bprint(?:f)?\b/msx,                  'SYNOPSIS prints results' );
unlike( $code, qr/\$ (?:Math::RiceMath::Sky::)? VERSION\b/msx, 'SYNOPSIS calculates results' );

# Given a native library, the extracted SYNOPSIS must run and print a result.
SKIP: {
    my $found = find_library();
    skip 'no native library on this machine', 2
        if !defined $found && !length( $ENV{RICEMATH_SKY_LIB} // q{} );
    open my $run, '-|', $^X, '-I' . $lib, '-e', $code or croak "run SYNOPSIS: $!";
    my $actual = do { local $/ = undef; <$run> };
    ok( close($run), 'extracted SYNOPSIS exits zero' );
    like( $actual // q{}, qr/\S/msx, 'extracted SYNOPSIS prints output' );
}

my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists in the distribution' );
( my $version = $Math::RiceMath::Sky::VERSION ) =~ s/\Av//msx;
like(
    read_text($changes),
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/msx,
    'Changes mentions the current version'
);

done_testing;

1;
