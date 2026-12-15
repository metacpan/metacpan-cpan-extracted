#!/usr/bin/env perl

use strict;
use warnings;

use Carp    qw(croak);
use Cwd     qw(abs_path);
use English qw(-no_match_vars);
use File::Find;
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Pod::Checker;

# Load at runtime so perl -c also works without the optional test dependency.
require Test2::V0;
Test2::V0->import;

# This test runs in the repository (perl/t) and in an unpacked CPAN tarball (t).
# In both cases the dist root is the parent of the test directory.
my $dist = abs_path( File::Spec->catdir( $Bin, q{..} ) );
my $lib  = File::Spec->catdir( $dist, q{lib} );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Cgt.pm) );

sub slurp {
    my ($file) = @_;
    open my $in, q{<}, $file or croak "Cannot open $file: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$in>;
    close $in or croak "Cannot close $file: $OS_ERROR";
    return $text;
}

# Every module file has valid POD.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub { push @modules, $File::Find::name if m{[.]pm\z}xms },
    },
    $lib
);
@modules = sort @modules;
ok( scalar @modules >= 12, 'the dist has the main module and its submodules' );
for my $file (@modules) {
    my $rel     = File::Spec->abs2rel( $file, $lib );
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $sink, q{>}, \my $report or croak "Cannot open report: $OS_ERROR";
    $checker->parse_from_file( $file, $sink );
    close $sink or croak "Cannot close report: $OS_ERROR";
    is( $checker->num_errors,   0, "$rel has no POD errors" )   or diag($report);
    is( $checker->num_warnings, 0, "$rel has no POD warnings" ) or diag($report);
    my $text = slurp($file);

    for my $name (qw(NAME SYNOPSIS DESCRIPTION AUTHOR LICENSE)) {
        my $found = $text =~ m{^=head1\s+(?:$name|COPYRIGHT\sAND\s$name)\s*$}xms;
        ok( $found, "$rel has a $name section" );
    }
}

# The main module has all the CPAN sections, in order.
my $pod  = slurp($main);
my @want = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @got = $pod =~ m{^=head1\s+(.+?)\s*$}xmsg;
is( \@got, \@want, 'the main module has the 13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}xms, 'the main module links to justanyone.com' );

# Every exported function has a documented =head2 entry.
require Math::RiceMath::Cgt;
my @functions = grep { !m{::}xms } @Math::RiceMath::Cgt::EXPORT_OK;
ok( scalar @functions >= 37, 'the export list has the functions' );
for my $name (@functions) {
    my $found = $pod =~ m{^=head2\s+\Q$name\E\s*\n\n(\S[^\n]*)}xms;
    ok( $found, "$name has a =head2 entry with text" );
}

# The synopsis runs and prints something.
my ($section) = $pod =~ m{^=head1\sSYNOPSIS\s*\n(.*?)^=head1\s}xms;
ok( defined $section, 'the main module has a synopsis' );
my @code;
for my $line ( split m{\n}xms, $section // q{} ) {
    if ( $line =~ m{^\s{4}(.*)\z}xms ) { push @code, $1; next }
    last if @code && $line =~ m{\S}xms;
}
my $code = join "\n", @code;
like( $code, qr{use\sMath::RiceMath::Cgt\s+qw}xms, 'the synopsis imports functions' );
my ( $fh, $file ) = tempfile( SUFFIX => q{.pl}, UNLINK => 1 );
print {$fh} $code, "\n";
close $fh or croak "Cannot close $file: $OS_ERROR";
open my $pipe, q{-|}, $EXECUTABLE_NAME, q{-I}, $lib, $file
    or croak "Cannot run the synopsis: $OS_ERROR";
my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$pipe> };
my $closed = close $pipe;
ok( $closed         && $CHILD_ERROR == 0, 'the synopsis exits 0' );
ok( defined $output && length $output,    'the synopsis prints output' );
my $version = $Math::RiceMath::Cgt::VERSION;
isnt( $output, "$version\n", 'the synopsis does not only print the version' );

# The change log names the current version.
my $changes = File::Spec->catfile( $dist, q{Changes} );
ok( -f $changes, 'Changes exists' );
( my $bare = $version ) =~ s{\Av}{}xms;
like( slurp($changes), qr{\bv?\Q$bare\E\b}xms, "Changes mentions version $bare" );

done_testing();
