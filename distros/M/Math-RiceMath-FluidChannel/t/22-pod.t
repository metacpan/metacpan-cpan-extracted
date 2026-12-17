package main;
use 5.020;
use strict;
use warnings;
use Carp                         qw(croak);
use Cwd                          qw(abs_path);
use English                      qw(-no_match_vars);
use File::Find                   qw(find);
use File::Spec                   ();
use FindBin                      qw($Bin);
use Math::RiceMath::FluidChannel ();
use Pod::Checker                 ();
require Test2::V0;
Test2::V0->import;

my $root   = abs_path("$Bin/..");
my $module = "$root/lib/Math/RiceMath/FluidChannel.pm";

sub read_text {
    my ($path) = @_;
    open my $stream, '<', $path or croak "Cannot read $path: $OS_ERROR";
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$stream> };
    close $stream or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given every module file under lib, when Pod::Checker runs, then it finds 0 errors and 0 warnings.
my @files = ();
find( { wanted => sub { push @files, $File::Find::name if m{[.]pm\z}xms; }, no_chdir => 1 },
    "$root/lib" );
ok( scalar @files >= 3, 'module files found' );
for my $file ( sort @files ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull() or croak "Cannot open null device: $OS_ERROR";
    $checker->parse_from_file( $file, $null );
    close $null or croak "Cannot close null device: $OS_ERROR";
    is( $checker->num_errors,   0, "$file has no POD errors" );
    is( $checker->num_warnings, 0, "$file has no POD warnings" );
}

# Given the main module, when its POD is read, then the 13 required sections exist in order.
my $source   = read_text($module);
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $source =~ m{^=head1[ ]+(.+?)[ ]*$}xmsg;
is( \@found, \@required, 'required =head1 sections in order' );
like( $source, qr{https://justanyone[.]com}xms, 'author site is named' );

# Given the exports, when the POD is read, then each export has a non-empty =head2 entry.
my %body = ();
for my $chunk ( split m{^(?==head[12])}xms, $source ) {
    if ( $chunk =~ m{\A=head2[ ]+(\w+)[ ]*\n(.*)}xms ) { $body{$1} = $2; }
}
my @exports = @Math::RiceMath::FluidChannel::EXPORT_OK;
ok( scalar @exports > 0, 'exports exist' );
for my $name (@exports) {
    next if $name =~ m{_f32\z}xms && !exists $body{$name};
    ok( exists $body{$name} && $body{$name} =~ m{\S}xms, "$name has POD" );
}
for my $name ( grep { !m{_f32\z}xms } @exports ) {
    ok( exists $body{$name} && length $body{$name} > 50, "$name has a documentation body" );
}

# Given the SYNOPSIS, when it runs with the same Perl, then it exits 0 and prints output.
my ($synopsis_text) = $source =~ m{^=head1[ ]+SYNOPSIS[ ]*\n(.*?)^=head1}xms;
ok( defined $synopsis_text, 'SYNOPSIS exists' );
my $code = join "\n", grep { m{\A[ ]{4}}xms || m{\A\s*\z}xms } split /\n/xms, $synopsis_text // q{};
$code =~ s/^[ ]{4}//xmsg;
unlike(
    $code,
    qr{print\s+\$(?:Math::RiceMath::FluidChannel::)?VERSION}xms,
    'SYNOPSIS does not only print VERSION'
);
like( $code, qr{printf?\s}xms, 'SYNOPSIS prints results' );
my $have_library = eval { Math::RiceMath::FluidChannel::library_path(); 1 };
SKIP: {
    Test2::V0::skip( 'no native library on this machine', 3 ) if !$have_library;
    my $script = "$root/.synopsis-$PROCESS_ID.pl";
    open my $out, '>', $script or croak "Cannot write $script: $OS_ERROR";
    print {$out} $code or croak "Cannot print: $OS_ERROR";
    close $out         or croak "Cannot close $script: $OS_ERROR";
    open my $run, '-|', $EXECUTABLE_NAME, "-I$root/lib", $script
        or croak "Cannot run SYNOPSIS: $OS_ERROR";
    my $output  = do { local $INPUT_RECORD_SEPARATOR = undef; <$run> };
    my $success = close $run;
    unlink $script or croak "Cannot remove $script: $OS_ERROR";
    ok( $success,           'SYNOPSIS exits 0' );
    ok( length $output > 0, 'SYNOPSIS prints output' );
    like( $output, qr{Area:}xms, 'SYNOPSIS prints a concrete result' );
}

# Given the Changes file, when read, then it names the current version.
ok( -f "$root/Changes", 'Changes exists' );
my $version = $Math::RiceMath::FluidChannel::VERSION;
$version =~ s/\Av//xms;
like( read_text("$root/Changes"), qr{^v?\Q$version\E\b}xms, 'Changes mentions the version' );

done_testing();
1;
