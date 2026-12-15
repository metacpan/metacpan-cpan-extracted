package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Find;
use File::Spec;
use FindBin;
use Pod::Checker;
use Math::RiceMath::Uncertain ();

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $lib  = File::Spec->catdir( $root,         'lib' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "cannot close $path: $!";
    return $text;
}

# Given the distribution modules, when POD is checked, then no diagnostics remain.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && /[.]pm\z/x;
        },
    },
    $lib
);
ok( @modules > 0, 'the distribution contains modules' );
for my $path ( sort @modules ) {
    my $diagnostics = q{};
    open my $sink, '>', \$diagnostics or croak "cannot open diagnostic buffer: $!";
    my $checker = Pod::Checker->new( -warnings => 1 );
    $checker->parse_from_file( $path, $sink );
    close $sink or croak "cannot close diagnostic buffer: $!";
    is( $checker->num_errors(),   0, "$path has zero POD errors" )   or diag $diagnostics;
    is( $checker->num_warnings(), 0, "$path has zero POD warnings" ) or diag $diagnostics;
    my $text     = slurp($path);
    my @sections = qw(NAME SYNOPSIS DESCRIPTION AUTHOR LICENSE);
    pop @sections if $path eq File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Uncertain.pm' );
    like( $text, qr{^=head1\h+\Q$_\E\h*$}mx, "$path has $_" ) for @sections;
}

# Given the main POD, when headings and exports are read, then coverage is complete.
my $main = slurp( File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Uncertain.pm' ) );
my ($pod) = $main =~ /__END__\s*(.*)\z/msx;
ok( defined $pod, 'main module has POD after its code' );
$pod //= q{};
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @headings = $pod =~ /^=head1\h+(.+?)\h*$/mgx;
is( \@headings, \@required, 'all required CPAN sections occur once in order' );
like( $pod, qr{https://justanyone[.]com}x, 'POD links to the author home page' );

for my $name (@Math::RiceMath::Uncertain::EXPORT_OK) {
    my ($body) = $pod =~ /^=head2\h+\Q$name\E\h*\n(.*?)(?=^=head[12]\b|^=cut\b|\z)/msgx;
    like( $body // q{}, qr{\S}x, "export $name has a non-empty POD section" );
}

# Given the SYNOPSIS, when its first verbatim block runs, then it prints results.
my ($synopsis) = $pod                 =~ /^=head1\h+SYNOPSIS\h*\n(.*?)(?=^=head1\b)/msgx;
my ($program)  = ( $synopsis // q{} ) =~ /((?:^[\t ]+[^\n]*\n|^\n)+)/mx;
$program //= q{};
like( $program, qr{use\h+strict\s*;}x,                     'SYNOPSIS enables strict' );
like( $program, qr{use\h+warnings\s*;}x,                   'SYNOPSIS enables warnings' );
like( $program, qr{use\h+Math::RiceMath::Uncertain\h+qw}x, 'SYNOPSIS imports the API' );
unlike( $program, qr{\$VERSION|::VERSION}x, 'SYNOPSIS calculates instead of printing VERSION' );
open my $pipe, '-|', $^X, "-I$lib", '-e', $program or croak "cannot run SYNOPSIS: $!";
my $output = do { local $/ = undef; <$pipe> };
ok( close($pipe), 'SYNOPSIS exits with status zero' );
like( $output // q{}, qr{\S}x, 'SYNOPSIS prints results' );

# Given Changes, when the current version is read, then its release is present.
my $changes_path = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes_path, 'Changes exists' );
my $changes = slurp($changes_path);
my $version = $Math::RiceMath::Uncertain::VERSION =~ s/\Av//xr;
like( $changes, qr{^v?\Q$version\E(?:\h|$)}mx, 'Changes includes the current version' );

done_testing;

1;
