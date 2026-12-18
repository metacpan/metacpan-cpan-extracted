package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/../lib";
use File::Find;
use File::Spec;
use File::Temp qw(tempfile);
use Pod::Checker;
use lib "$Bin/lib";
use Native;
BEGIN { Native::skip_all_without_library() }
use Math::RiceMath::EnergyBasic ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

my $dist = File::Spec->rel2abs("$Bin/..");
my $lib  = "$dist/lib";

# Given all modules, when POD is checked, then there are no errors or warnings.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $File::Find::name if -f $File::Find::name && /[.]pm\z/xms }
    },
    $lib
);
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    my ( $sink, $sink_path ) = tempfile( UNLINK => 1 );
    $checker->parse_from_file( $path, $sink );
    close $sink or croak "Cannot close POD diagnostics: $!";
    is( $checker->num_errors,   0, "$path has no POD errors" )   or diag read_text($sink_path);
    is( $checker->num_warnings, 0, "$path has no POD warnings" ) or diag read_text($sink_path);
}
my $module = read_text("$lib/Math/RiceMath/EnergyBasic.pm");
my ($pod) = $module =~ m{^__END__\n(.*)\z}xms;
BAIL_OUT('module has no POD after __END__') if !defined $pod;

# Given the public module, when headings and exports are read, then all are documented.
my @headings = $pod =~ m{^=head1[ ]+([^\n]+)}xmsg;
is( \@headings,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    'the 13 CPAN sections are in order'
);
like( $pod, qr{https://justanyone[.]com}xms, 'author home page is present' );
my %documented;
while ( $pod =~ m{^=head2[ ]+([^\n]+)\n(.*?)(?=^=head[12]|^=cut|\z)}xmsg ) {
    my ( $names, $entry ) = ( $1, $2 );
    $documented{$_} = $entry =~ m{\w}xms for split m{[ ]/[ ]}xms, $names;
}
for my $name (@Math::RiceMath::EnergyBasic::EXPORT_OK) {
    ok( $documented{$name}, "$name has a nonempty function entry" );
}

# Given the SYNOPSIS, when run by Perl, then it prints calculated results.
my ($synopsis) = $pod =~ m{^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)}xms;
$synopsis //= q{};
my @code_lines = $synopsis =~ m{^[ ]{4}([^\n]*)}xmsg;
my $code       = join "\n", @code_lines;
like( $code, qr{use[ ]strict;}xms,                            'SYNOPSIS enables strict' );
like( $code, qr{use[ ]warnings;}xms,                          'SYNOPSIS enables warnings' );
like( $code, qr{use[ ]Math::RiceMath::EnergyBasic[ ]qw\(}xms, 'SYNOPSIS imports functions' );
unlike( $code, qr{\$VERSION|::VERSION}xms,
    'SYNOPSIS calculates values instead of printing VERSION' );
my $native   = eval { Math::RiceMath::EnergyBasic::FFI::find_library() };
my $error    = $@;
my $override = $ENV{RICEMATH_ENERGYBASIC_LIB} // $ENV{RICEMATH_ENERGY_BASIC_LIB};
my $bare
    = !$native
    && !defined $override
    && ref $error
    && $error->isa('Math::RiceMath::EnergyBasic::Error::LibraryNotFound');
SKIP: {
    skip 'no native library on this bare machine', 2 if $bare;
    my ( $script, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$script} "$code\n" or croak "Cannot write SYNOPSIS: $!";
    close $script             or croak "Cannot close SYNOPSIS: $!";
    open my $pipe, '-|', $^X, "-I$lib", $path or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$pipe> };
    close $pipe;
    is( $?, 0, 'SYNOPSIS exits successfully' );
    like( $output // q{}, qr{\S}xms, 'SYNOPSIS prints results' );
}

# Given Changes, when read, then it names the current version.
ok( -f "$dist/Changes", 'Changes is in the distribution' );
( my $plain = $Math::RiceMath::EnergyBasic::VERSION ) =~ s{\Av}{}xms;
like(
    read_text("$dist/Changes"),
    qr{(?<![\d.])v?\Q$plain\E(?![\d.])}xms,
    'Changes mentions the current version'
);
done_testing;
1;
