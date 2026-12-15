package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Find qw(find);
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Pod::Checker;
use lib "$Bin/../lib";
use Math::RiceMath::Dimensional ();

sub read_text {
    my ($path) = @_;
    open my $in, '<:encoding(UTF-8)', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$in>;
    close $in or croak "Cannot close $path: $!";
    return $text;
}
my $lib      = "$Bin/../lib";
my $pod      = read_text("$lib/Math/RiceMath/Dimensional.pm");
my @sections = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);

# Given modules, when POD is checked, then every module has no errors or warnings.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $_ if /[.]pm\z/x && -f $_ }
    },
    $lib
);
ok( scalar @modules, 'module inventory is not empty' );
for my $file ( sort @modules ) {
    my $diagnostics = q{};
    open my $out, '>', \$diagnostics or croak "Cannot capture POD diagnostics: $!";
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $file, $out );
    close $out or croak "Cannot close POD diagnostics: $!";
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "$file POD" )
        or diag $diagnostics;
    my $text = read_text($file);

    for my $section (qw(NAME SYNOPSIS DESCRIPTION AUTHOR)) {
        like( $text, qr/^=head1[ ]\Q$section\E\s*$/mx, "$file has $section" );
    }
    like( $text, qr/^=head1[ ](?:COPYRIGHT[ ]AND[ ])?LICENSE\s*$/mx, "$file has license terms" );
}

# Given the API, when POD is read, then ordered sections and exports have documentation.
my @actual = $pod =~ /^=head1[ ]([^\n]+)/gmx;
is( \@actual, \@sections, 'all thirteen standard sections appear in order' );
like( $pod, qr{https://justanyone[.]com}x, 'author home page is included' );
my %entries = $pod =~ /^=head2[ ]([^\n]+)\n(.*?)(?=^=head[12]|^=cut|\z)/gmsx;
for my $module (@Math::RiceMath::Dimensional::EXPORT_OK) {
    like( $entries{$module} // q{}, qr/\S/x, "$module has documentation" );
    next if !$module->can('import');
    my $names = do {
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Read each loaded module's export inventory.
        [ @{ $module . '::EXPORT_OK' } ];
    };
    for my $name ( @{$names} ) {
        like( $entries{$name} // q{}, qr/\S/x, "$module function $name has documentation" );
    }
}

# Given SYNOPSIS, when executed, then it prints calculation results.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/msx;
my @lines      = ( $synopsis // q{} ) =~ /^[ ]([^\n]*)(?:\n|\z)/gmx;
my $code       = join "\n", @lines;
unlike( $code, qr/\$VERSION/x, 'example calculates values rather than printing VERSION' );
my ( $script, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
print {$script} $code or croak "Cannot write synopsis: $!";
close $script         or croak "Cannot close synopsis: $!";
open my $run, '-|', $^X, "-I$lib", $path or croak "Cannot run synopsis: $!";
my $output = do { local $/ = undef; <$run> };
ok( close($run), 'synopsis exits zero' );
is( $output, "Re: 12\nPr: 1.5\n", 'documented calculation results' );

# Given Changes, when read, then it includes the current version.
my $version = $Math::RiceMath::Dimensional::VERSION;
$version =~ s/\Av//x;
like( read_text("$Bin/../Changes"), qr/(?<![\d.])v?\Q$version\E(?![\d.])/x, 'Changes version' );
done_testing;
1;
