package main;
use 5.020;
use strict;
use warnings;
use autodie;
use English qw(-no_match_vars);
use File::Find;
use File::Spec;
use FindBin qw($RealBin);
use Pod::Checker;
use Test2::V0;

my $dist = File::Spec->catdir( $RealBin, '..' );
my $lib  = File::Spec->catdir( $dist,    'lib' );
unshift @INC, $lib;
require Math::RiceMath::HtHx;
my $main = File::Spec->catfile( $lib, qw(Math RiceMath HtHx.pm) );

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path;
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$file> };
    close $file;
    return $text;
}

# Given every module under lib, when Pod::Checker runs, then it finds no error and no warning.
my @modules;
find( { wanted => sub { push @modules, $File::Find::name if /\.pm\z/x }, no_chdir => 1 }, $lib );
ok( scalar @modules, 'found modules under lib' );
for my $module ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull;
    $checker->parse_from_file( $module, $null );
    close $null;
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "POD clean: $module" );
}

# Given the main module, when read, then the 13 CPAN sections exist in order.
my $text     = read_text($main);
my ($pod)    = $text =~ /^__END__\n(.*)\z/msx;
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $pod =~ /^=head1[ ]+(.+?)[ ]*$/gmx;
is( \@found, \@expected, 'required =head1 sections in order' );
like( $pod, qr{https://justanyone\.com}x, 'POD names justanyone.com' );

# Given the export list, when read, then each name has a non-empty =head2 section.
my %body;
while ( $pod =~ /^=head2[ ]+(\S+)[ ]*\n(.*?)(?=^=head[12]|\z)/gmsx ) { $body{$1} = $2; }
ok( scalar @Math::RiceMath::HtHx::EXPORT_OK, 'export list is not empty' );
for my $name (@Math::RiceMath::HtHx::EXPORT_OK) {
    next if $name =~ /_f32\z/x;
    ok( defined $body{$name} && $body{$name} =~ /\w{3}/x, "documented: $name" );
}

# Given the SYNOPSIS, when run, then it exits 0 and prints output.
my ($synopsis_section) = $pod =~ /^=head1[ ]+SYNOPSIS\n(.*?)(?=^=head1)/msx;
my @code               = $synopsis_section =~ /^[ ]{4}(.*)$/gmx;
my $script             = join "\n", @code;
like( $script, qr/\bprintf?\b/x, 'SYNOPSIS prints results' );
unlike( $script, qr/\$VERSION/x, 'SYNOPSIS does not only print the version' );
my $library = eval { require FFI::Platypus; Math::RiceMath::HtHx::find_library() };
SKIP: {
    skip 'native library is not present', 2 if !$library;
    local $ENV{RICEMATH_HT_HX_LIB} = $ENV{RICEMATH_HT_HX_LIB} // $library;
    open my $process, '-|', $EXECUTABLE_NAME, ( map {"-I$_"} grep { !ref $_ } @INC ), '-e', $script;
    my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$process> };
    close $process;
    is( $CHILD_ERROR, 0, 'SYNOPSIS exits 0' );
    like( $output, qr/\S/x, 'SYNOPSIS prints non-empty output' );
}

# Given the Changes file, when read, then it names the current version.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes exists' );
( my $version = $Math::RiceMath::HtHx::VERSION ) =~ s/\Av//x;
like( read_text($changes), qr/\bv?\Q$version\E\b/x, 'Changes names the version' );
done_testing;
1;
