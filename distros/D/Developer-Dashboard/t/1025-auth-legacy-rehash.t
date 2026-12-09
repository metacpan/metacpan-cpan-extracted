use strict;
use warnings FATAL => 'all';

use Digest::SHA qw(sha256_hex);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

# Item 71 gate: on a machine where two libcrypto implementations
# clash, loading the Auth chain can abort this process with
# signal 6 before any subtest can report. A probe child loads the
# chain first; only a positive clash classification skips, with
# the reason named. Any other probe outcome - clean, or an
# ordinary error this file itself should surface - lets the file
# run exactly as before. The detector is pinned both ways by
# t/1038-libcrypto-clash-probe.t.
BEGIN {
    require FindBin;
    require lib;
    lib->import( File::Spec->catdir( $FindBin::Bin, 'lib' ) );
    require Local::LibcryptoClashProbe;
    if ( Local::LibcryptoClashProbe->auth_chain_affected ) {
        print "1..0 # SKIP the Auth chain aborts on this machine (dual-libcrypto clash, item 71); the probe child showed the clash signature\n";
        exit 0;
    }
}

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::PathRegistry;

# ---------------------------------------------------------------------------
# Finding 3 (Hugo baseline scan): legacy single-round SHA-256 password
# records are still accepted, with no upgrade on login.
#
# A record written before stretching has no password_scheme label and a
# password_hash of sha256_hex( join ':', salt, username, password ). Such a
# record must not stay at raw SHA-256 cost forever: on its owner's next
# successful login the record is rehashed to the PBKDF2 scheme. These pins
# are written to the finding and the ruled set, not to any implementation:
# they drive verify_user and read the stored record afterwards.
#
# Timing is deliberately NOT pinned. The finding notes a legacy record is
# cheaper to verify than the absent-user decoy and so is distinguishable
# by timing until it upgrades; a timing assertion cannot bite reliably in
# a test, so the omission is a decision, recorded here, not a gap.
# ---------------------------------------------------------------------------

my $home  = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $auth  = Developer::Dashboard::Auth->new( files => $files, paths => $paths );

# write_legacy_record($username, $password, $role)
# Stores a pre-stretching record by hand, in the shape t/57 builds.
# Output: (file path, salt) for the record written.
sub write_legacy_record {
    my ( $username, $password, $role ) = @_;
    my $salt = "legacy-salt-for-$username";
    my $record = {
        username      => $username,
        role          => $role,
        salt          => $salt,
        password_hash => sha256_hex( join ':', $salt, $username, $password ),
        updated_at    => '2026-01-01T00:00:00Z',
    };
    my $file = File::Spec->catfile( $paths->users_root, "$username.json" );
    open my $fh, '>:raw', $file or die "Unable to write $file: $!";
    print {$fh} json_encode($record);
    close $fh;
    return ( $file, $salt );
}

sub slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    return scalar <$fh>;
}

# --- A successful legacy login upgrades the record, and it still verifies.

{
    my ( $file, $legacy_salt ) = write_legacy_record( 'upgrademe', 'legacy-pass-123', 'helper' );
    ok( $auth->verify_user( username => 'upgrademe', password => 'legacy-pass-123' ),
        'legacy record verifies on login' );
    my $stored = json_decode( slurp($file) );
    is( $stored->{password_scheme}, 'pbkdf2-hmac-sha256',
        'a successful legacy login leaves a PBKDF2 record afterwards' );
    is( $stored->{iterations}, 210_000,
        'the upgraded record carries the full 210,000 iteration work factor' );
    isnt( $stored->{salt}, $legacy_salt,
        'the upgraded record salt is fresh, never the legacy salt' );
    ok( $auth->verify_user( username => 'upgrademe', password => 'legacy-pass-123' ),
        'the upgraded record still verifies for its owner' );
    ok( !$auth->verify_user( username => 'upgrademe', password => 'wrong-password' ),
        'the upgraded record still rejects a wrong password' );
}

# --- A failed legacy login leaves the record unchanged.

{
    my ($file) = write_legacy_record( 'staylegacy', 'legacy-pass-456', 'helper' );
    my $before = slurp($file);
    ok( !$auth->verify_user( username => 'staylegacy', password => 'not-the-password' ),
        'a wrong password is rejected for a legacy record' );
    is( slurp($file), $before, 'a failed legacy login leaves the record unchanged' );
}

# --- A PBKDF2 record is untouched by its owner's login.

{
    $auth->add_user( username => 'alreadystretched', password => 'modern-pass-123', role => 'helper' );
    my $file = File::Spec->catfile( $paths->users_root, 'alreadystretched.json' );
    my $before = slurp($file);
    ok( $auth->verify_user( username => 'alreadystretched', password => 'modern-pass-123' ),
        'a PBKDF2 record verifies on login' );
    is( slurp($file), $before, 'a PBKDF2 record is untouched by a successful login' );
}

# --- Role and username are preserved exactly through the upgrade.

{
    my ($file) = write_legacy_record( 'bosslegacy', 'legacy-pass-789', 'admin' );
    ok( $auth->verify_user( username => 'bosslegacy', password => 'legacy-pass-789' ),
        'a legacy admin record verifies on login' );
    my $stored = json_decode( slurp($file) );
    is( $stored->{username}, 'bosslegacy', 'the username is preserved exactly through the upgrade' );
    is( $stored->{role}, 'admin', 'the role is preserved exactly through the upgrade' );
}

# --- No account-creation validations on the upgrade path: a legacy
#     password that predates the 8-character rule still logs in and
#     upgrades.

{
    my ($file) = write_legacy_record( 'shortlegacy', 'abc12', 'helper' );
    ok( $auth->verify_user( username => 'shortlegacy', password => 'abc12' ),
        'a legacy password shorter than the creation rule still logs in' );
    my $stored = json_decode( slurp($file) );
    is( $stored->{password_scheme}, 'pbkdf2-hmac-sha256',
        'the short legacy password record upgrades on login' );
}

# --- The failed-write shape, as ruled: the login still succeeds, the
#     record stays legacy, and a warning is emitted.

{
    my ($file) = write_legacy_record( 'writefail', 'legacy-pass-000', 'helper' );
    my $before = slurp($file);
    my @warnings;
    my $verified;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PathRegistry::atomic_write_secure = sub { die "simulated storage failure\n" };
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $verified = $auth->verify_user( username => 'writefail', password => 'legacy-pass-000' );
    }
    ok( $verified, 'the login still succeeds when the upgrade write fails' );
    is( slurp($file), $before, 'the record stays legacy when the upgrade write fails' );
    ok( ( grep { /unable to upgrade legacy password record/ } @warnings ),
        'a warning naming the failed upgrade is emitted' );
}

done_testing();

__END__

=head1 NAME

t/1025-auth-legacy-rehash.t - pins for the legacy password record upgrade on login (security finding 3)

=head1 PURPOSE

Pin the ruled behaviour for legacy password records: a legacy
record that logs in successfully is a PBKDF2 record afterwards at
210,000 iterations and still verifies; a failed legacy login
leaves the record unchanged; PBKDF2 records are untouched; role
and username are preserved exactly through the upgrade; no
add_user validations run on the upgrade path; the upgraded
record's salt is fresh, never the legacy salt; and when the
upgrade write itself fails, the login still succeeds, the record
stays legacy and a warning naming the failed upgrade is emitted.
Timing is not pinned - that omission is a ruling, not a gap.

=head1 WHY IT EXISTS

Finding 3 of Hugo's baseline security scan: legacy single-round
SHA-256 helper password records were still accepted with no
upgrade on login, and a legacy record was cheaper to verify than
the absent-user decoy, so it stayed distinguishable by timing.
The ruled remedy is a rehash to the PBKDF2 scheme on each
successful legacy login, best-effort so a failed write never
locks the user out.

=head1 WHEN TO USE

Run it when changing Auth.pm's verify path, the legacy upgrade
helper, either password hash scheme, or the user record store.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1025-auth-legacy-rehash.t

The file builds its user records in a temporary home and drives
the real verify path, including a forced write failure for the
best-effort pins, so it takes some seconds and touches nothing
outside its temporary directories.

=head1 WHAT USES IT

The finding 3 fix line: these pins written against the
developer's implementation branch first, the joined head then
proven on all five Jenkins legs before the pull request merged.

=head1 EXAMPLES

A legacy record for a user logs in with the correct password:
afterwards the stored record carries the PBKDF2 scheme at 210,000
iterations with a salt different from the legacy salt, and the
same password still verifies against it.

The upgrade write is forced to fail during a successful legacy
login: the login still succeeds, the stored record is still the
legacy record byte for byte, and the captured warnings include
the line naming the failed upgrade.

=head1 EXPECTED STATE

On master before the fix, exactly five of the eighteen tests fail
- the missing-upgrade reds - and the fence pins pass. On the
joined branch the whole file passes, and the neighbouring auth
suites stay green.

=cut
