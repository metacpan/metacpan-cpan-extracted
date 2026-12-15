package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use Pod::Checker;
use Math::RiceMath::UnitsGlue ();

my $root = File::Spec->rel2abs( File::Spec->catdir( $Bin, File::Spec->updir ) );
my $lib  = File::Spec->catdir( $root, 'lib' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close $path: $!";
    return $text;
}

my @modules;
my $pod;
find( sub { push @modules, $File::Find::name if /[.]pm\z/xms && -f $_; }, $lib );

# Given every shipped module, when checked, then POD has no errors or warnings.
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($file);
    is( $checker->num_errors,   0, "$file has no POD errors" );
    is( $checker->num_warnings, 0, "$file has no POD warnings" );
    my ($module_pod) = read_text($file) =~ m{^__END__\s*\n(.*)\z}xms;
    $pod = $module_pod if $file =~ m{UnitsGlue[.]pm\z}xms;
    my @required
        = $file =~ m{UnitsGlue[.]pm\z}xms
        ? split /[|]/xms,
        'NAME|VERSION|SYNOPSIS|DESCRIPTION|INSTALLATION|EXPORTS|FUNCTIONS|ERRORS|NUMBER TYPES AND ACCURACY|SEE ALSO|SUPPORT|AUTHOR|COPYRIGHT AND LICENSE'
        : qw(NAME SYNOPSIS DESCRIPTION AUTHOR LICENSE);
    my @headings = $module_pod =~ m{^=head1\s+([^\n]+)}gxms;
    my %required = map { $_ => 1 } @required;
    is( [ grep { $required{$_} } @headings ], \@required, "$file standard sections in order" );
}

like( $pod, qr{https://justanyone[.]com}xms, 'copyright holder website' );

# Given the optional exports, when POD is read, then every name has useful text.
for my $name (@Math::RiceMath::UnitsGlue::EXPORT_OK) {
    my ($entry) = $pod =~ m{^=head2\s+\Q$name\E\s*\n(.*?)(?=^=head[12]\s|^=cut|\z)}xms;
    ok( defined $entry && $entry =~ m/\S/xms, "$name has nonempty function POD" );
}

# Given the SYNOPSIS, when run by Perl, then it succeeds and prints a calculation.
my ($synopsis) = $pod =~ m{^=head1\s+SYNOPSIS\s*\n(.*?)(?=^=head1|\z)}xms;
my @code = defined $synopsis ? $synopsis =~ m{^[\t ]+([^\n]*\n)}gxms : ();
ok( @code > 0, 'SYNOPSIS contains a code block' );
my ( $script, $path ) = tempfile( SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
print {$script} @code or croak "write SYNOPSIS: $!";
close $script         or croak "close SYNOPSIS: $!";
open my $pipe, '-|', $^X, "-I$lib", $path or croak "run SYNOPSIS: $!";
my @output = <$pipe>;
close $pipe;
is( $?, 0, 'SYNOPSIS exits successfully' );
my $output = join q{}, @output;
like( $output, qr/\S/xms, 'SYNOPSIS prints output' );
$output =~ s/\s+\z//xms;
isnt( $output, $Math::RiceMath::UnitsGlue::VERSION, 'SYNOPSIS does more than print VERSION' );

# Given the release version, when Changes is read, then the release is recorded.
my $version = $Math::RiceMath::UnitsGlue::VERSION;
$version =~ s/\Av//xms;
like(
    read_text( File::Spec->catfile( $root, 'Changes' ) ),
    qr{(?<![\d.])v?\Q$version\E(?![\d.])}xms,
    'Changes names VERSION'
);

done_testing;

1;
