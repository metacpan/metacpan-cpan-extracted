package main;
use 5.020;
use strict;
use warnings;
use Carp         qw(croak);
use File::Find   qw(find);
use File::Temp   qw(tempfile);
use FindBin      qw($Bin);
use Pod::Checker ();
use lib "$Bin/../lib";
require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Teos10;

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    return $text;
}
my @modules;
find( { no_chdir => 1, wanted => sub { push @modules, $File::Find::name if /[.]pm\z/xms } },
    "$Bin/../lib" );
ok( scalar @modules, 'library modules found' );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($path);
    is( $checker->num_errors + $checker->num_warnings, 0, "POD has no errors or warnings: $path" );
}
my ( undef, $pod ) = split /\n__END__\n/xms, read_text("$Bin/../lib/Math/RiceMath/Teos10.pm"), 2;
my @sections = $pod =~ /^=head1\s+([^\n]+)/xmsg;
is( join( '|', @sections ),
    'NAME|VERSION|SYNOPSIS|DESCRIPTION|INSTALLATION|EXPORTS|FUNCTIONS|ERRORS|'
        . 'NUMBER TYPES AND ACCURACY|SEE ALSO|SUPPORT|AUTHOR|COPYRIGHT AND LICENSE',
    '13 CPAN sections in order'
);
like( $pod, qr{https://justanyone[.]com}xms, 'copyright holder home page' );
for my $name (@Math::RiceMath::Teos10::EXPORT_OK) {
    my $heading = qr/^=head2[^\n]*\b\Q$name\E\b[^\n]*\n/xms;
    my ($body) = $pod =~ /$heading(.*?)(?=^=head[12]|^=cut|\z)/xms;
    like( $body // q{}, qr/\S/xms, "nonempty POD for $name" );
}
my $version = $Math::RiceMath::Teos10::VERSION =~ s/\Av//xmsr;
like( read_text("$Bin/../Changes"), qr/^v?\Q$version\E(?:\s|\z)/xms, 'Changes version' );
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/xms;
my $code       = join q{}, ( ( $synopsis // q{} ) =~ /^[ ]{4}([^\n]*\n)/xmsg );
my @calls      = grep { $code =~ /\b\Q$_\E\s*[(]/xms } @Math::RiceMath::Teos10::EXPORT_OK;
cmp_ok( scalar @calls, '>=', 2, 'SYNOPSIS calls representative functions' );
unlike( $code, qr/\$VERSION/xms, 'SYNOPSIS does not merely print VERSION' );
my $path  = eval { Math::RiceMath::Teos10::FFI::library_path() };
my $error = $@;
SKIP: {
    if (   !defined $path
        && !length( $ENV{RICEMATH_TEOS10_LIB} // q{} )
        && ref $error
        && $error->isa('Math::RiceMath::Teos10::Error::LibraryNotFound') )
    {
        skip( 'no native library on this machine', 2 );
    }
    my ( $fh, $file ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$fh} $code or croak "Cannot write SYNOPSIS: $!";
    close $fh         or croak "Cannot close SYNOPSIS: $!";
    open my $pipe, '-|', $^X, "-I$Bin/../lib", $file or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$pipe> };
    ok( close($pipe), 'SYNOPSIS exits successfully' );
    like( $output // q{}, qr/\S/xms, 'SYNOPSIS prints results' );
}
done_testing();
1;
