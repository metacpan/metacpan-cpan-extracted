package main;
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use File::Find ();
use File::Spec;
use File::Temp   qw(tempfile);
use FindBin      qw($Bin);
use Pod::Checker ();
use Test::More;

my $lib  = File::Spec->catdir( $Bin, File::Spec->updir, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Orbit.pm) );
my $dist = File::Spec->catdir( $Bin, File::Spec->updir );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given every module under lib, when Pod::Checker runs, then it finds no error and no warning.
my @modules;
File::Find::find(
    { wanted => sub { push @modules, $File::Find::name if /\.pm\z/xms }, no_chdir => 1 }, $lib );
cmp_ok( scalar @modules, '>=', 1, 'found modules' );
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "Cannot open null device: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "Cannot close null device: $!";
    is( $checker->num_errors,   0, "$file: no POD errors" );
    is( $checker->num_warnings, 0, "$file: no POD warnings" );
}

# Given the main module, when sections are listed, then all 13 exist in order.
my $text     = slurp($main);
my @sections = $text =~ /^=head1\ (.+?)\s*$/xmsg;
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = grep {
    my $s = $_;
    grep { $_ eq $s } @required
} @sections;
is_deeply( \@found, \@required, 'required sections in order' );
like( $text, qr{https://justanyone\.com}xms, 'author site named' );

# Given the loaded module, when EXPORT_OK is read, then each name has documentation.
my $loaded = eval { require lib; lib->import($lib); require Math::RiceMath::Orbit; 1 };
SKIP: {
    skip 'module does not load on this machine', 3 if !$loaded;
    my @names = @Math::RiceMath::Orbit::EXPORT_OK;
    cmp_ok( scalar @names, '>', 0, 'exports exist' );
    my @missing;
    for my $name (@names) {
        my ($body) = $text =~ /^=head2\ \Q$name\E\s*\n(.*?)(?=^=head[12]\ |^=cut)/xmsg;
        push @missing, $name if !defined $body || $body !~ /\S/xms;
    }
    is_deeply( \@missing, [], 'every export has documentation' );
    like( $Math::RiceMath::Orbit::VERSION, qr/\Av\d/xms, 'version set' );
}

# Given the SYNOPSIS, when it runs, then it exits 0 and prints output.
my ($synopsis) = $text                =~ /^=head1\ SYNOPSIS\s*\n(.*?)^=head1\ /xms;
my ($code)     = ( $synopsis // q{} ) =~ /((?:^[ ]{4}[^\n]*\n|^[ ]*\n)+)/xms;
ok( defined $code && $code =~ /\S/xms, 'SYNOPSIS has a code block' );
$code //= q{};
$code =~ s/^[ ]{4}//xmsg;
unlike( $code, qr/\A\s*print.*VERSION/xms,          'SYNOPSIS is not only the version' );
unlike( $code, qr/\A[^\n]*VERSION[^\n]*\n\s*\z/xms, 'SYNOPSIS is more than a version line' );
SKIP: {
    skip 'native library or FFI::Platypus not present', 2 if !$loaded || !eval {
        my $probe = Math::RiceMath::Orbit::true_from_eccentric( 1.0, 0.3 );
        defined $probe;
    };
    my ( $fh, $script ) = tempfile( 'synopsis-XXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$fh} $code;
    close $fh or croak "Cannot close script: $!";
    open my $pipe, '-|', $^X, "-I$lib", $script or croak "Cannot run script: $!";
    my $output = do { local $/ = undef; <$pipe> };
    close $pipe;
    is( $?, 0, 'SYNOPSIS exits 0' );
    ok( length( $output // q{} ), 'SYNOPSIS prints output' );
}

# Given the distribution, when Changes is read, then it names the current version.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes exists' );
my $version = $Math::RiceMath::Orbit::VERSION;
if ( !defined $version && $text =~ /VERSION [ ]= [ ]'([^']+)'/xms ) { $version = $1; }
$version = defined $version ? $version : q{};
$version =~ s/\Av//xms;
like( slurp($changes), qr/\Q$version\E/xms, 'Changes names the version' );

done_testing();

1;
