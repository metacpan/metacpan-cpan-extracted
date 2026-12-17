package main;

use strict;
use warnings;

use Test2::V0;
use Carp         qw( croak );
use Cwd          qw( abs_path );
use English      qw( -no_match_vars );
use File::Find   qw( find );
use File::Spec   ();
use File::Temp   qw( tempfile );
use FindBin      qw( $Bin );
use Pod::Checker ();

use Math::RiceMath::CubicEos      ();
use Math::RiceMath::CubicEos::FFI ();

my $dist = abs_path "$Bin/..";
my $lib  = File::Spec->catdir( $dist, 'lib' );
my $main = File::Spec->catfile( $lib, 'Math', 'RiceMath', 'CubicEos.pm' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given distribution modules, when checked, then POD has no errors or warnings.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $File::Find::name if -f $_ && /[.]pm\z/xms },
    },
    $lib
);
ok scalar @modules, 'the distribution contains modules';
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($file);
    is $checker->num_errors,   0, "$file has no POD errors";
    is $checker->num_warnings, 0, "$file has no POD warnings";
}

# Given the main POD, when read, then the CPAN sections occur in order.
my $text = slurp($main);
my ($pod) = $text =~ /\n__END__\n(.*)\z/xms;
$pod //= q{};
my @sections = $pod =~ /^=head1[ ]([^\n]+)$/xmsg;
is \@sections,
    [
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
    ],
    'all 13 required sections appear in order';
like $pod, qr{https://justanyone[.]com}xms, 'POD includes the required licence link';

# Given exports, when indexed, then each has its own non-empty function entry.
my %entries = $pod =~ /^=head2[ ](\w+)\n(.*?)(?=^=head[12][ ]|^=cut|\z)/xmsg;
for my $name (@Math::RiceMath::CubicEos::EXPORT_OK) {
    ok exists $entries{$name} && $entries{$name} =~ /\S/xms, "$name has documentation";
}

# Given the SYNOPSIS, when extracted, then it is useful executable Perl.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1[ ])/xms;
$synopsis //= q{};
my $code = join q{}, map {s/^[ ]{4}//xmsr} grep {/^[ ]{4}/xms} split /(?<=\n)/xms, $synopsis;
like $code,   qr/use[ ]strict;/xms,                         'SYNOPSIS enables strict';
like $code,   qr/use[ ]warnings;/xms,                       'SYNOPSIS enables warnings';
like $code,   qr/use[ ]Math::RiceMath::CubicEos[ ]qw\(/xms, 'SYNOPSIS imports functions';
unlike $code, qr/\$VERSION/xms,            'SYNOPSIS does more than print the version';
like $code,   qr/\b(?:printf|print)\b/xms, 'SYNOPSIS prints results';

SKIP: {
    my $path  = eval { Math::RiceMath::CubicEos::FFI::find_library() };
    my $error = $EVAL_ERROR;
    if ( !defined $path ) {
        my $override = grep { defined $ENV{$_} && length $ENV{$_} }
            qw( RICEMATH_CUBICEOS_LIB RICEMATH_CUBIC_EOS_LIB );
        is $override, 0, 'an explicit native library path must resolve' or diag "$error";
        isa_ok $error, ['Math::RiceMath::CubicEos::Error::LibraryNotFound'];
        skip 'native library not installed', 2;
    }
    my ( $fh, $script ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$fh} $code or croak "Cannot write SYNOPSIS: $OS_ERROR";
    close $fh         or croak "Cannot close SYNOPSIS: $OS_ERROR";
    open my $out, '-|', $EXECUTABLE_NAME, '-I', $lib, $script
        or croak "Cannot run SYNOPSIS: $OS_ERROR";
    my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$out> };
    my $closed = close $out;
    ok $closed, 'SYNOPSIS exits successfully';
    like $output // q{}, qr/\S/xms, 'SYNOPSIS prints non-empty results';
}

# Given Changes, when read, then it includes the installed version.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok -f $changes, 'Changes exists';
( my $version = $Math::RiceMath::CubicEos::VERSION ) =~ s/\Av//xms;
like slurp($changes), qr/(?<![\d.])v?\Q$version\E(?![\d.])/xms, 'Changes names this version';

done_testing;

1;
