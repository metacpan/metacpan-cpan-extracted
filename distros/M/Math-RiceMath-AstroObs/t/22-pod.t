package main;

use strict;
use warnings;
use Test2::V0;
use Carp                     qw(croak);
use File::Find               ();
use File::Spec               ();
use FindBin                  ();
use Pod::Checker             ();
use Math::RiceMath::AstroObs ();

# Works in the repository (perl/) and in an unpacked CPAN tarball (its top folder).
my $base = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, q{..} ) );
my $lib  = File::Spec->catdir( $base, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath AstroObs.pm) );

sub read_text {
    my ($path) = @_;
    open my $file, '<:encoding(UTF-8)', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$file>;
    close $file or croak "Cannot close $path: $!";
    return $text;
}

my @modules;
File::Find::find( sub { push @modules, $File::Find::name if /\.pm\z/xms }, $lib );
@modules = sort @modules;
ok( scalar @modules, 'the lib folder has .pm files' );

for my $module (@modules) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "Cannot open null device: $!";
    $checker->parse_from_file( $module, $null );
    close $null or croak "Cannot close null device: $!";
    is( $checker->num_errors,   0, "$module has no POD errors" );
    is( $checker->num_warnings, 0, "$module has no POD warnings" );
}

my $source   = read_text($main);
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @heads = $source =~ m/^=head1[ ]+(.+?)[ ]*$/gxms;
is( \@heads, \@expected, 'all 13 =head1 sections exist in order' );
like( $source, qr{https://justanyone\.com}xms, 'the POD names https://justanyone.com' );

for my $name (@Math::RiceMath::AstroObs::EXPORT_OK) {
    my ($body) = $source =~ m/^=head2[ ]+\Q$name\E[ ]*\n(.*?)(?=^=head[12]|^=cut|\z)/xms;
    ok( defined $body && $body =~ /\w/xms, "$name has a non-empty =head2 section" );
}

my ($synopsis) = $source              =~ m/^=head1[ ]+SYNOPSIS\n(.*?)^=head1/xms;
my ($snippet)  = ( $synopsis // q{} ) =~ m/\A\s*((?:(?:[ ]{4}[^\n]*)?\n)+)/xms;
$snippet = join q{}, map {s/\A[ ]{4}//xmsr} split /(?<=\n)/xms, $snippet // q{};
ok( length $snippet, 'the SYNOPSIS has a code block' );
unlike( $snippet, qr/\A\s*print[^\n]*\$VERSION/xms, 'the SYNOPSIS does not only print $VERSION' );

SKIP: {
    my $library = eval { Math::RiceMath::AstroObs::library_path() };
    skip 'no native library on this machine', 2 if !defined $library;
    local $ENV{RICEMATH_ASTRO_OBS_LIB} = $library;
    open my $run, '-|', $^X, '-I' . $lib, '-e', $snippet or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$run> };
    my $ok     = close $run;
    ok( $ok,                      'the SYNOPSIS exits 0' );
    ok( length( $output // q{} ), 'the SYNOPSIS prints output' );
}

my $changes = File::Spec->catfile( $base, 'Changes' );
ok( -f $changes, 'Changes exists' );
my $version = $Math::RiceMath::AstroObs::VERSION;
$version =~ s/\Av//xms;
like( read_text($changes), qr/\bv?\Q$version\E\b/xms, 'Changes mentions the current version' );

done_testing;

1;
