package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/../lib";
use File::Find                 ();
use File::Spec                 ();
use File::Temp                 qw(tempfile);
use Pod::Checker               ();
use Math::RiceMath::FiniteMath ();

my $root = File::Spec->catdir( $Bin,  File::Spec->updir );
my $lib  = File::Spec->catdir( $root, 'lib' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close: $!";
    return $text;
}

my @modules;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && m{[.]pm\z}msx;
        },
    },
    $lib
);
ok( @modules > 1, 'library modules were found' );

# Given all library modules, when POD is checked, then errors and warnings are zero.
for my $file ( sort @modules ) {
    my $diagnostics = q{};
    open my $fh, '>', \$diagnostics or croak "POD output: $!";
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $file, $fh );
    close $fh or croak "close: $!";
    is( $checker->num_errors,   0, "$file has no POD errors" )   or diag($diagnostics);
    is( $checker->num_warnings, 0, "$file has no POD warnings" ) or diag($diagnostics);
    my $pod = slurp($file);
    $pod =~ s{\A.*?^__END__\s*\n}{}msx;
    my @sections
        = $file =~ m{FiniteMath[.]pm\z}msx ? () : qw(NAME SYNOPSIS DESCRIPTION AUTHOR LICENSE);

    for my $section (@sections) {
        like( $pod, qr{^=head1\s+\Q$section\E\s*\n\s*\S}msx, "$file has non-empty $section" );
    }
}

my $main = slurp( File::Spec->catfile( $lib, 'Math', 'RiceMath', 'FiniteMath.pm' ) );
$main =~ s{\A.*?^__END__\s*\n}{}msx;
my @required = (
    qw(NAME VERSION SYNOPSIS DESCRIPTION INSTALLATION EXPORTS FUNCTIONS ERRORS),
    'NUMBER TYPES AND ACCURACY',
    'SEE ALSO', 'SUPPORT', 'AUTHOR', 'COPYRIGHT AND LICENSE'
);
my @headings = $main =~ m{^=head1[^\S\n]+([^\n]+)}gmsx;

# Given the main POD, when sections and exports are read, then coverage is complete.
is( \@headings, \@required, 'the 13 CPAN sections are in order' );
like( $main, qr{https://justanyone[.]com}msx, 'POD includes the author home page' );
for my $name (@Math::RiceMath::FiniteMath::EXPORT_OK) {
    my ($body) = $main =~ m{^=head2[^\S\n]+\Q$name\E\s*\n(.*?)(?=^=head[12]|^=cut|\z)}msx;
    ok( defined $body && $body =~ m{\S}msx, "$name has a non-empty head2 section" );
}

# Given the SYNOPSIS, when its verbatim code runs, then it prints calculation results.
my ($synopsis) = $main =~ m{^=head1\s+SYNOPSIS\s*\n(.*?)(?=^=head1|\z)}msx;
my @code = defined $synopsis ? $synopsis =~ m{^[^\S\n]+(\S[^\n]*)}gmsx : ();
ok( @code > 0, 'SYNOPSIS contains verbatim code' );
my $code = join "\n", @code;
like( $code, qr{use\s+strict\s*;}msx,   'SYNOPSIS enables strict' );
like( $code, qr{use\s+warnings\s*;}msx, 'SYNOPSIS enables warnings' );
unlike(
    $code,
    qr{\$ (?:Math::RiceMath::FiniteMath::)? VERSION\b}msx,
    'SYNOPSIS calculates values instead of printing VERSION'
);
my ( $fh, $script ) = tempfile( 'podsynopsisXXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
print {$fh} $code or croak "write: $!";
close $fh         or croak "close: $!";
open my $ph, '-|', $^X, "-I$lib", $script or croak "run: $!";
my $out = do { local $/ = undef; <$ph> };
close $ph;
is( $?, 0, 'SYNOPSIS exits 0' );
like( $out, qr{\S}msx, 'SYNOPSIS prints non-empty output' );

# Given Changes, when the release version is read, then it matches the module.
my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes is in the distribution' );
( my $release = $Math::RiceMath::FiniteMath::VERSION ) =~ s{\Av}{}msx;
like(
    slurp($changes),
    qr{(?<![\d.])v?\Q$release\E(?![\d.])}msx,
    'Changes mentions the current version'
);

done_testing;

1;
