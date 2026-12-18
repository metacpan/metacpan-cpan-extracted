########################################################################
# housekeeping
########################################################################
use v5.36;

use File::Temp  qw( tempdir );
use Test::More;

BEGIN
{
    use File::Basename          qw( dirname );
    use File::Spec::Functions   qw( catdir rel2abs );

    require lib;
    lib->import( rel2abs catdir dirname( $0 ), '..', 'lib' );
}

# Depends on 30-win32-process-sid.t: the SID the filter compares
# against.  The filter is set once per process, so this file ends in
# same_owner.
#
# A process running elevated creates directories owned by the
# Administrators group, not by its own SID, carrying a write ACE for its
# own user.  same_owner accepts Administrators and SYSTEM as owners, as
# it accepts root, and trusts a write ACE for the process SID, so this
# holds either way (22-judge_sd.t tests both on every platform).
#
# Skipped off MSWin32.  First run on Windows: CPAN Testers, v0.1.0,
# 2026-11-15, rejected the directory.  The likely cause, not confirmed
# on Windows: the smoker runs elevated and the write ACE for the process
# user was not trusted when Administrators owned the directory.  A
# failure now shows the directory's ACL and the process user.

use File::Util::SecureDir qw( filter=same_owner );

my $is_msw  = $^O eq 'MSWin32';
my $secure  = File::Util::SecureDir->new;

SKIP:
{
    $is_msw or skip 'Win32 owner SIDs need MSWin32', 1;

    my $dir     = tempdir( CLEANUP => 1 );
    my @clean   = $secure->filter_dirs( $dir );

    is scalar @clean, 1, 'same_owner: directory created by this process is accepted'
    or diag join '' => qx{ icacls "$dir" 2>&1 }, qx{ whoami /user 2>&1 };
}

done_testing;
