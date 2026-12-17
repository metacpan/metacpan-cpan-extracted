package main;
use 5.020;
use strict;
use warnings;
use autodie    qw(open close);
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);
use Pod::Checker;
use Test2::V0;
use Math::RiceMath::Frame;
my $dist = File::Spec->catdir( $Bin,  '..' );
my $lib  = File::Spec->catdir( $dist, 'lib' );

sub slurp {
    my ($file) = @_;
    open my $handle, '<', $file;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;
    return $text;
}

# Given every module, when POD is checked, then errors and warnings are zero.
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $_ || !/[.]pm\z/msx;
            my $checker = Pod::Checker->new( -warnings => 2 );
            my $file    = $File::Find::name;
            $checker->parse_from_file( $file, File::Spec->devnull );
            is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "$file POD" );
            return;
        }
    },
    $lib
);

# Given the main POD and exports, when inspected, then sections and coverage agree.
my $text     = slurp( File::Spec->catfile( $lib, qw(Math RiceMath Frame.pm) ) );
my ($pod)    = $text =~ /__END__\n(.*)\z/msx;
my @headings = $pod =~ /^=head1[ ]([^\n]+)$/mgx;
my @required = split /[|]/msx,
    'NAME|VERSION|SYNOPSIS|DESCRIPTION|INSTALLATION|EXPORTS|FUNCTIONS|ERRORS|NUMBER TYPES AND ACCURACY|SEE ALSO|SUPPORT|AUTHOR|COPYRIGHT AND LICENSE';
is( \@headings, \@required, '13 CPAN sections in order' );
like( $pod, qr{https://justanyone[.]com}msx, 'author home page' );
my %entries = $pod =~ /^=head2[ ](\w+)\n(.*?)(?=^=head[12][ ]|^=cut|\z)/msgx;

my @missing = grep { ( $entries{$_} // q{} ) !~ /\S/msx } @Math::RiceMath::Frame::EXPORT_OK;
is( \@missing, [], 'all exports have nonempty POD' );

# Given the synopsis, when extracted and run, then it prints computed results.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1[ ]|\z)/msx;
my $code       = join "\n", $synopsis =~ /^(?:[ ]{4}|\t)(.*)$/mgx;
my @calls      = grep { $code =~ /\b\Q$_\E[ ]*\(/msx } @Math::RiceMath::Frame::EXPORT_OK;
ok( scalar @calls >= 2, 'synopsis calls at least two functions' );
unlike( $code, qr/\$VERSION/msx, 'synopsis computes results' );
my $path    = eval { Math::RiceMath::Frame::library_path() };
my $missing = $@;
SKIP: {
    skip 'FFI::Platypus is not installed', 2
        if !eval { require FFI::Platypus; 1 };
    skip 'native C library is not installed', 2
        if !defined $path
        && !length( $ENV{RICEMATH_FRAME_LIB} // q{} )
        && ref $missing
        && $missing->isa('Math::RiceMath::Frame::Error::LibraryNotFound');
    open my $child, '-|', $^X, "-I$lib", '-e', $code;
    my $output = do { local $/ = undef; <$child> };
    { no autodie qw(close); ok( close($child), 'synopsis exits zero' ); }
    like( $output // q{}, qr/\S/msx, 'synopsis prints results' );
}

# Given Changes, when read, then it exists and names the current version.
my $version = $Math::RiceMath::Frame::VERSION;
$version =~ s/\Av//msx;
my $changes = slurp( File::Spec->catfile( $dist, 'Changes' ) );
like( $changes, qr/(?<![\w.])v?\Q$version\E(?![\w.])/msx, 'Changes names this version' );
done_testing;
1;
