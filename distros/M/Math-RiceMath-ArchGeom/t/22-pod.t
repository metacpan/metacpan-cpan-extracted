#!/usr/bin/env perl
use strict;
use warnings;
use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($RealBin);

# Runtime loading keeps the gate's syntax check independent of optional test modules.
require Test2::V0;
Test2::V0->import();
require Pod::Checker;

my $base = File::Spec->rel2abs("$RealBin/..");
my $lib  = File::Spec->catdir( $base, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath ArchGeom.pm) );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

# Every module has valid POD.
my @modules;
find( { no_chdir => 1, wanted => sub { push @modules, $File::Find::name if /[.]pm\z/xms } }, $lib );
ok( scalar @modules, 'modules found under lib' );
for my $module ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull() or croak "Cannot open null device: $!";
    $checker->parse_from_file( $module, $null );
    close $null or croak "Cannot close null device: $!";
    is( $checker->num_errors(),   0, "$module has no POD errors" );
    is( $checker->num_warnings(), 0, "$module has no POD warnings" );
}

# The main module has all CPAN sections in order.
my $text = read_text($main);
($text) = $text =~ /^__END__\s*\n(.*)\z/xms;
$text //= q{};
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $text =~ /^=head1[ ](.+?)\s*$/xmsg;
is( \@found, \@required, 'all 13 head1 sections exist in order' );
like( $text, qr{https://justanyone[.]com}xms, 'author site is named' );

# Every exported function has a documented head2 section.
require Math::RiceMath::ArchGeom;
my %body;
while ( $text =~ /^=head2[ ](\w+)\s*\n(.*?)(?=^=head|\z)/xmsg ) { $body{$1} = $2 }
ok( scalar @Math::RiceMath::ArchGeom::EXPORT_OK, 'EXPORT_OK is not empty' );
for my $name (@Math::RiceMath::ArchGeom::EXPORT_OK) {
    my $section = $body{$name} // q{};
    like( $section, qr/\S/xms,                   "$name has POD text" );
    like( $section, qr/^ [ ]+ \Q$name\E \( /xms, "$name has a call form" );
    like( $section, qr/^Inputs:/xms,             "$name has input limits" );
    like( $section, qr/^Returns:/xms,            "$name has return notes" );
    like( $section, qr/^Errors:/xms,             "$name has error notes" );
    like( $section, qr/^Example:/xms,            "$name has an example" );
}

# The SYNOPSIS runs and prints a result.
my ($synopsis) = $text =~ /^=head1[ ]SYNOPSIS\s*\n(.*?)(?=^=head1)/xms;
ok( defined $synopsis, 'SYNOPSIS found' );
my $code = join "\n", map {s/\A[ ]{4}//xmsr} grep {/\A[ ]{4}|\A\s*\z/xms} split /\n/xms,
    $synopsis // q{};
like( $code, qr/use[ ]Math::RiceMath::ArchGeom/xms, 'SYNOPSIS loads the module' );
like( $code, qr/\bprintf?\b/xms,                    'SYNOPSIS prints' );
unlike( $code, qr/print\w*[^;]*\$VERSION/xms, 'SYNOPSIS does not only print the version' );
my $available = eval { Math::RiceMath::ArchGeom::library_path(); 1 };

if ( !$available && defined $ENV{RICEMATH_ARCH_GEOM_LIB} && length $ENV{RICEMATH_ARCH_GEOM_LIB} ) {
    croak $@;
}
SKIP: {
    skip( q{no native library on this machine}, 2 ) if !$available;
    my ( $fh, $file ) = tempfile( 'synopsis-XXXXXXXX', TMPDIR => 1, UNLINK => 1, SUFFIX => '.pl' );
    print {$fh} $code, "\n" or croak "Cannot write SYNOPSIS: $!";
    close $fh or croak "Cannot close SYNOPSIS file: $!";
    open my $pipe, '-|', $^X, "-I$lib", $file or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$pipe> };
    ok( close($pipe), 'SYNOPSIS exits 0' );
    like( $output, qr/\S/xms, 'SYNOPSIS prints non-empty output' );
}

# Changes names the current version.
my $changes = File::Spec->catfile( $base, 'Changes' );
ok( -f $changes, 'Changes exists' );
my $version = $Math::RiceMath::ArchGeom::VERSION =~ s/\Av//xmsr;
like( read_text($changes), qr/\bv?\Q$version\E\b/xms, 'Changes mentions the version' );

done_testing();
