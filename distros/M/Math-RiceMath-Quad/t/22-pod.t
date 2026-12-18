package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Cwd  qw(abs_path);
use File::Find;
use File::Spec;
use File::Temp;
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";
use RiceMathProbe;

BEGIN {
    my $why = RiceMathProbe::missing_platypus();
    plan( skip_all => $why ) if $why;
}
use Math::RiceMath::Quad;
use Pod::Checker;

# Resolve paths from the test, including in an unpacked distribution outside the repository.
my $root = abs_path( File::Spec->catdir( $Bin, File::Spec->updir ) );
my $lib  = File::Spec->catdir( $root, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Quad.pm) );

sub read_text {
    my ($path) = @_;
    open my $fh, '<:raw', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

sub check_modules {
    my @modules;
    File::Find::find( { wanted => sub { push @modules, $_ if m{[.]pm\z}msx }, no_chdir => 1 },
        $lib );
    ok( scalar @modules, 'lib/ contains modules' );
    for my $file ( sort @modules ) {
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or croak "devnull: $!";
        $checker->parse_from_file( $file, $null );
        close $null or croak "close devnull: $!";
        is( $checker->num_errors,   0, "$file has 0 POD errors" );
        is( $checker->num_warnings, 0, "$file has 0 POD warnings" );
    }
    return;
}

sub check_sections {
    my ($pod) = @_;
    my @required = (
        'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE',
    );
    my @found = $pod =~ m{^=head1[ ]+([^\n]+)$}gmsx;
    is( \@found, \@required, 'The 13 =head1 sections exist in order' );
    like( $pod, qr{https://justanyone[.]com}msx, 'POD links to justanyone.com' );
    my ($description) = $pod =~ m{^=head1[ ]DESCRIPTION\n(.*?)^=head1[ ]}msx;
    like( $description, qr{C<ricemath-quad-capi>}msx,
        'DESCRIPTION names the native library correctly' );
    like(
        $pod,
        qr{Tolerances[ ]must[ ]be[ ]finite[ ]and[ ]nonnegative}msx,
        'POD gives the tolerance domain'
    );
    like(
        $pod,
        qr{C<max_evaluations>[ ]must[ ]be[ ]at[ ]least[ ]1}msx,
        'POD gives the evaluation budget domain'
    );
    like(
        $pod,
        qr{epsabs[ ]=[ ]0.*?max\(50[ ]\*[ ]EPSILON,[ ]0[.]5e-28\)}msx,
        'POD gives the relative tolerance floor for zero absolute tolerance'
    );
    my ($functions) = $pod =~ m{^=head1[ ]FUNCTIONS\n(.*?)^=head1[ ]}msx;
    my %body = ( $functions // q{} ) =~ m{^=head2[ ]+(\w+)\n(.*?)(?=^=head2|\z)}gmsx;
    ok( scalar @Math::RiceMath::Quad::EXPORT_OK, 'EXPORT_OK is not empty' );

    for my $name (@Math::RiceMath::Quad::EXPORT_OK) {
        my $section = $body{$name} // q{};
        like( $section, qr{\w}msx,               "=head2 $name has documentation" );
        like( $section, qr{Call\s+form:}msx,     "$name has a call form" );
        like( $section, qr{Example:\s+use\b}msx, "$name has a usage example" );
    }
    return;
}

sub run_example {
    my ($code) = @_;
    my $dir    = File::Temp->newdir;
    my $script = File::Spec->catfile( $dir->dirname, 'synopsis.pl' );
    open my $out, '>', $script or croak "$script: $!";
    print {$out} $code, "\n" or croak "write $script: $!";
    close $out or croak "close $script: $!";
    open my $child, '-|', $^X, '-I', $lib, $script or croak "run synopsis: $!";
    my $output = do { local $/ = undef; <$child> };
    ok( close($child), 'The extracted SYNOPSIS exits 0' );
    like( $output, qr{\S}msx,                         'The SYNOPSIS prints non-empty output' );
    like( $output, qr{^qags:[ ]0[.]333333333333$}msx, 'SYNOPSIS prints the adaptive result' );
    like(
        $output,
        qr{^gauss_legendre:[ ]0[.]333333333333$}msx,
        'SYNOPSIS prints the fixed rule result'
    );
    like( $output, qr{^trapezoid:[ ]22$}msx, 'SYNOPSIS prints the sampled result' );
    return;
}

sub check_synopsis {
    my ($pod)      = @_;
    my ($synopsis) = $pod =~ m{^=head1[ ]SYNOPSIS\n(.*?)^=head1[ ]}msx;
    my $code       = $synopsis // q{};
    $code =~ s{^[ ]{4}}{}gmsx;
    like( $code, qr{^use[ ]strict;}msx,   'SYNOPSIS enables strict' );
    like( $code, qr{^use[ ]warnings;}msx, 'SYNOPSIS enables warnings' );
    unlike(
        $code,
        qr{\$ (?:Math::RiceMath::Quad::)? VERSION\b}msx,
        'SYNOPSIS does not just print VERSION'
    );
    like( $code, qr{\bqags\s*\(}msx, 'SYNOPSIS calls an integration function' );
    my $found = eval { Math::RiceMath::Quad::FFI::find_library() };
SKIP: {
        skip( 'native library not present: build it or set RICEMATH_QUAD_LIB', 5 ) if !$found;
        run_example($code);
    }
    return;
}

# Given all lib/ modules, when Pod::Checker runs, then errors and warnings are zero.
subtest 'Module POD syntax' => \&check_modules;
my $text = read_text($main);
my ( undef, $pod ) = split /^__END__\n/msx, $text, 2;

# Given the POD and EXPORT_OK, when inspected, then sections and function notes are complete.
subtest 'CPAN sections and export coverage' => sub { check_sections($pod); };

# Given the actual SYNOPSIS, when run with this Perl and native library, then it prints results.
subtest 'Runnable SYNOPSIS' => sub { check_synopsis($pod); };

# Given Changes, when inspected, then it names the current module version.
my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists' );
( my $version = $Math::RiceMath::Quad::VERSION ) =~ s{\Av}{}msx;
like( -f $changes ? read_text($changes) : q{},
    qr{\bv?\Q$version\E\b}msx, "Changes mentions $version" );
done_testing;
1;
