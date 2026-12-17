package main;

use 5.020;
use strict;
use warnings;
use Carp qw(croak);

use Test2::V0;
use File::Find qw(find);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Pod::Checker;

my $root = File::Spec->rel2abs( File::Spec->catdir( $Bin, File::Spec->updir() ) );
my $lib  = File::Spec->catdir( $root, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Stability.pm) );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Run a child Perl with the library path. Return the exit status and the output.
sub run_perl {
    my (@arguments) = @_;
    open my $pipe, '-|', $^X, '-I' . $lib, @arguments or croak "Cannot run Perl: $!";
    local $/ = undef;
    my $output = <$pipe>;
    my $closed = close $pipe;
    return ( $closed ? 0 : 1, defined $output ? $output : q{} );
}

# Given every .pm file under lib, when Pod::Checker runs, then it finds 0 errors and 0 warnings.
my @modules;
find( { no_chdir => 1, wanted => sub { push @modules, $File::Find::name if /[.]pm\z/xms } }, $lib );
ok( scalar @modules, 'the lib directory has .pm files' );
for my $module ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull() or croak "Cannot open null device: $!";
    $checker->parse_from_file( $module, $null );
    close $null or croak "Cannot close null device: $!";
    my $name = File::Spec->abs2rel( $module, $root );
    is( $checker->num_errors(),   0, "$name has 0 POD errors" );
    is( $checker->num_warnings(), 0, "$name has 0 POD warnings" );
}

# Given the main module, when its POD is read, then the 13 head1 sections are in order.
my ( undef, $source ) = split /^__END__\n/xms, slurp($main), 2;
ok( defined $source, 'the module has a POD document after __END__' );
my @expected = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $source =~ /^=head1[ ](.+?)\s*$/xmsg;
is( \@found, \@expected, 'the 13 required head1 sections exist in order' );
like( $source, qr{https://justanyone[.]com}xms, 'the POD names https://justanyone.com' );

# Given EXPORT_OK, when the POD is read, then each exported function has a head2 with text.
require Math::RiceMath::Stability;
my %sections;
my @parts = split /^=head2[ ]+(\S+)[ \t]*\n/xms, $source;
shift @parts;
while (@parts) {
    my ( $name, $body ) = splice @parts, 0, 2;
    $body =~ s/^=head1.*\z//xms;
    $sections{$name} = $body;
}
my @exports = @Math::RiceMath::Stability::EXPORT_OK;
ok( scalar @exports, 'EXPORT_OK is not empty' );
for my $function (@exports) {
    ok( defined $sections{$function} && $sections{$function} =~ /\w{3}/xms,
        "$function has a head2 section with text" );
    like(
        $sections{$function} // q{},
        qr/B<Example:>.*?\b\Q$function\E\(/xms,
        "$function has an example that calls the function"
    );
}

# Given the SYNOPSIS code, when it runs with $^X, then it exits 0 and prints text.
my ($synopsis) = $source =~ /^=head1[ ]SYNOPSIS\n(.*?)^=head1[ ]/xms;
ok( defined $synopsis, 'the SYNOPSIS section exists' );
my @code;
for my $line ( split /\n/xms, $synopsis ) {
    if ( $line =~ /^[ ]{4}(.*)\z/xms ) { push @code, $1; next; }
    last if @code && $line !~ /^\s*\z/xms;
}
my $code = join "\n", @code, q{};
like( $code, qr/use[ ]Math::RiceMath::Stability/xms, 'the SYNOPSIS code uses the module' );
like( $code, qr/use[ ]strict;/xms,                   'the SYNOPSIS uses strict' );
like( $code, qr/use[ ]warnings;/xms,                 'the SYNOPSIS uses warnings' );
my @calls = grep { $code =~ /\b\Q$_\E\s*\(/xms } @exports;
cmp_ok( scalar @calls, '>=', 2, 'the SYNOPSIS calls representative functions' );
like( $code, qr/\bprintf?\b/xms, 'the SYNOPSIS code prints a result' );
unlike(
    $code,
    qr/print\s*\(?\s*\$(?:Math::RiceMath::Stability::)?VERSION/xms,
    'the SYNOPSIS code does not only print VERSION'
);

sub native_missing {
    my $available = eval { Math::RiceMath::Stability::library(); 1 };
    my $error     = $@;
    return 0 if $available;
    my $missing  = ref $error && $error->isa('Math::RiceMath::Stability::Error::LibraryNotFound');
    my $explicit = defined $ENV{RICEMATH_STABILITY_LIB} && length $ENV{RICEMATH_STABILITY_LIB};
    return 1 if $missing && !$explicit;
    croak $error;
}

SKIP: {
    skip 'no native library is present', 3 if native_missing();
    my $directory = tempdir( CLEANUP => 1, TMPDIR => 1 );
    my $script    = File::Spec->catfile( $directory, 'synopsis.pl' );
    open my $handle, '>', $script or croak "Cannot write $script: $!";
    print {$handle} $code or croak "Cannot print: $!";
    close $handle         or croak "Cannot close $script: $!";
    my ( $exit, $output ) = run_perl($script);
    is( $exit, 0, 'the SYNOPSIS code exits 0' );
    like( $output, qr/\S/xms, 'the SYNOPSIS code prints non-empty output' );
    my ($expected_output) = $synopsis =~ /This[ ]program[ ]prints[ ]these[ ]lines:\n\n(.*)/xms;
    $expected_output //= q{};
    $expected_output =~ s/^[ ]{4}//xmsg;
    $expected_output =~ s/\s*\z/\n/xms;
    is( $output, $expected_output, 'the SYNOPSIS output matches its documented results' );
}

# Given Changes, when it is read, then it names the current version.
my $version = $Math::RiceMath::Stability::VERSION;
$version =~ s/\Av//xms;
my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists' );
like( slurp($changes), qr/\bv?\Q$version\E\b/xms, 'Changes names the current version' );

done_testing;

1;
