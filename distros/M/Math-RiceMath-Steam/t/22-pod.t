package main;

use strict;
use warnings;
use Test2::V0;
use Carp         qw(croak);
use File::Find   ();
use File::Spec   ();
use File::Temp   qw(tempdir);
use FindBin      qw($Bin);
use Pod::Checker ();

my $lib  = File::Spec->rel2abs("$Bin/../lib");
my $main = "$lib/Math/RiceMath/Steam.pm";
my $dist = File::Spec->rel2abs("$Bin/..");

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "open $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "close $path: $!";
    return $text;
}

# Given every .pm file under lib, when Pod::Checker runs, then there are no errors and no warnings.
my @modules;
File::Find::find( { no_chdir => 1, wanted => sub { push @modules, $_ if /[.]pm\z/xms } }, $lib );
ok( scalar @modules >= 3, 'the module and its submodules are found' );
for my $file ( sort @modules ) {
    my $report  = q{};
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $sink, '>', \$report or croak "open report: $!";
    $checker->parse_from_file( $file, $sink );
    close $sink or croak "close report: $!";
    my $name = File::Spec->abs2rel( $file, $lib );
    is( $checker->num_errors,   0, "$name has no POD errors" )   or diag $report;
    is( $checker->num_warnings, 0, "$name has no POD warnings" ) or diag $report;
}

# Given the main module, when the head1 sections are listed, then the 13 CPAN sections are in order.
my $text     = slurp($main);
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $text =~ /^=head1[ ]+(.+?)[ ]*$/xmsg;
is( \@found, \@expected, 'head1 sections are complete and in order' );
like( $text, qr{https://justanyone[.]com}xms, 'the author site is named' );

# Given the exported names, when head2 entries are read, then each name has non-empty text.
require Math::RiceMath::Steam;
my %docs;
while ( $text =~ /^=head2[ ]+(\w+)[ ]*\n(.*?)(?=^=(?:head|cut))/xmsg ) {
    $docs{$1} = $2;
}
my @exports = @Math::RiceMath::Steam::EXPORT_OK;
ok( scalar @exports >= 60, 'the export list is complete' );
for my $name (@exports) {
    ok( defined $docs{$name} && $docs{$name} =~ /\S/xms, "$name has a head2 entry with text" );
}

# Given the SYNOPSIS code, when it runs with the current Perl, then it exits 0 and prints text.
my ($section) = $text =~ /^=head1[ ]+SYNOPSIS[ ]*\n(.*?)(?=^=head1)/xms;
ok( defined $section, 'SYNOPSIS section is found' );
my $code = join q{}, map {s/\A[ ]{4}//xmsr} grep {/\A[ ]{4}|\A\n/xms} split /^/xms, $section // q{};
like( $code, qr/use[ ]Math::RiceMath::Steam/xms, 'SYNOPSIS imports the module' );
like( $code, qr/\bprintf?\b/xms,                 'SYNOPSIS prints something' );
unlike( $code, qr/print[^\n]*[\$]VERSION\b/xms, 'SYNOPSIS does not only print the version' );
SKIP: {
    my $found
        = eval { require Math::RiceMath::Steam::FFI; Math::RiceMath::Steam::FFI::find_library(); 1 };
    skip 'no native ricemath-steam-capi library on this machine', 3 if !$found;
    my $directory = tempdir( CLEANUP => 1 );
    my $script    = "$directory/synopsis.pl";
    open my $handle, '>', $script or croak "open $script: $!";
    print {$handle} $code or croak "write $script: $!";
    close $handle         or croak "close $script: $!";
    open my $pipe, '-|', $^X, "-I$lib", $script or croak "run SYNOPSIS: $!";
    local $/ = undef;
    my $output = <$pipe>;
    close $pipe;
    is( $?, 0, 'SYNOPSIS exits 0' );
    ok( defined $output && length $output, 'SYNOPSIS prints non-empty output' );
    like( $output, qr/\d/xms, 'SYNOPSIS prints a number' );
}

# Given the Changes file, when it is read, then it mentions the current version.
my $version = $Math::RiceMath::Steam::VERSION =~ s/\Av//xmsr;
ok( -f "$dist/Changes", 'Changes exists' );
like( slurp("$dist/Changes"), qr/\Q$version\E/xms, 'Changes mentions the current version' );

done_testing;

1;
