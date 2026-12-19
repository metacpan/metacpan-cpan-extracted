########################################################################
# housekeeping
########################################################################
use v5.36;

use Test::More;

BEGIN
{
    use File::Basename          qw( dirname );
    use File::Spec::Functions   qw( catdir rel2abs );

    require lib;
    lib->import( rel2abs catdir dirname( $0 ), '..', 'lib' );
}

# Why this test exists: the Win32 filters decide "is this directory
# mine?" by comparing SIDs as byte strings, and $sid_ok accepts a SID
# only if its length is exactly 8 + 4 * its sub-authority count.
# Win32::LookupAccountName fills a fixed-size buffer and does not shorten
# it to the SID it stored, so the SID arrives followed by NULs (400 bytes
# seen on Strawberry Perl 5.42; CPAN Testers, v0.1.3).  Padding is not
# harmless: the padded SID fails the length check, so the login-name
# fallback was rejected as malformed on every Windows machine, and it
# would never compare equal to the same SID from the token or from a
# security descriptor, so a directory the user owns would be reported as
# foreign.  The NULs cannot be told apart from SID bytes by looking for
# them (a SID may legitimately contain NUL bytes, e.g. in the identifier
# authority or a sub-authority), so trim_sid does not strip NULs: it cuts
# at the length the SID's own count gives.  The rows below pin both
# halves: padding (NULs or not) goes, and bytes the count calls for stay.
#
# Nothing here needs Windows: it is plain string handling, so it is
# tested on every platform and the Windows-only check in
# 30-win32-process-sid.t only has to confirm the real API.

use_ok 'File::Util::SecureDir'
or BAIL_OUT 'File::Util::SecureDir failed to load';

my $trim = do { no warnings 'once'; $File::Util::SecureDir::trim_sid };

is ref $trim, 'CODE', 'trim_sid hook is a coderef'
or BAIL_OUT 'trim_sid hook is missing';

########################################################################
# fixtures
########################################################################

my $make_sid
= sub( @sub )
{
    pack 'C C x4 n V*', 1, scalar @sub, 5, @sub
};

my $sid_5       = $make_sid->( 21, 1, 2, 3, 4 );
my $sid_1       = $make_sid->( 18 );

########################################################################
# the metadata: one input, one expected result per row
########################################################################

my @casez
= (
    {
        name    => 'trim_sid: an exact SID is unchanged'
      , input   => $sid_5
      , expect  => $sid_5
    }
  , {
        name    => 'trim_sid: NUL padding to 400 bytes is removed'
      , input   => $sid_5 . ( "\0" x ( 400 - length $sid_5 ) )
      , expect  => $sid_5
    }
  , {
        name    => 'trim_sid: a one sub-authority SID is trimmed'
      , input   => $sid_1 . ( "\0" x 100 )
      , expect  => $sid_1
    }
  , {
        name    => 'trim_sid: non-NUL trailing junk is removed'
      , input   => $sid_5 . 'junk'
      , expect  => $sid_5
    }
  , {
        name    => 'trim_sid: a SID shorter than its count is returned as is'
      , input   => substr( $sid_5, 0, 12 )
      , expect  => substr( $sid_5, 0, 12 )
    }
  , {
        name    => 'trim_sid: input shorter than the header is returned as is'
      , input   => "\1\1\0"
      , expect  => "\1\1\0"
    }
  , {
        name    => 'trim_sid: the empty string is returned as is'
      , input   => ''
      , expect  => ''
    }
);

for my $case ( @casez )
{
    my ( $name, $input, $expect ) = @{ $case }{ qw( name input expect ) };

    is $trim->( $input ), $expect, $name;
}

done_testing;
