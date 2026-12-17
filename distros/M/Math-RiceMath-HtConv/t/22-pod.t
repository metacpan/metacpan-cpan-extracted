package main;
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use File::Temp             qw(tempfile);
use FindBin                qw($Bin);
use Pod::Checker           ();
use Math::RiceMath::HtConv ();
require Test2::V0;
Test2::V0->import();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

my $dist = File::Spec->catdir( $Bin,  '..' );
my $lib  = File::Spec->catdir( $dist, 'lib' );
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && /[.]pm\z/xms;
        }
    },
    $lib
);

# Given all installed modules, when POD is checked, then errors and warnings are absent.
ok( scalar @modules, 'distribution contains modules' );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($path);
    is( $checker->num_errors(),   0, "$path POD errors" );
    is( $checker->num_warnings(), 0, "$path POD warnings" );
}

my $text = read_text( File::Spec->catfile( $lib, 'Math', 'RiceMath', 'HtConv.pm' ) );
my ( undef, $pod ) = split /^__DATA__\n/xms, $text, 2;
$pod //= q{};
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
my @sections = $pod =~ /^=head1[ ]([^\n]+)$/xmsg;

# Given module POD, when headings and exports are checked, then all have documentation.
is( \@sections, \@required, 'all 13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}xms, 'copyright includes owner website' );
for my $name (@Math::RiceMath::HtConv::EXPORT_OK) {
    like(
        $pod,
        qr/^=head2[ ][^\n]*\b\Q$name\E\b[^\n]*\n\s*[^\s=][^\n]* /xms,
        "$name has a nonempty function section"
    );
}
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1|\z)/xms;
$synopsis //= q{};
my @code    = $synopsis =~ /^ [ ]([^\n]*)$/xmsg;
my $program = join "\n", @code;
like( $program, qr/use[ ]strict;/xms,   'SYNOPSIS enables strict' );
like( $program, qr/use[ ]warnings;/xms, 'SYNOPSIS enables warnings' );
my @calls = grep { $program =~ /\b\Q$_\E\s*\(/xms } @Math::RiceMath::HtConv::EXPORT_OK;
ok( @calls >= 2, 'SYNOPSIS calls representative functions, not just VERSION' );

# Given the extracted SYNOPSIS and a native library, when executed, then it prints results.
my $library  = eval { Math::RiceMath::HtConv::library_path() };
my $error    = $@;
my $explicit = length( $ENV{RICEMATH_HTCONV_LIB} // q{} )
    || length( $ENV{RICEMATH_HT_CONV_LIB} // q{} );
my $missing = ref $error && $error->isa('Math::RiceMath::HtConv::Error::LibraryNotFound');
SKIP: {
    skip( 'native library is not installed', 2 ) if !$explicit && $missing;
    ok( defined $library, 'native library resolves' ) or diag("$error");
    my ( $fh, $path ) = tempfile( 'htconv-synopsis-XXXXXX', TMPDIR => 1, UNLINK => 1 );
    print {$fh} "$program\n";
    close $fh or croak "Cannot close $path: $!";
    open my $run, '-|', $^X, "-I$lib", $path or croak "Cannot execute SYNOPSIS: $!";
    my $output  = do { local $/ = undef; <$run> };
    my $success = close $run;
    ok( $success && defined $output && $output =~ /\S/xms, 'SYNOPSIS exits 0 and prints results' );
}

# Given Changes, when read in either distribution layout, then it names this version.
my $changes_path = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes_path, 'Changes exists' );
my $changes = read_text($changes_path);
my $version = $Math::RiceMath::HtConv::VERSION;
$version =~ s/\Av//xms;
like( $changes, qr/(?<![\d.])v?\Q$version\E(?![\d.])/xms, 'Changes names current version' );
done_testing();
1;
