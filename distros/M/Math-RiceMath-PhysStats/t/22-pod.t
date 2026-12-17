package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use autodie    qw(open);
use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);
use Pod::Checker;
use Math::RiceMath::PhysStats ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path;
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close $path: $!";
    return $text;
}

my $lib = File::Spec->rel2abs("$Bin/../lib");

# Given all installed modules, when POD is checked, then there are no errors or warnings.
my @modules;
find(
    {   wanted   => sub { push @modules, $File::Find::name if -f $_ && /[.]pm\z/xms; },
        no_chdir => 1,
    },
    $lib,
);
ok( scalar @modules, 'modules found in the distribution' );
for my $path ( sort @modules ) {
    my $messages = q{};
    open my $sink, '>', \$messages;
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $path, $sink );
    close $sink or croak "close POD diagnostics: $!";
    is( $checker->num_errors,   0, "$path has no POD errors" );
    is( $checker->num_warnings, 0, "$path has no POD warnings" );
    diag($messages) if $checker->num_errors || $checker->num_warnings;
}

# Given the public module, when headings are read, then CPAN sections and exports are complete.
my $text = read_text("$lib/Math/RiceMath/PhysStats.pm");
my ($pod) = $text =~ /^__END__\s*\n(.*)/xms;
$pod //= q{};
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @sections = $pod =~ /^=head1[ ]([^\n]+)$/xmsg;
is( \@sections, \@required, 'all 13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}xms, 'author home page' );
my %functions = $pod =~ /^=head2[ ](\w+)\s*\n(.*?)(?=^=head[12]\b|^=cut\b|\z)/xmsg;

for my $name (@Math::RiceMath::PhysStats::EXPORT_OK) {
    ok( defined $functions{$name} && $functions{$name} =~ /\S/xms,
        "$name has its own non-empty documentation" );
}

# Given the SYNOPSIS, when run by Perl, then it prints numerical results and exits successfully.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\s*\n(.*?)(?=^=head1\b|\z)/xms;
my $code       = join q{}, map {s/^    //xmsr}
    grep {/^    /xms} split /(?<=\n)/xms, $synopsis // q{};
unlike( $code, qr/\bVERSION\b/xms, 'SYNOPSIS does more than print the version' );
my $path  = eval { Math::RiceMath::PhysStats::FFI::library_path() };
my $error = $@;
SKIP: {
    if (   !$path
        && !$ENV{RICEMATH_PHYSSTATS_LIB}
        && !$ENV{RICEMATH_PHYS_STATS_LIB}
        && ref $error
        && $error->isa('Math::RiceMath::PhysStats::Error::LibraryNotFound') )
    {
        skip( 'native library is not installed on this machine', 2 );
    }
    local $SIG{ALRM} = sub { croak 'SYNOPSIS exceeded 10 seconds' };
    alarm 10;
    open my $child, '-|', $^X, "-I$lib", '-e', $code;
    my $output = do { local $/ = undef; <$child> };
    my $closed = close $child;
    my $status = $?;
    alarm 0;
    ok( $closed && $status == 0, 'extracted SYNOPSIS exits successfully' );
    like( $output // q{}, qr/\d/xms, 'SYNOPSIS prints numerical output' );
}

# Given the release history, when the current version is checked, then Changes names it.
my $changes = "$Bin/../Changes";
ok( -f $changes, 'Changes exists in the distribution' );
my $version = $Math::RiceMath::PhysStats::VERSION =~ s/\Av//xmsr;
like(
    read_text($changes),
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/xms,
    'Changes mentions the current version'
);
done_testing();
1;
