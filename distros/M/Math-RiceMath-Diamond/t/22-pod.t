package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Find;
use File::Spec;
use File::Temp qw(tempfile);
use Pod::Checker;
use FindBin qw($Bin);
use lib "$Bin/lib";
use NativeLib;

# Runs in the repository (prove -I perl/lib -r perl/t) and in an unpacked tarball (make test).
my $base = -d 'perl/lib' ? 'perl' : -d 'lib' ? q{.} : q{..};
$base = 'perl' if !-d "$base/lib" && -d "$base/perl/lib";
my $lib = File::Spec->rel2abs("$base/lib");
my $pm  = "$lib/Math/RiceMath/Diamond.pm";

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "$path: $!";
    return $text;
}

my @files;
File::Find::find( { wanted => sub { push @files, $File::Find::name if /\.pm\z/x }, no_chdir => 1 },
    $lib );
ok( scalar @files, 'the lib folder has .pm files' );
for my $file ( sort @files ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "devnull: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "devnull: $!";
    is( [ $checker->num_errors, $checker->num_warnings ],
        [ 0,                    0 ],
        "$file: no POD errors or warnings"
    );
}

my $text = slurp($pm);
my @want = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
my @heads = $text =~ /^=head1[ ]+(.+?)[ ]*$/gmx;
is( \@heads, \@want, 'the 13 required =head1 sections exist, in order' );
like( $text, qr{https://justanyone\.com}x, 'the POD names https://justanyone.com' );

require Math::RiceMath::Diamond;
my %head2 = map { $_ => 1 } $text =~ /^=head2[ ]+(\S+)[ ]*$/gmx;
my @names = @Math::RiceMath::Diamond::EXPORT_OK;
ok( scalar @names, 'the module exports names' );
is( [ grep { !$head2{$_} } @names ], [], 'every name of @EXPORT_OK has a =head2 section' );
for my $name (@names) {
    my ($body) = $text =~ /^=head2[ ]+\Q$name\E[ ]*\n(.*?)(?=^=head[12]|^=cut)/msx;
    ok( defined $body && $body =~ /\S/x, "$name: the =head2 section has text" ) or last;
}

my ($syn)  = $text           =~ /^=head1[ ]+SYNOPSIS\n(.*?)^=head1/msx;
my ($code) = ( $syn // q{} ) =~ /\A\s*((?:(?:[ ]{4}|\t)[^\n]*\n|\n)+)/x;
ok( defined $code && $code =~ /\S/x, 'the SYNOPSIS has a code block' );
$code //= q{};
$code =~ s/^(?:[ ]{4}|\t)//gmx;
unlike( $code, qr/^\s*print\S*\s+\$VERSION\b/mx, 'the SYNOPSIS does not only print $VERSION' );
like( $code, qr/\bprintf?\b/x, 'the SYNOPSIS prints a result' );

SKIP: {
    my $have_lib = defined $ENV{RICEMATH_DIAMOND_LIB} && length $ENV{RICEMATH_DIAMOND_LIB};
    $have_lib ||= eval { Math::RiceMath::Diamond::trace_norm( 1, [ [ 1, 0 ] ] ); 1 };
    skip( NativeLib::skip_reason() // 'the native library cannot be used', 2 ) if !$have_lib;
    my ( $fh, $script ) = tempfile( 'synopsis-XXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$fh} $code;
    close $fh or croak "close: $!";
    open my $run, '-|', $^X, "-I$lib", $script or croak "run: $!";
    my $out = do { local $/ = undef; <$run> };
    my $ok  = close $run;
    ok( $ok, 'the SYNOPSIS exits 0' );
    like( $out, qr/\S/x, 'the SYNOPSIS prints output' );
}

my $changes = "$base/Changes";
ok( -f $changes, 'Changes exists' ) or diag "missing $changes";
if ( -f $changes ) {
    my $version = $Math::RiceMath::Diamond::VERSION;
    ( my $bare = $version ) =~ s/\Av//x;
    like( slurp($changes), qr/\bv?\Q$bare\E\b/x, 'Changes mentions the current version' );
}

done_testing;
1;
