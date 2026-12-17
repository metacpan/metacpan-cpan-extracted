package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Find;
use File::Spec;
use File::Temp qw(tempfile);
use IPC::Open3 qw(open3);
use Pod::Checker;
use Symbol qw(gensym);

my $dist = dirname( dirname( abs_path(__FILE__) ) );
my $lib  = "$dist/lib";
my $main = "$lib/Math/RiceMath/Roots.pm";

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$file> };
    close $file or croak "$path: $!";
    return $text;
}

sub native_available {
    my $loaded = eval { require Math::RiceMath::Roots; 1; };
    my $error  = $@;
    croak $error
        if !$loaded && ( $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x );
    return $loaded;
}

# Every module file has clean POD.
my @modules;
find( sub { push @modules, $File::Find::name if -f && /[.]pm\z/x; }, $lib );
ok( scalar @modules, 'found module files' );
for my $module ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak $!;
    $checker->parse_from_file( $module, $null );
    close $null or croak $!;
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "podchecker clean: $module" );
}

# The 13 required sections are present, in order.
my $text     = read_text($main);
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
my @found = $text =~ /^=head1[ ]+(.+?)[ ]*$/gmx;
is( \@found, \@expected, 'required =head1 sections in order' );
like( $text, qr{https://justanyone[.]com}x, 'license section links the author site' );

# Every exported function has a documented =head2 entry.
my ($list)  = $text =~ /our[ ]+\@EXPORT_OK[ ]*=[ ]*qw\((.*?)\)/sx;
my @exports = split /\s+/x, $list // q{};
ok( scalar @exports, 'found @EXPORT_OK' );
my ($functions) = $text =~ /^=head1[ ]FUNCTIONS\n(.*?)^=head1[ ]/smx;
my %body;
my $name;
for my $line ( split /\n/x, $functions // q{} ) {
    if ( $line =~ /^=head2[ ]+(\S+)\s*$/x ) { $name = $1; $body{$name} = q{}; next; }
    $body{$name} .= $line if defined $name;
}
for my $function (@exports) {
    ok( defined $body{$function} && $body{$function} =~ /\S/x, "documented: $function" );
}

# The SYNOPSIS runs and prints something.
my ($section) = $text =~ /^=head1[ ]SYNOPSIS\n(.*?)^=head1[ ]/smx;
my @code;
$section =~ s/\A\n+//x if defined $section;
for my $paragraph ( split /\n{2,}/x, $section // q{} ) {
    last if $paragraph !~ /\A[ ]/x;
    push @code, $paragraph;
}
my $program = join "\n\n", @code;
$program =~ s/^[ ]//gmx;
like( $program, qr/\buse[ ]Math::RiceMath::Roots\b/x, 'synopsis loads the module' );
unlike( $program, qr/\A\s*print[^\n]*\$VERSION/x, 'synopsis does not only print the version' );
SKIP: {
    skip( 'native library not present', 3 ) if !native_available();
    my ( $handle, $file ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$handle} $program or croak $!;
    close $handle            or croak $!;
    my $out = gensym;
    my $pid = open3( undef, $out, $out, $^X, "-I$lib", $file );
    my $got = do { local $/ = undef; <$out> };
    close $out or croak $!;
    waitpid $pid, 0;
    is( $?, 0, 'synopsis exits 0' );
    like( $got, qr/\S/x,                   'synopsis prints output' );
    like( $got, qr/root[ ]1[.]414213562/x, 'synopsis prints the expected root' );
}

# Changes mentions the current version.
my ($version) = $text =~ /our[ ]\$VERSION[ ]*=[ ]*'v?([^']+)'/x;
ok( -f "$dist/Changes", 'Changes exists' );
like( read_text("$dist/Changes"), qr/\bv?\Q$version\E\b/x, 'Changes mentions the version' );
done_testing();
1;
