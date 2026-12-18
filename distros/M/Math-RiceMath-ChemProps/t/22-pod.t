package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Find ();
use File::Spec ();
use FindBin    ();
use Pod::Checker;
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::ChemProps ();

my $dist = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath ChemProps.pm) );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

# Given every module file, when Pod::Checker runs, then it finds 0 errors and 0 warnings.
my @modules;
File::Find::find(
    { wanted => sub { push @modules, $File::Find::name if /[.]pm\z/msx }, no_chdir => 1 }, $lib );
ok( scalar @modules, 'module files exist' );
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "devnull: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "close devnull: $!";
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ],
        "Pod::Checker is clean: $file" );
}

# Given the main module, when reading its POD, then the 13 sections appear in order.
my $text     = slurp($main);
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @heads = $text =~ /^=head1[ ](.+?)\s*$/gmsx;
is( \@heads, \@expected, 'the 13 =head1 sections are present in order' );
like( $text, qr{https://justanyone[.]com}msx, 'the license section names justanyone.com' );

# Given the exported names, when reading the POD, then each has a non-empty =head2 section.
my %body;
while ( $text =~ /^=head2[ ](\w+)\s*\n(.*?)(?=^=head[12]|^=cut|\z)/gmsx ) {
    $body{$1} = $2;
}
for my $name (@Math::RiceMath::ChemProps::EXPORT_OK) {
    ok( defined $body{$name} && $body{$name} =~ /\S/msx, "POD documents $name" );
}

# Given the SYNOPSIS code, when run with this Perl, then it exits 0 and prints text.
my ($synopsis) = $text =~ /^=head1[ ]SYNOPSIS\n(.*?)^=head1/msx;
ok( defined $synopsis, 'SYNOPSIS exists' );
my $code = q{};
for my $line ( split /(?<=\n)/msx, $synopsis // q{} ) {
    next if $line !~ /^[ ]{4}|^\n/msx;
    $line =~ s/^[ ]{4}//msx;
    $code .= $line;
}
unlike( $code, qr/^\s*print\w*\s+\$VERSION/msx, 'SYNOPSIS does not only print the version' );
like( $code, qr/use[ ]Math::RiceMath::ChemProps[ ]qw/msx, 'SYNOPSIS imports functions' );
my $native = 1;
if ( !$ENV{RICEMATH_CHEM_PROPS_LIB} ) {
    $native
        = eval { Math::RiceMath::ChemProps::is_inchikey('AAAAAAAAAAAAAA-BBBBBBBBBB-C'); 1 } ? 1 : 0;
}
SKIP: {
    skip 'no native library on this machine', 3 if !$native;
    my $script = File::Spec->catfile( File::Spec->tmpdir, "chemprops_synopsis_$$.pl" );
    open my $out, '>', $script or croak "$script: $!";
    print {$out} $code or croak "write $script: $!";
    close $out         or croak "close $script: $!";
    open my $run, '-|', $^X, '-I' . $lib, $script or croak "run: $!";
    my $got    = do { local $/ = undef; <$run> };
    my $closed = close $run;
    my $status = $?;
    unlink $script;
    ok( $closed, 'SYNOPSIS pipe closes' );
    is( $status, 0, 'SYNOPSIS exits 0' );
    like( $got, qr/\S/msx, 'SYNOPSIS prints output' );
}

# Given the Changes file, when reading it, then it mentions the current version.
( my $version = $Math::RiceMath::ChemProps::VERSION ) =~ s/\Av//msx;
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes exists' );
like( slurp($changes), qr/\bv?\Q$version\E\b/msx, 'Changes mentions the version' );

done_testing;

1;
