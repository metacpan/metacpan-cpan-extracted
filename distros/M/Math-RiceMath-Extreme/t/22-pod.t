package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Find ();
use Cwd        qw(abs_path);
use FindBin    qw($Bin);
use Pod::Checker;
use Math::RiceMath::Extreme ();

my $lib = abs_path("$Bin/../lib");

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close $path: $!";
    return $text;
}

# Given all modules, when POD is checked, then no errors or warnings occur.
my @modules;
File::Find::find(
    { no_chdir => 1, wanted => sub { push @modules, $File::Find::name if /[.]pm\z/xms } }, $lib, );
ok( scalar @modules, 'modules found' );
for my $path ( sort @modules ) {
    my $diagnostics = q{};
    open my $sink, '>', \$diagnostics or croak $!;
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $path, $sink );
    close $sink or croak $!;
    is( $checker->num_errors,   0, "$path POD errors" );
    is( $checker->num_warnings, 0, "$path POD warnings" );
    diag $diagnostics if $checker->num_errors || $checker->num_warnings;
}

# Given the main POD, when inspected, then CPAN sections and all exports have bodies.
my $text = slurp("$lib/Math/RiceMath/Extreme.pm");
my ($pod) = $text =~ /\n__END__\n(.*)\z/xms;
$pod //= q{};
my @headings = $pod =~ /^=head1[ ]+([^\n]+)/xmsg;
is( \@headings,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    '13 CPAN sections in order'
);
like( $pod, qr{https://justanyone[.]com}xms, 'author home page' );
my %documented;

while ( $pod =~ /^=head2[ ]+([^\n]+)\n(.*?)(?=^=head[12]\b|^=cut\b|\z)/xmsg ) {
    my ( $names, $body ) = ( $1, $2 );
    $documented{$_} = $body for split m{[ ]/[ ]}xms, $names;
}
for my $name (@Math::RiceMath::Extreme::EXPORT_OK) {
    my $body = $documented{$name} // q{};
    like( $body, qr/\S/xms,                       "$name has a documentation heading" );
    like( $body, qr/[Cc]all:[ ]C<\Q$name\E\(/xms, "$name has a call form" );
    for my $part (qw(Inputs Returns Errors Example)) {
        like( $body, qr/\b\Q$part\E\b/xms, "$name documents $part" );
    }
}
my $number = $Math::RiceMath::Extreme::VERSION;
$number =~ s/\Av//xms;
like(
    slurp("$Bin/../Changes"),
    qr/(?<![\d.])v?\Q$number\E(?![\d.])/xms,
    'Changes names current version'
);

# Given the SYNOPSIS, when run as a separate script, then real calls print results.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/xms;
my $code = join q{}, map {s/^[ ]{4}//xmsr} grep {/^[ ]{4}/xms} split /(?<=\n)/xms, $synopsis // q{};
like( $code, qr/use[ ]strict;/xms,   'SYNOPSIS uses strict' );
like( $code, qr/use[ ]warnings;/xms, 'SYNOPSIS uses warnings' );
my @calls = grep { $code =~ /\b\Q$_\E\s*\(/xms } @Math::RiceMath::Extreme::EXPORT_OK;
ok( @calls >= 2 && @calls <= 3, 'SYNOPSIS calls two or three public functions' );
unlike( $code, qr/\$VERSION/xms, 'SYNOPSIS does not just print VERSION' );
subtest 'execute SYNOPSIS' => sub {
    my $path = eval { Math::RiceMath::Extreme::find_library() };
    if ( !$path && !length( $ENV{RICEMATH_EXTREME_LIB} // q{} ) ) {
        plan skip_all => 'native library not installed';
    }
    open my $pipe, '-|', $^X, "-I$lib", '-e', $code or croak "run SYNOPSIS: $!";
    local $/ = undef;
    my $output  = <$pipe>;
    my $success = close $pipe;
    ok( $success, 'SYNOPSIS exits zero' );
    like( $output // q{}, qr/\S/xms, 'SYNOPSIS prints results' );
    my ($expected) = $synopsis =~ /The[ ]output[ ]is:\n\n((?:[ ]{2}[^\n]*\n)+)/xms;
    ok( defined $expected, 'SYNOPSIS states its output' );
    $expected //= q{};
    $expected =~ s/^[ ]{2}//xmsg;
    is( $output, $expected, 'SYNOPSIS output equals the documented results' );
    done_testing;
};
done_testing;
1;
