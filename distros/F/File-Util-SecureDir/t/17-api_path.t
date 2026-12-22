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

# Why this test exists: Win32::API (0.84, Call.c) appends a 12-byte
# sentinel to the scalar given for each 'P' parameter and, after the
# call, compares the raw bytes at the end of the scalar with the
# sentinel; any difference croaks "parameter N had a buffer overflow".
# When the scalar has the UTF-8 flag on, the append upgrades the
# sentinel's bytes of 0x80 and up to two-byte sequences, so the tail
# never matches.  Pure ASCII does not help: string operations on a
# flagged string leave the flag on, and FindBin::libs paths arrive
# that way (CPAN Testers, v0.1.0, Strawberry 5.42.3; every FindBin::libs
# test that loaded SecureDir died).  So the API must never be given the
# caller's scalar: api_path returns ( $wide, $bytes ), a private byte
# string, UTF-16LE for the "W" call when the path is not ASCII.
#
# Nothing here needs Windows: the check is on the bytes handed over, and
# the sentinel append is simulated.  Only Windows can run the real call;
# 30-win32-process-sid.t and 31-win32-same_owner.t exercise it there.
# The fix has not yet been run on Windows.

use_ok 'File::Util::SecureDir'
or BAIL_OUT 'File::Util::SecureDir failed to load';

my $api_path = do { no warnings 'once'; $File::Util::SecureDir::api_path };

is ref $api_path, 'CODE', 'api_path hook is a coderef'
or BAIL_OUT 'api_path hook is missing';

########################################################################
# fixtures
########################################################################

my $flagged
= sub( $text )
{
    utf8::upgrade( $text );

    $text
};

# what Win32::API's Call.c does around the call, in raw bytes: append
# the sentinel to the scalar, then read the same number of raw bytes
# back from the end.

my $sentinel    = "\0\0\0\0" . "\xC8\xFF\x80\x81\x90\xA0\xB0\xFE";

my $tail_after_append
= sub( $scalar )
{
    my $copy = $scalar;

    $copy .= $sentinel;

    use bytes;

    substr $copy, -12
};

my $path        = 'C:\\Users\\lab\\work';
my $non_ascii   = "C:\\Users\\l\x{e9}a";
my $wide_char   = "C:\\Users\\\x{263a}";

########################################################################
# the condition: a flagged scalar breaks the sentinel check
########################################################################

isnt $tail_after_append->( $flagged->( $path ) ), $sentinel
, 'a UTF-8 flagged ASCII path does not keep the sentinel intact';

is $tail_after_append->( $path ), $sentinel
, 'an unflagged path keeps the sentinel intact';

########################################################################
# what the wrapper hands the API: one row, one result
########################################################################

my @casez
= (
    {
        name    => 'api_path: ASCII path uses the A call'
      , input   => $path
      , field   => 0
      , expect  => 0
    }
  , {
        name    => 'api_path: flagged ASCII path uses the A call'
      , input   => $flagged->( $path )
      , field   => 0
      , expect  => 0
    }
  , {
        name    => 'api_path: flagged ASCII path is passed as the same bytes'
      , input   => $flagged->( $path )
      , field   => 1
      , expect  => $path
    }
  , {
        name    => 'api_path: non-ASCII path uses the W call'
      , input   => $non_ascii
      , field   => 0
      , expect  => 1
    }
  , {
        name    => 'api_path: wide character path uses the W call'
      , input   => $wide_char
      , field   => 0
      , expect  => 1
    }
  , {
        name    => 'api_path: non-ASCII path is NUL-terminated UTF-16LE'
      , input   => $non_ascii
      , field   => 1
      , expect  => "C\0:\0\\\0U\0s\0e\0r\0s\0\\\0l\0\xE9\0a\0\0\0"
    }
  , {
        name    => 'api_path: wide character is encoded in UTF-16LE'
      , input   => $wide_char
      , field   => 1
      , expect  => "C\0:\0\\\0U\0s\0e\0r\0s\0\\\0\x3A\x26\0\0"
    }
);

for my $case ( @casez )
{
    my ( $name, $input, $field, $expect )
    = @{ $case }{ qw( name input field expect ) };

    is +( $api_path->( $input ) )[ $field ], $expect, $name;
}

########################################################################
# the bytes handed over survive the sentinel check
########################################################################

my @flag_casez
= (
    {
        name    => 'api_path: bytes for a flagged ASCII path are not flagged'
      , input   => $flagged->( $path )
    }
  , {
        name    => 'api_path: bytes for a non-ASCII path are not flagged'
      , input   => $non_ascii
    }
  , {
        name    => 'api_path: bytes for a wide character path are not flagged'
      , input   => $wide_char
    }
);

for my $case ( @flag_casez )
{
    my ( $name, $input ) = @{ $case }{ qw( name input ) };

    my ( undef, $bytes ) = $api_path->( $input );

    ok ! utf8::is_utf8( $bytes ), $name;
}

{
    my ( undef, $bytes ) = $api_path->( $flagged->( $path ) );

    is $tail_after_append->( $bytes ), $sentinel
    , 'api_path: the sentinel is intact after a flagged ASCII path';
}

########################################################################
# the caller's scalar is not touched
########################################################################

{
    my $caller  = $flagged->( $path );

    $api_path->( $caller );

    ok utf8::is_utf8( $caller ), 'api_path: the caller flag is unchanged';

    is $caller, $path, 'api_path: the caller value is unchanged';
}

{
    my $caller          = $path;
    my ( undef, $bytes) = $api_path->( $caller );

    $bytes .= 'x';

    is $caller, $path, 'api_path: the bytes are a copy, not the caller scalar';
}

done_testing;
