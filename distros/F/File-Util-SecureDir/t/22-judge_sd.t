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

# The Win32 decision: parsed SD info (as $parse_sd returns it, tested
# in 20-parse_sd.t), the filter level, and the process SID in; accept
# (1) or reject ('') out.  It takes everything as arguments, so it is
# tested here on every platform with hand-built SIDs and ACEs.

use_ok 'File::Util::SecureDir'
or BAIL_OUT 'File::Util::SecureDir failed to load';

my $judge = do { no warnings 'once'; $File::Util::SecureDir::judge_sd };

is ref $judge, 'CODE', 'judge_sd hook is a coderef'
or BAIL_OUT 'judge_sd hook is missing';

########################################################################
# fixtures: SIDs packed as in the SD (revision, count, 6-byte authority,
# sub-authorities), and access masks.
########################################################################

my $sid
= sub( $auth, @sub )
{
    pack 'C C x4 n V*', 1, scalar @sub, $auth, @sub
};

my %sidz
= (
    me          => $sid->( 5, 21, 1, 2, 3, 1001 )
  , stranger    => $sid->( 5, 21, 1, 2, 3, 1002 )
  , system      => $sid->( 5, 18 )
  , admins      => $sid->( 5, 32, 544 )
  , everyone    => $sid->( 1, 0 )
  , auth_users  => $sid->( 5, 11 )
  , users       => $sid->( 5, 32, 545 )
);

my $full    = 0x001F01FF;     # FILE_ALL_ACCESS
my $read    = 0x001200A9;     # read and execute, no write bits

# SD info as $parse_sd returns it: owner SID, allow ACEs, null DACL.

my $info
= sub( $owner, @acez )
{
    {
        owner     => $sidz{ $owner }
      , acez      => [ map { [ 0, $_->[1], $sidz{ $_->[0] } ] } @acez ]
      , null_dacl => ''
    }
};

# a %TEMP% subdirectory: SYSTEM, Administrators and the user have full
# control, inherited.

my @temp_acez   = ( [ system => $full ], [ admins => $full ], [ me => $full ] );

########################################################################
# cases: one decision per row
########################################################################

my @casez
= (
    {
        name    => 'level 1: null DACL rejected'
      , level   => 1
      , info    => { owner => $sidz{ me }, acez => [], null_dacl => 1 }
      , expect  => ''
    }
  , {
        name    => 'level 1: temp dir owned by me accepted'
      , level   => 1
      , info    => $info->( me => @temp_acez )
      , expect  => 1
    }
  , {
        name    => 'level 1: Everyone write rejected'
      , level   => 1
      , info    => $info->( me => @temp_acez, [ everyone => $full ] )
      , expect  => ''
    }
  , {
        name    => 'level 1: Authenticated Users write rejected'
      , level   => 1
      , info    => $info->( me => @temp_acez, [ auth_users => $full ] )
      , expect  => ''
    }
  , {
        name    => 'level 1: Users write rejected'
      , level   => 1
      , info    => $info->( me => @temp_acez, [ users => $full ] )
      , expect  => ''
    }
  , {
        name    => 'level 1: Everyone read-only accepted'
      , level   => 1
      , info    => $info->( me => @temp_acez, [ everyone => $read ] )
      , expect  => 1
    }
  , {
        name    => 'level 1: another user with write accepted'
      , level   => 1
      , info    => $info->( me => @temp_acez, [ stranger => $full ] )
      , expect  => 1
    }
  , {
        name    => 'level 2: null DACL rejected'
      , level   => 2
      , info    => { owner => $sidz{ me }, acez => [], null_dacl => 1 }
      , expect  => ''
    }
  , {
        name    => 'level 2: temp dir owned by me accepted'
      , level   => 2
      , info    => $info->( me => @temp_acez )
      , expect  => 1
    }
  , {
        name    => 'level 2: temp dir owned by Administrators (elevated) accepted'
      , level   => 2
      , info    => $info->( admins => @temp_acez )
      , expect  => 1
    }
  , {
        name    => 'level 2: another user with write rejected'
      , level   => 2
      , info    => $info->( me => @temp_acez, [ stranger => $full ] )
      , expect  => ''
    }
  , {
        name    => 'level 2: another user read-only accepted'
      , level   => 2
      , info    => $info->( me => @temp_acez, [ stranger => $read ] )
      , expect  => 1
    }
  , {
        name    => 'level 2: owned by another user, only the owner writes, accepted'
      , level   => 2
      , info    => $info->( stranger => [ stranger => $full ] )
      , expect  => 1
    }
  , {
        name    => 'level 2: Everyone write rejected'
      , level   => 2
      , info    => $info->( me => @temp_acez, [ everyone => $full ] )
      , expect  => ''
    }
  , {
        name    => 'level 3: temp dir owned by me accepted'
      , level   => 3
      , info    => $info->( me => @temp_acez )
      , expect  => 1
    }
  , {
        name    => 'level 3: temp dir owned by Administrators (elevated) accepted'
      , level   => 3
      , info    => $info->( admins => @temp_acez )
      , expect  => 1
    }
  , {
        name    => 'level 3: owned by SYSTEM accepted'
      , level   => 3
      , info    => $info->( system => [ system => $full ] )
      , expect  => 1
    }
  , {
        name    => 'level 3: owned by another user, only the owner writes, rejected'
      , level   => 3
      , info    => $info->( stranger => [ stranger => $full ] )
      , expect  => ''
    }
  , {
        name    => 'level 3: no owner rejected'
      , level   => 3
      , info    => { owner => '', acez => [], null_dacl => '' }
      , expect  => ''
    }
  , {
        name    => 'level 3: another user with write rejected'
      , level   => 3
      , info    => $info->( me => @temp_acez, [ stranger => $full ] )
      , expect  => ''
    }
);

for my $case ( @casez )
{
    my ( $name, $level, $info, $expect ) = @{ $case }{ qw( name level info expect ) };

    is $judge->( $info, $level, $sidz{ me } ), $expect, $name;
}

done_testing;
