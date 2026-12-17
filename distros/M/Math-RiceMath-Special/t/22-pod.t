package main;
## no critic (Subroutines::ProtectPrivateSubs) -- Use public-call discovery to skip only an absent library.
use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use File::Find qw(find);
use FindBin    qw($Bin);
use lib "$Bin/../lib";
use Pod::Checker;
use Math::RiceMath::Special ();

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;
    return $text;
}

find(
    sub {
        return if !/[.]pm\z/xms || !-f $_;
        my $checker = Pod::Checker->new( -warnings => 2 );
        $checker->parse_from_file( $File::Find::name, \*STDERR );
        is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "$_ POD" );
    },
    "$Bin/../lib"
);
my ( undef, $pod ) = split /^__END__$/xms, read_file("$Bin/../lib/Math/RiceMath/Special.pm"), 2;
my @required = map {s/_/ /grxms} qw(NAME VERSION SYNOPSIS DESCRIPTION INSTALLATION EXPORTS
    FUNCTIONS ERRORS NUMBER_TYPES_AND_ACCURACY SEE_ALSO SUPPORT AUTHOR COPYRIGHT_AND_LICENSE);
is( [ $pod =~ /^=head1\s+([^\n]+)$/gxms ], \@required, '13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}xms, 'copyright home page' );
my %sections = $pod =~ /^=head2\s+(\w+)\s*\n(.*?)(?=^=head[12]\b|^=cut\b|\z)/gxms;
like( $sections{$_} // q{}, qr/\S/xms, "$_ POD" )
    for @Math::RiceMath::Special::EXPORT_OK;
my ($synopsis) = $pod =~ /^=head1\s+SYNOPSIS\s*\n(.*?)(?=^=head1\b|\z)/xms;
my $code       = join "\n", $synopsis =~ /^[ ]{4}([^\n]*)$/gxms;
unlike( $code, qr/\$(?:Math::RiceMath::Special::)?VERSION\b/xms, 'synopsis is not VERSION' );
my $missing = dies { Math::RiceMath::Special::_library_path(); };
SKIP: {
    skip 'native library not installed', 2
        if !$ENV{RICEMATH_SPECIAL_LIB}
        && ref $missing
        && $missing->isa('Math::RiceMath::Special::Error::LibraryNotFound');
    open my $pipe, '-|', $^X, "-I$Bin/../lib", '-e', $code;
    my $output = do { local $/ = undef; <$pipe> };
    close $pipe;
    is( $?, 0, 'synopsis exits 0' );
    like( $output, qr/\S/xms, 'synopsis prints results' );
}
( my $version = $Math::RiceMath::Special::VERSION ) =~ s/\Av//xms;
like( read_file("$Bin/../Changes"), qr/\bv?\Q$version\E\b/xms, 'Changes exists and names version' );
done_testing;
1;
