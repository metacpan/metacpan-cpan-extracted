package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp         qw(croak);
use File::Find   qw(find);
use File::Spec   ();
use File::Temp   qw(tempfile);
use FindBin      qw($Bin);
use Pod::Checker qw(podchecker);

my $root = File::Spec->catdir( $Bin,  File::Spec->updir );
my $lib  = File::Spec->catdir( $root, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath EllipticModular.pm) );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot read $path: $!";
    my $data = do { local $/ = undef; <$fh> };
    close $fh or croak "cannot close $path: $!";
    return $data;
}

# Given every .pm file under lib/, when Pod::Checker runs, then it finds 0 errors and 0 warnings.
my @files;
find( { no_chdir => 1, wanted => sub { push @files, $File::Find::name if /[.]pm\z/x } }, $lib );
ok scalar @files, 'found .pm files under lib/';
for my $file ( sort @files ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak 'cannot open devnull';
    $checker->parse_from_file( $file, $null );
    close $null;
    is [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "POD clean: $file";
}

# Given the main module, when its headings are read, then all 13 sections exist in order.
my $text     = slurp($main);
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $text =~ /^=head1[ ]+(.+?)\s*$/gmx;
is \@found, \@expected, 'the 13 required =head1 sections are present in order';
like $text, qr{https://justanyone[.]com}x, 'POD names https://justanyone.com';

# Given @EXPORT_OK, when the POD is read, then every name has a non-empty =head2 entry.
require Math::RiceMath::EllipticModular;
my %doc;
while ( $text =~ /^=head2[ ]+(\S+)[ ]*\n(.*?)(?=^=head[12]|^=cut|\z)/gmsx ) {
    $doc{$1} = $2;
}
for my $name (@Math::RiceMath::EllipticModular::EXPORT_OK) {
    ok defined $doc{$name} && $doc{$name} =~ /\S/x, "=head2 $name has documentation";
}

# Given the SYNOPSIS code block, when run with this perl, then it exits 0 and prints output.
my ($synopsis) = $text =~ /^=head1[ ]SYNOPSIS\n(.*?)^=head1/msx;
ok defined $synopsis, 'SYNOPSIS found';
my $code = join "\n", grep {/^[ ]{4}|^\s*$/x} split /\n/x, $synopsis;
$code =~ s/^[ ]{4}//gmx;
my ( $fh, $script ) = tempfile( SUFFIX => '.pl', UNLINK => 1, TMPDIR => 1 );
print {$fh} $code;
close $fh;
open my $pipe, '-|', $^X, "-I$lib", $script or croak "cannot run synopsis: $!";
my $output = do { local $/ = undef; <$pipe> };
close $pipe;
is $? >> 8, 0, 'SYNOPSIS exits 0';
ok length $output, 'SYNOPSIS prints output';
unlike $output, qr/\Av?\d+[.]\d+[.]\d+\s*\z/x, 'SYNOPSIS output is not just $VERSION';

# Given the distribution, when Changes is read, then it mentions the current version.
my $version = $Math::RiceMath::EllipticModular::VERSION;
$version =~ s/\Av//x;
my $changes = File::Spec->catfile( $root, 'Changes' );
ok -f $changes, 'Changes exists';
like slurp($changes), qr/v?\Q$version\E/x, "Changes mentions $version"
    if -f $changes;

done_testing;

1;
