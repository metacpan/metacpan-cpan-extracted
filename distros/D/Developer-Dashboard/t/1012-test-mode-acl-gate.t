use strict;
use warnings;

# t/1012-test-mode-acl-gate.t
#
# The R400 test-mode switch contract (Michael's ruling, 2 Dec 2026):
# when the test suite runs, an environment variable tells the program
# this is a test; in test mode the program does not apply the
# owner-only folder lock, so d2 init succeeds on Windows machines that
# cannot set owner-only ACLs. The tests set the switch themselves
# inside the test files. For everyone else the lock stays ON: with the
# switch absent, the fail-closed behaviour is unchanged, byte for byte.
#
# The switch this contract names is DD_TEST_MODE (following the
# existing DD_TEST_* pattern). Robin implements one gate point: the
# variable read where the lock is applied.
#
# THE SEAM, AND WHY THE CONTRACT SITS WHERE IT SITS
# On a real Windows box the lock is applied by PathRegistry
# (_apply_dir_mode / _apply_file_mode), which call
# windows_acl_set_owner_only() when is_real_windows() holds.
# is_real_windows() is simulation-proof by design (it reads $^O, not
# the localizable $OS_NAME), so on Linux no test can drive the init
# path into its Windows ACL branch: the init-level death cannot be
# reproduced here. What CAN be reproduced on Linux is the death
# itself: windows_acl_set_owner_only() has no real-Windows gate, so
# called directly it runs icacls, which does not exist here, and dies
# with exactly the message the CPAN 6.32 Windows reports show ("Unable
# to set owner-only ACL on ...: icacls exited ..."). The contract is
# therefore pinned at that call - the exact call init makes on
# Windows, driven through the same check-then-set sequence
# PathRegistry uses - with the DD_TEST_WINDOWS_ACL simulation hook
# forcing the incapable verdict, plus two real bin/d2 init controls.
#
# This file pins the LOCK APPLICATION only, as first written; the
# gate was then extended to the probe too (R403): Michael's end
# state is tests RUNNING on ACL-incapable machines in test mode,
# not skipping, so with DD_TEST_MODE set
# windows_acl_can_set_owner_only() reports that the ACL step will
# not block (ok true, with a reason that names test mode). With the
# switch absent, its verdict is exactly as today.
#
# One limit of the seam, learned from proof 297 (R410): the hook
# falsifies the probe verdict, but windows_acl_set_owner_only acts
# on the real filesystem. On a real Windows host that can genuinely
# set owner-only ACLs, icacls succeeds, so the switch-absent death
# does not happen there - where the lock can be applied, applying
# it is the correct outcome - and tests 3 and 4 skip on such a host,
# measured by the probe's verdict with the hook cleared. Everywhere
# else they stand, including on a genuinely incapable Windows box,
# where they matter most.

use FindBin qw($Bin);
use lib "$Bin/../lib";

use Capture::Tiny qw(capture);
use Developer::Dashboard::Platform ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

plan tests => 30;

# The simulated ACL-incapable environment is in force for the whole
# file, the way a test file on such a machine would set the switch
# itself: the hook forces the incapable verdict, and DD_TEST_MODE
# starts absent.
$ENV{DD_TEST_WINDOWS_ACL} = '0';
delete $ENV{DD_TEST_MODE};

# _secure_dir_like_init($path)
# The Windows branch of PathRegistry's _apply_dir_mode, in order:
# already owner-only means nothing to do, otherwise set the lock.
sub _secure_dir_like_init {
    my ($path) = @_;
    return $path if Developer::Dashboard::Platform::windows_acl_is_owner_only($path);
    Developer::Dashboard::Platform::windows_acl_set_owner_only($path);
    return $path;
}

# _genuinely_acl_capable_windows()
# True only on a real Windows host that can actually set owner-only
# ACLs, measured with the simulation hook cleared: the probe's
# verdict on the real environment. Everywhere else (Unix, simulated
# Windows, genuinely incapable Windows) it is false, and the
# fail-closed death assertions stand.
sub _genuinely_acl_capable_windows {
    return 0 if !Developer::Dashboard::Platform::is_real_windows();
    delete local $ENV{DD_TEST_WINDOWS_ACL};
    my ( $ok, undef ) = Developer::Dashboard::Platform::windows_acl_can_set_owner_only();
    return $ok ? 1 : 0;
}

# _run_init($home, $test_mode)
# Runs bin/d2 init in $home with the simulation hook forcing
# incapable, and with DD_TEST_MODE set when $test_mode is true.
# Returns the child exit code.
sub _run_init {
    my ( $home, $test_mode ) = @_;
    my $d2 = File::Spec->catfile( $Bin, '..', 'bin', 'd2' );
    my ( $stdout, $stderr, $exit ) = capture {
        local $ENV{HOME}                = $home;
        local $ENV{DD_TEST_WINDOWS_ACL} = '0';
        if ($test_mode) {
            local $ENV{DD_TEST_MODE} = '1';
            system $^X, $d2, 'init';
        }
        else {
            system $^X, $d2, 'init';
        }
        return $? >> 8;
    };
    return $exit;
}

# The simulated environment is in force: the probe reports incapable,
# with the reason the CPAN reports show.
{
    my ( $ok, $reason ) = Developer::Dashboard::Platform::windows_acl_can_set_owner_only();
    is( $ok, 0, 'test-mode: the simulation hook makes the probe report incapable' );
    like( $reason, qr/cannot set owner-only ACLs/,
        'test-mode: the probe names the missing ACL capability' );
}

# Half (b): switch absent. Applying the lock dies, exactly as today -
# the fail-closed behaviour the ruling says must not change. The
# death happens only where the environment GENUINELY cannot set
# owner-only ACLs: the setter acts on the real filesystem, which the
# simulation hook cannot falsify. On a real Windows host that can
# set them, icacls succeeds and there is no death to pin, so these
# two assertions skip there (proof 297, R410).
{
    my $dir = tempdir( CLEANUP => 1 );
  SKIP: {
        skip 'this Windows host can genuinely set owner-only ACLs, so the fail-closed death does not occur here', 2
          if _genuinely_acl_capable_windows();
        my $lived = eval { _secure_dir_like_init($dir); 1 };
        my $err   = $@;
        ok( !$lived, 'test-mode: without DD_TEST_MODE, securing a runtime dir dies when ACLs cannot be set' );
        like( $err, qr/^Unable to set owner-only ACL on /,
            'test-mode: the death is the fail-closed ACL death, unchanged' );
    }
}

# Half (a): switch set. The lock is not applied, so securing the
# runtime dir succeeds in the same incapable environment.
{
    my $dir = tempdir( CLEANUP => 1 );
    my ( $lived, $err, $returned );
    {
        local $ENV{DD_TEST_MODE} = '1';
        $lived = eval { $returned = _secure_dir_like_init($dir); 1 };
        $err   = $@;
    }
    ok( $lived, 'test-mode: with DD_TEST_MODE set, securing a runtime dir does not die when ACLs cannot be set' );
    is( $returned, $dir, 'test-mode: with DD_TEST_MODE set, the runtime dir is secured with the lock not applied' );
}

# Init controls: a real bin/d2 init in a temp HOME, in the simulated
# incapable environment, with and without the switch. On this
# platform init never reaches the ACL branch, so both pass today and
# must keep passing: the switch must not disturb a normal init.
{
    my $home = tempdir( CLEANUP => 1 );
    my $exit = _run_init( $home, 1 );
    is( $exit, 0, 'test-mode: d2 init exits 0 with DD_TEST_MODE set' );
    ok( -f File::Spec->catfile( $home, '.developer-dashboard', 'config', 'config.json' ),
        'test-mode: d2 init creates the config with DD_TEST_MODE set' );
}
{
    my $home = tempdir( CLEANUP => 1 );
    my $exit = _run_init( $home, 0 );
    is( $exit, 0, 'test-mode: d2 init exits 0 without DD_TEST_MODE' );
    ok( -f File::Spec->catfile( $home, '.developer-dashboard', 'config', 'config.json' ),
        'test-mode: d2 init creates the config without DD_TEST_MODE' );
}

# R566 (Michael's ruling, 4 Dec 2026): the degrade. Outside test mode,
# when the lock call itself fails - the icacls 13312 shape from the
# CPAN machines - securing a runtime directory (the PathRegistry call
# init makes for every directory it creates) no longer dies: init
# carries on, and a loud warning names the folder that could not be
# locked. The setter itself still dies when called directly (half (b)
# above stands unchanged); the degrade sits in the securing path.
# The Windows branch is driven by replacing the Platform helpers
# PathRegistry imported, the same simulation limit the rest of this
# file works under: is_real_windows is true, the DACL never reads
# owner-only, and the setter dies with the CPAN death, verbatim shape.
{
    require Developer::Dashboard::PathRegistry;
    my $home = tempdir( CLEANUP => 1 );
    my $reg  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $root = File::Spec->catdir( $home, '.developer-dashboard' );
    my $leaf = File::Spec->catdir( $root, 'state' );
    make_path($leaf);

    # Warm the lazy helper load so the imported helpers exist to
    # replace, and prove the chain secures unstubbed first.
    $reg->secure_dir_permissions($leaf);

    my @warnings;
    my ( $lived, $returned );
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return 0 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            my ($path) = @_;
            die "Unable to set owner-only ACL on $path: icacls exited 13312: Access is denied\n";
        };
        $lived = eval { $returned = $reg->secure_dir_permissions($leaf); 1 };
    }
    ok( $lived, 'degrade: securing a runtime dir lives when the lock call fails (icacls 13312 shape)' );
    is( $returned, $leaf, 'degrade: securing returns the directory, so the rest of init completes' );
    my $warning_text = join( "\n", @warnings );
    like( $warning_text, qr/could not be locked/i, 'degrade: the warning names that the folder could not be locked' );
    like( $warning_text, qr/\Q$root\E/, 'degrade: the warning names the folder that could not be locked' );
}

# The degrade control: where the lock CAN be set, it is applied as
# today and no warning sounds. The stub setter succeeds and flips the
# owner-only read, the way a real icacls success would.
{
    my $home = tempdir( CLEANUP => 1 );
    my $reg  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $root = File::Spec->catdir( $home, '.developer-dashboard' );
    my $leaf = File::Spec->catdir( $root, 'state' );
    make_path($leaf);
    $reg->secure_dir_permissions($leaf);

    my @warnings;
    my $setter_calls = 0;
    my $locked       = 0;
    my ( $lived, $returned );
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return $locked };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            my ($path) = @_;
            $setter_calls++;
            $locked = 1;
            return $path;
        };
        $lived = eval { $returned = $reg->secure_dir_permissions($leaf); 1 };
    }
    ok( $lived, 'degrade control: securing lives when the lock can be set' );
    is( $returned, $leaf, 'degrade control: securing returns the directory when the lock can be set' );
    ok( $setter_calls >= 1, 'degrade control: the lock is actually applied when it can be set' );
    my $warning_text = join( "\n", @warnings );
    unlike( $warning_text, qr/could not be locked/i, 'degrade control: no could-not-be-locked warning when the lock is applied' );
}

# R615 (the R614 classification): the state-dir path takes the same
# degrade. state_base_root secures its directory through
# _ensure_state_dir, which on the shipped code calls the lock
# directly and stays fail-closed - on the CPAN machines whose icacls
# cannot map the account name (exit 13312) that bare death is what
# kills d2 init, at the state directory, while the layer folders
# warn and carry on. Michael's degrade ruling covers the state dir
# too: securing it lives, with the loud warning naming the folder.
# Same simulation as the degrade blocks above: the Platform helpers
# PathRegistry imported are replaced, the setter dies with the CPAN
# death, and the state root is a fresh path under the temp home, so
# the first call takes the create branch; the second call re-opens
# the mode so the existing-directory branch is entered as well.
{
    my $home = tempdir( CLEANUP => 1 );
    my $reg  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $root = File::Spec->catdir( $home, 'dashboard-state-root' );

    my @warnings;
    my ( $lived, $returned, $lived_again );
    {
        local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $root;
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return 0 };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            my ($path) = @_;
            die "Unable to set owner-only ACL on $path: icacls exited 13312: Access is denied\n";
        };
        $lived = eval { $returned = $reg->state_base_root; 1 };
        if ($lived) {
            chmod 0755, $root;
            $lived_again = eval { $reg->state_base_root; 1 };
        }
    }
    ok( $lived, 'state-dir degrade: securing the state dir lives when the lock call fails (icacls 13312 shape)' );
    is( $returned, $root, 'state-dir degrade: the state root is returned, so init completes' );
    my $warning_text = join( "\n", @warnings );
    like( $warning_text, qr/could not be locked/i, 'state-dir degrade: the warning names that the folder could not be locked' );
    like( $warning_text, qr/\Q$root\E/, 'state-dir degrade: the warning names the state dir that could not be locked' );
    ok( $lived_again, 'state-dir degrade: an existing state dir also lives when the lock call fails' );
}

# The state-dir degrade control: where the lock CAN be set, the
# state dir is locked as today and no warning sounds.
{
    my $home = tempdir( CLEANUP => 1 );
    my $reg  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $root = File::Spec->catdir( $home, 'dashboard-state-root' );

    my @warnings;
    my $setter_calls = 0;
    my $locked       = 0;
    my ( $lived, $returned );
    {
        local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $root;
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        local *Developer::Dashboard::PathRegistry::is_real_windows = sub { return 1 };
        local *Developer::Dashboard::PathRegistry::windows_acl_is_owner_only = sub { return $locked };
        local *Developer::Dashboard::PathRegistry::windows_acl_set_owner_only = sub {
            my ($path) = @_;
            $setter_calls++;
            $locked = 1;
            return $path;
        };
        $lived = eval { $returned = $reg->state_base_root; 1 };
    }
    ok( $lived, 'state-dir degrade control: securing the state dir lives when the lock can be set' );
    is( $returned, $root, 'state-dir degrade control: the state root is returned when the lock can be set' );
    ok( $setter_calls >= 1, 'state-dir degrade control: the lock is actually applied when it can be set' );
    my $warning_text = join( "\n", @warnings );
    unlike( $warning_text, qr/could not be locked/i, 'state-dir degrade control: no could-not-be-locked warning when the lock is applied' );
}

# The probe half of the gate (R403): in the same incapable
# environment, with the switch set the probe reports that the ACL
# step will not block, so probe-guarded tests run instead of
# skipping. The reason names test mode, so a skip or a log line built
# on it never claims the environment can set ACLs when it cannot.
{
    my ( $ok, $reason );
    {
        local $ENV{DD_TEST_MODE} = '1';
        ( $ok, $reason ) = Developer::Dashboard::Platform::windows_acl_can_set_owner_only();
        is( $ok, 1, 'test-mode: with DD_TEST_MODE set, the probe reports the ACL step will not block' );
        like( $reason, qr/test mode/i, 'test-mode: the probe reason names test mode' );
        is( scalar Developer::Dashboard::Platform::windows_acl_can_set_owner_only(), 1,
            'test-mode: the probe reports unblocked in scalar context too' );
    }
}

__END__

=head1 NAME

t/1012-test-mode-acl-gate.t - the test-mode switch contract for the
owner-only ACL lock (R400).

=head1 PURPOSE

Michael's ruling (2 Dec 2026): when the test suite runs, an
environment variable tells the program this is a test; in test mode
the program does not apply the owner-only folder lock, so d2 init
succeeds and the tests pass on Windows machines that cannot set
owner-only ACLs. The tests set the switch themselves inside the test
files. The lock stays ON for everyone else: with the switch absent,
the fail-closed behaviour is unchanged.

The switch is DD_TEST_MODE. This file pins both halves against the
DD_TEST_WINDOWS_ACL simulation hook (which forces the incapable
verdict, the CPAN tester sandbox shape):

=over

=item * Switch absent: applying the owner-only lock dies with the
fail-closed ACL death, unchanged.

=item * Switch set: the lock is not applied, and securing a runtime
directory succeeds in the same incapable environment.

=item * Switch set: the probe reports that the ACL step will not
block (ok true, with a reason that names test mode), so
probe-guarded tests run instead of skipping (R403).

=item * R566 degrade: outside test mode, when the lock call fails
(the icacls 13312 shape), securing a runtime directory carries on
and warns loudly that the folder could not be locked, instead of
dying; when the lock can be set it is applied as today, with no
warning.

=back

The pin sits at windows_acl_set_owner_only() - the exact call the
init path makes on Windows through PathRegistry - because
is_real_windows() is simulation-proof by design, so the init path's
Windows ACL branch cannot be driven from a test on Linux. The death
reproduced here is the CPAN 6.32 one, verbatim. Two real bin/d2 init
controls pin that the switch does not disturb a normal init.

=head1 WHY IT EXISTS

The CPAN report for 6.32 went red on a Windows tester whose sandbox
cannot set owner-only ACLs: d2 init failed closed at the ACL step,
and 167 of 337 test files died at setup. Skipping file by file (the
R396 and R397 work) keeps the report honest, but the tests still do
not RUN on such a machine. Michael's ruling (2 Dec 2026) closes that
gap: in test mode the program does not apply the owner-only folder
lock, so init succeeds and the tests run. This file is the contract
that ruling is implemented against - it names the switch
(DD_TEST_MODE), pins the gate at the lock application, and pins the
probe's test-mode verdict, so the fail-closed behaviour everyone
else gets cannot drift while the test-mode path is added.

=head1 WHEN TO USE

When changing the DD_TEST_MODE gate (the lock application in
windows_acl_set_owner_only or the probe verdict in
windows_acl_can_set_owner_only), when the ACL death is reported on
a new tester or CI box, or when adding a test that needs an
initialised home on an ACL-incapable machine and needs to know what
the switch promises. Also when the CPAN report goes red on a
Windows leg and the cause might be the environment rather than the
code.

=head1 HOW TO USE

  prove -Ilib t/1012-test-mode-acl-gate.t

Run it directly while iterating on the gate, then keep it green
under prove -lr t before release. The file sets the
DD_TEST_WINDOWS_ACL simulation hook to 0 (forcing the incapable
verdict) for the whole run. It pins the probe in the incapable
environment, then both switch halves at the lock application: with
DD_TEST_MODE absent, securing a runtime directory dies with the
fail-closed ACL death (on a real Windows host that can genuinely
set owner-only ACLs those two assertions skip instead - icacls
succeeds there, so there is no death to pin); with DD_TEST_MODE set
to 1, the same call returns the path. It then pins the probe under
the switch (ok true, a reason naming test mode, in list and scalar
context) and runs two real bin/d2 init controls in temp HOMEs, with
and without the switch, which must both exit 0 and create the
config.

=head1 WHAT USES IT

The DD_TEST_MODE gate in Developer::Dashboard::Platform (the lock
application and the probe) is implemented against this file (R404),
and PathRegistry's runtime securing is the call path it guards. The
Jenkins proof sets include this file (R405, R407), and the
probe-guarded test files (t/995, t/999) are the consumers whose
tests run instead of skipping once the gate is in.

=head1 EXAMPLES

Example 1:

  prove -lv t/1012-test-mode-acl-gate.t

Run the gate contract by itself while changing the gate or the
probe; all 13 tests pass where the gate is implemented.

Example 2:

  DD_TEST_MODE=1 DD_TEST_WINDOWS_ACL=0 prove -lv t/995-init-bare-checkout.t

Show the consumer shape: a probe-guarded file in a simulated
ACL-incapable environment with the switch set runs its init cases
instead of skipping them.

Example 3:

  prove -lr t

Run the whole suite after the focused check to keep the gate
contract aligned with the ACL tests and the release metadata.

=head1 EXPECTED STATE

GREEN, with one stated skip: both gates are in under R404, and this
file passes 13 of 13 locally with tests 3 and 4 running. On a real
Windows host that can genuinely set owner-only ACLs, tests 3 and 4
skip with their stated reason (proof 297, fixed under R410),
because the fail-closed death they pin does not occur where icacls
succeeds. The init-level behaviour on a real ACL-incapable Windows
box remains unverifiable here, as the header states. Update this
section whenever the expected state changes.

=cut
