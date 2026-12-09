use strict;
use warnings;

use Cwd qw(abs_path);
use Developer::Dashboard::PerlEnv;
use File::Path qw(make_path remove_tree);
use File::Spec;
use FindBin qw($RealBin);
use Test::More;
use version ();

plan skip_all => 'checkout-only dependency/security metadata gate; release tarballs exclude the security fixtures'
    if !-f 'SECURITY_CHECKS.md';
plan skip_all => 'cpan-audit is not installed; advisory fixture checks require the audit tool'
    if !-x '/usr/bin/cpan-audit' && !`command -v cpan-audit 2>/dev/null`;

# Unbuffered, because this file forks a subprocess for almost every assertion.
# Test::More's output is block-buffered when STDOUT is not a terminal, so each
# backtick inherited a copy of the not-yet-flushed TAP buffer, the child flushed
# it again on exit, and that text came back INSIDE the captured gate output. The
# result was duplicated TAP lines (126 and 127 were emitted twice), test numbers
# arriving out of order, and assertions matching against another case's report -
# which reads exactly like the gate attributing an advisory to the wrong
# distribution. Nothing was wrong with the gate.
STDOUT->autoflush(1);
STDERR->autoflush(1);

my $ROOT = abs_path( File::Spec->catdir( $RealBin, File::Spec->updir ) );
my $makefile = _slurp('Makefile.PL');
my $cpanfile = _slurp('cpanfile');
my $dist     = _slurp('dist.ini');
my $audit    = _slurp( File::Spec->catfile( 'script', 'cpan-audit-project' ) );
my $exclude  = _slurp('cpan-audit-exclusions.txt');
my $installer = _slurp('install.sh');
my $main_pod = _slurp( File::Spec->catfile( 'lib', 'Developer', 'Dashboard.pm' ) );
my $blank_env = _slurp( File::Spec->catfile( 'integration', 'blank-env', 'Dockerfile' ) );

my %secure_minimum = (
    'Archive::Tar'           => '3.10',
    'Archive::Zip'           => '1.61',
    'Capture::Tiny'          => '0.24',
    'Compress::Raw::Zlib'    => '2.220',
    'Cpanel::JSON::XS'       => '4.80',
    'Dancer2'                => '2.3.0',
    'Digest::MD5'            => '2.25',
    'Digest::SHA'            => '5.96',
    'HTML::Parser'           => '3.84',
    'HTTP::Date'             => '6.08',
    'HTTP::Tiny'             => '0.096',
    'IO::Compress::Gzip'     => '2.220',
    'IO::Uncompress::Gunzip' => '2.220',
    'JSON::XS'               => '4.05',
    'LWP::Protocol::https'   => '6.07',
    'LWP::UserAgent'         => '6.83',
    'Net::Cmd'               => '3.17',
    'Plack'                  => '1.0057',
    'Pod::Text'              => '6.1.1',
    'Socket'                 => '2.041',
    'Starman'                => '0.4019',
    'Storable'               => '3.41',
    'Template'               => '3.103',
    'XML::Parser'            => '2.48',
    'YAML'                   => '1.30',
    'YAML::XS'               => '0.903.0',
);

like( $makefile, qr/MIN_PERL_VERSION\s*=>\s*'5\.40\.5'/, 'Makefile.PL keeps the installable Perl 5.40.5 floor (the first 5.40 release carrying all five fixable interpreter advisories)' );
like( $cpanfile, qr/requires\s+'perl'\s*,\s*'5\.40\.5'\s*;/, 'cpanfile keeps the installable Perl 5.40.5 floor' );
like( $dist, qr/^perl = 5\.40\.5$/m, 'dist.ini keeps the installable Perl 5.40.5 floor' );

for my $module ( sort keys %secure_minimum ) {
    my $version = $secure_minimum{$module};
    like(
        $makefile,
        qr/['"]\Q$module\E['"]\s*=>\s*['"]\Q$version\E['"]/,
        "Makefile.PL pins $module at its secure minimum $version",
    );
    like(
        $cpanfile,
        qr/requires\s+['"]\Q$module\E['"]\s*,\s*['"]\Q$version\E['"]\s*;/,
        "cpanfile pins $module at its secure minimum $version",
    );
    like(
        $dist,
        qr/^\Q$module\E = \Q$version\E$/m,
        "dist.ini pins $module at its secure minimum $version",
    );
}

# The carrier loop above is a consistency check: it would pass just as
# happily if this table and every manifest were lowered together. These
# assertions hold the table values themselves at or above the fixed releases
# the baseline security scan ruled on - Plack 1.0057 (1.0056 was never
# indexed, so it cannot deliver the CVE-2026-115825 fix), Dancer2 2.3.0
# (the release carrying the YAML and JSON serializer security fixes),
# JSON::XS 4.05 (seven advisories, including a heap out-of-bounds write in
# the JSON engine) and Net::Cmd 3.17 (the libnet floor declared through the
# module the libnet distribution ships, because libnet otherwise arrives
# only transitively at 3.15, below the CVE-2026-40558 Net::FTP PASV
# fix) and Starman 0.4019 (the fixed version for the four October Starman
# CVEs; this table's own Starman entry lagged the carriers at 0.4018 until
# finding E1, and is repaired in the table above) - in the shape t/15 uses
# for its DD-789 floors.
for my $secured_module ( [ 'Plack', '1.0057' ], [ 'Dancer2', '2.3.0' ], [ 'JSON::XS', '4.05' ], [ 'Net::Cmd', '3.17' ], [ 'Starman', '0.4019' ] ) {
    my ( $module, $fixed ) = @$secured_module;
    my $declared = $secure_minimum{$module};
    ok(
        defined $declared && $declared ne '0' && version->parse($declared) >= version->parse($fixed),
        "the secure minimum for $module is at least $fixed, so the gate cannot permit a release below the security fix"
    ) or diag( "secure minimum for $module is " . ( defined $declared ? "'$declared'" : 'undefined' ) );
}

like( $audit, qr/^#!\/usr\/bin\/env bash$/m, 'audit gate has a bash shebang so set -o pipefail is recognized' );
like( $audit, qr/BASH_VERSION/, 'audit gate detects being run under a non-bash shell and exits 2' );

like( $audit, qr/set -euo pipefail/, 'audit gate fails closed on command errors' );
unlike( $audit, qr/--exit-zero/, 'audit gate never suppresses an advisory exit status' );
like( $audit, qr/cpan-audit installed/, 'audit gate scans installed distributions rather than host-contaminated metadata ranges' );
like( $audit, qr/--perl/, 'audit gate includes the isolated Perl runtime in its scan' );
like( $audit, qr/--exclude-file/, 'audit gate consumes the reviewed advisory disposition file' );
like( $audit, qr/Plack::Middleware::XSendfile/, 'audit gate guards against Plack XSendfile use before applying its disposition' );
like( $audit, qr/File::Temp.*safe_level/s, 'audit gate guards activation of the vulnerable File::Temp safety checks before applying its disposition' );
like( $audit, qr/Dancer2::Session/, 'audit gate guards activation of Dancer2 session handling before applying its disposition' );
like( $audit, qr/Pod::Text.*6\.1\.1/s, 'audit gate verifies the fixed Pod::Text loaded from the isolated root before dispositioning podlators' );
like( $audit, qr/\$repo_root\/app\.psgi/, 'audit gate scans the shipped PSGI activation surface' );

my @exclusions = grep { /\S/ && !/^\s*#/ } split /\n/, $exclude;
is_deeply(
    \@exclusions,
    [ qw(CPANSA-Plack-2026-7381 CPANSA-File-Temp-2011-4116 CPANSA-Dancer2-2026-13577 CPANSA-String-Compare-ConstantTime-2024-13939 CPANSA-podlators-2026-82560) ],
    'only exact reviewed advisory IDs with matching executable guards are excluded',
);

# The GitHub workflow expectations that stood here are retired (item 77):
# they pinned .github/workflows/test.yml, which the tree no longer
# carries - the workflows were consolidated away in 7f63776b and Jenkins
# is the CI this tree runs on. A pin over a file that does not exist can
# never run, and while the old coupled guard stood, its absence also
# silenced every live pin in this file. The audit gate's CI wiring is
# exercised by the Jenkins proofs; nothing here asserts it any more.
like( $installer, qr/PERLBREW_PERL="\$\{DD_INSTALL_PERLBREW_PERL:-perl-5\.44\.0\}"/, 'bootstrap fallback builds the hardened Perl 5.44 runtime' );
like( $installer, qr/MIN_PERL_VERSION='5\.040005'/, 'bootstrap accepts host Perl releases from 5.40.5 and only builds the perlbrew fallback below that floor' );

# The Jenkins bootstrap cluster is the other half of the floor move: it
# names the Perl a fresh test node builds, and it must move with the
# floor or the nodes keep building the interpreter the floor retired.
# These pins hold the cluster assignments at their 5.40.5 values (name,
# numeric and short forms) and leave no 5.38.2 anywhere in the
# installer - the prose lines describe the same build and move with the
# assignments.
like( $installer, qr/^JENKINS_PERL_NAME='perl-5\.40\.5'$/m, 'Jenkins bootstrap builds perl-5.40.5 by name' );
like( $installer, qr/^JENKINS_PERL_NUMBER='5\.040005'$/m,   'Jenkins bootstrap expects the built Perl to report exactly 5.040005' );
like( $installer, qr/^JENKINS_PERL_SHORT='5\.40\.5'$/m,     'Jenkins bootstrap short name is 5.40.5' );
unlike( $installer, qr/5\.38\.2/,  'no 5.38.2 remains anywhere in install.sh - the bootstrap prose moved with the cluster' );
unlike( $installer, qr/5\.038002/, 'no 5.038002 remains anywhere in install.sh' );
like( $main_pod, qr/hardened Perl baseline:\s+C<5\.44>/, 'installation documentation names the hardened Perl baseline' );
like( $main_pod, qr/perlbrew --notest install perl-5\.44\.0/, 'installation documentation names the hardened rescue Perl' );
like( $blank_env, qr/\AFROM\s+perl:5\.44-threaded-bookworm\@sha256:[0-9a-f]{64}\b/, 'blank-environment E2E uses a digest-pinned hardened Perl image' );

ok( -f File::Spec->catfile( $ROOT, 't', 'features', 'dd392-cve-remediation.feature' ), 'BDD feature for DD-392 is tracked' );

# Executable proof: the gate refuses to run under a non-bash shell.
my $gate = File::Spec->catfile( $ROOT, 'script', 'cpan-audit-project' );
{
    my $bad_pod_text_root = File::Spec->catdir( $ROOT, ".t107-bad-pod-text-root-$$" );
    my $pod_text_file = File::Spec->catfile( $bad_pod_text_root, 'Pod', 'Text.pm' );
    make_path( File::Spec->catdir( $bad_pod_text_root, 'Pod' ) );
    _write_file( $pod_text_file, "package Pod::Text;\nour \$VERSION = '6.0.2';\n1;\n" );
    my ( $bad_rc, $bad_out ) = _run_gate($bad_pod_text_root);
    is( $bad_rc, 1, 'audit gate rejects the affected Pod::Text version as a disposition-guard failure' );
    like( $bad_out, qr/Pod::Text security floor failed.*6\.0\.2.*6\.1\.1/s,
        'the gate names both the loaded affected version and the required fixed floor' );
    unlike( $bad_out, qr/Collecting all installed modules/,
        'the gate refuses before the installed scan can mistake a core module for the audited dependency' );
    remove_tree($bad_pod_text_root);
}

my $sh_rc = 0;
{
    local $ENV{PATH} = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';
    local $ENV{PERL5LIB} = $ENV{PERL5LIB} // '';
    my $sh_out = `sh $gate /tmp/nonexistent-root 2>&1`;
    $sh_rc = ${^CHILD_ERROR_NATIVE} >> 8;
    isnt( $sh_rc, 0, 'audit gate refuses to execute under sh (no silent pipefail)' );
    like( $sh_out, qr/bash/, 'audit gate tells the caller it must run under bash' );
}

# Executable proof: the gate returns 2 on usage errors and never succeeds.
{
    my $bogus_rc = 0;
    my $bogus_out = `bash $gate /tmp/nonexistent-root 2>&1`;
    $bogus_rc = ${^CHILD_ERROR_NATIVE} >> 8;
    is( $bogus_rc, 2, 'audit gate exits 2 when the isolated root is missing' );
    like( $bogus_out, qr/Usage:/, 'audit gate prints a usage diagnostic on missing root' );
}

# Executable proof: quoted and bareword Plack builder activation invalidate the XSendfile disposition.
for my $activation ( q{enable 'XSendfile'}, q{enable XSendfile} ) {
    # The fixture name carries this process's id. It is written into the shared
    # lib/ tree, scanned, then unlinked - and the reminder can have several agents
    # working this same checkout at once (DD-521). With a fixed name, one run's
    # unlink deletes the file another run is about to scan, that run's gate finds
    # nothing, and a SECURITY GATE REPORTS CLEAN because a different process
    # removed the evidence. Observed three times while working DD-517, with a
    # different case failing each time.
    my $fixture = File::Spec->catfile( $ROOT, 'lib', "T107XSendfileFixture$$.pm" );
    my $scan_root = File::Spec->catdir( $ROOT, ".t107-guard-root$$" );
    make_path($scan_root);
    _write_file( $fixture, "use Plack::Builder;\nbuilder { $activation; sub { [ 200, [], [] ] } };\n" );
    my ( $rc, $out ) = _run_gate($scan_root);
    isnt( $rc, 0, "audit gate rejects Plack builder activation: $activation" );
    like( $out, qr/CPANSA-Plack-2026-7381 exclusion invalid/, "$activation reports its exact advisory disposition" );
    unlink $fixture or die "unlink $fixture: $!";
    remove_tree($scan_root);
}

# Executable proof: every public constructor at MEDIUM/HIGH invalidates the File::Temp disposition.
for my $case (
    [ MEDIUM => 'tempfile' ],
    [ MEDIUM => 'tempdir' ],
    [ HIGH   => 'tempfile' ],
    [ HIGH   => 'tempdir' ],
) {
    my ( $level, $constructor ) = @$case;
    my $fixture = File::Spec->catfile( $ROOT, 'lib', "T107FileTempFixture$$.pm" );
    my $scan_root = File::Spec->catdir( $ROOT, ".t107-guard-root$$" );
    make_path($scan_root);
    _write_file(
        $fixture,
        "use File::Temp qw($constructor);\n"
          . "File::Temp->safe_level( File::Temp::$level );\n"
          . "$constructor();\n",
    );
    my ( $rc, $out ) = _run_gate($scan_root);
    isnt( $rc, 0, "audit gate rejects File::Temp $level $constructor activation" );
    like( $out, qr/CPANSA-File-Temp-2011-4116 exclusion invalid/, "$level $constructor reports its exact advisory disposition" );
    unlink $fixture or die "unlink $fixture: $!";
    remove_tree($scan_root);
}

# Executable proof: a real vulnerable installed module remains fatal when it is
# not excluded. One case per module that %secure_minimum floors purely because
# of an advisory, so the declared pin is backed by a demonstrated detection at
# the exact affected version rather than by a version string in three files.
for my $case (
    {
        module   => 'HTTP::Tiny',
        file     => [ 'HTTP', 'Tiny.pm' ],
        dist     => 'HTTP-Tiny',
        version  => '0.086',
        advisory => 'CPANSA-HTTP-Tiny-2026-7017',
    },
    {
        module   => 'HTTP::Date',
        file     => [ 'HTTP', 'Date.pm' ],
        dist     => 'HTTP-Date',
        version  => '6.06',
        advisory => 'CPANSA-HTTP-Date-2026-14741',
    },
    {
        module   => 'HTML::Parser',
        file     => [ 'HTML', 'Parser.pm' ],
        dist     => 'HTML-Parser',
        version  => '3.83',
        advisory => 'CPANSA-HTML-Parser-2026-8829',
    },
    {
        module   => 'Cpanel::JSON::XS',
        file     => [ 'Cpanel', 'JSON', 'XS.pm' ],
        dist     => 'Cpanel-JSON-XS',
        version  => '4.38',
        advisory => 'CPANSA-Cpanel-JSON-XS-2026-9334',
    },
    {
        module   => 'YAML',
        file     => ['YAML.pm'],
        dist     => 'YAML',
        version  => '0.86',
        advisory => 'CPANSA-YAML-2019-01',
    },
) {
    # One root per case, named after the distribution, so a case that dies
    # leaves evidence under its own name instead of a shared path the next case
    # inherits.
    #
    # This is hygiene, NOT the fix for the erratic results that were seen here -
    # those were the buffered TAP described at the top of this file, and the
    # distribution names in the mismatched failures were a symptom of that, not
    # of the fixture path. A path-per-case was tried first on the theory that the
    # audit was answering about contents it had seen before, and it did not
    # help: the runs stayed erratic until STDOUT was unbuffered.
    my $bad = File::Spec->catdir( $ROOT, ".t107-bad-root-$case->{dist}-$$" );
    my @file = @{ $case->{file} };
    my $leaf = pop @file;
    my $fixture = File::Spec->catfile( $bad, @file, $leaf );
    make_path( File::Spec->catdir( $bad, @file ) );
    _write_file( $fixture, "package $case->{module};\nour \$VERSION = '$case->{version}';\n1;\n" );
    my ( $bad_rc, $bad_out ) = _run_gate($bad);
    # FIVE, not merely non-zero. "Non-zero" is satisfied by every way this gate can
    # fail, including the ones where it never audited anything - a usage error (2),
    # a wrong subject (3), a tool that could not run (4). Measured on 2026-09-06:
    # while a corpus guard was refusing before the audit, this assertion PASSED
    # through the entire window in which its two siblings below were failing, so a
    # gate that had looked at nothing was certified as having found something.
    # 5 is the advisories-found status, and no path that skips the audit can reach it.
    is( $bad_rc, 5, "audit gate reports a real vulnerable $case->{dist} fixture as a FINDING (5), not merely non-zero" );
    like(
        $bad_out,
        qr/\Q$case->{dist}\E.*\Q$case->{version}\E.*advisor/is,
        "audit output attributes failure to vulnerable $case->{dist} $case->{version}",
    );
    like( $bad_out, qr/\Q$case->{advisory}\E/, "vulnerable $case->{dist} fixture reports the expected advisory ID" );
    remove_tree($bad);
}

# Executable proof: an audit that could not run is reported as UNUSABLE (4) and
# never as a finding (DD-517).
#
# Driven with a stub cpan-audit rather than by recreating the real breakage,
# because the real one needs two Perl installations to exist on the machine and
# would make this test pass on the developer box and skip on CI - the exact shape
# of environment dependence the gate is being fixed for (AC-3). The stub makes
# the DISTINCTION testable anywhere: what the gate must key on is whether the
# output names an advisory, not whether the status was non-zero.
{
    my $fake_bin  = File::Spec->catdir( $ROOT, ".t517-fake-bin$$" );
    my $scan_root = File::Spec->catdir( $ROOT, ".t517-scan-root$$" );
    make_path($fake_bin);
    make_path( File::Spec->catdir( $scan_root, 'Pod' ) );
    _write_file(
        File::Spec->catfile( $scan_root, 'Pod', 'Text.pm' ),
        "package Pod::Text;\nour \$VERSION = '6.1.1';\n1;\n",
    );
    my $stub = File::Spec->catfile( $fake_bin, 'cpan-audit' );

    # A tool that died before auditing: non-zero, a Perl diagnostic, no advisory.
    _write_file( $stub, "#!/bin/sh\nprintf '%s\\n' 'Perl API version v5.38.0 of encoding.c does not match v5.44.0' >&2\nexit 1\n" );
    chmod 0755, $stub or die "chmod $stub: $!";
    {
        local $ENV{PATH} = join ':', $fake_bin, '/usr/bin', '/bin';
        my $out = `bash $gate $scan_root 2>&1`;
        my $rc  = ${^CHILD_ERROR_NATIVE} >> 8;
        is( $rc, 4, 'a crashed cpan-audit is reported UNUSABLE (4), not as a finding' );
        isnt( $rc, 5, 'and is never reported with the advisories-found status' );
        isnt( $rc, 1, 'and never borrows the status the gate spends on its own disposition guards' );
        like( $out, qr/did not audit/, 'the gate says plainly that it audited nothing' );
        unlike( $out, qr/CPANSA-/, 'and invents no advisory to justify the non-zero exit' );
    }

    # A tool that ran and found something: also non-zero, but it names an
    # advisory. Same status class, opposite meaning - this is the case that
    # proves the gate is reading the output rather than just the exit code.
    _write_file( $stub, "#!/bin/sh\n" . _version_prologue() . "printf '%s\\n' 'HTTP-Tiny (have ==0.086) has 1 advisory'\nprintf '%s\\n' '  * CPANSA-HTTP-Tiny-2026-7010'\nexit 1\n" );
    chmod 0755, $stub or die "chmod $stub: $!";
    {
        local $ENV{PATH} = join ':', $fake_bin, '/usr/local/bin', '/usr/bin', '/bin';
        my $out = `bash $gate $scan_root 2>&1`;
        my $rc  = ${^CHILD_ERROR_NATIVE} >> 8;
        is( $rc, 5, 'an audit that names an advisory is a finding (5), even exiting 1' );
        like( $out, qr/CPANSA-HTTP-Tiny-2026-7010/, 'and its advisory reaches the reader unchanged' );
    }

    # A tool whose own dependencies are missing - the other way cpan-audit fails
    # before auditing, and it exits 2, which is the gate's usage-error status.
    _write_file( $stub, "#!/bin/sh\nprintf '%s\\n' \"Can't locate CPAN/DistnameInfo.pm in \\\@INC\" >&2\nexit 2\n" );
    chmod 0755, $stub or die "chmod $stub: $!";
    {
        local $ENV{PATH} = join ':', $fake_bin, '/usr/local/bin', '/usr/bin', '/bin';
        my $out = `bash $gate $scan_root 2>&1`;
        my $rc  = ${^CHILD_ERROR_NATIVE} >> 8;
        is( $rc, 4, 'a cpan-audit missing its own dependencies is UNUSABLE (4)' );
        isnt( $rc, 2, 'and is not mistaken for the caller making a usage error' );
    }

    # No tool at all is not a clean result either.
    #
    # The stub directory is emptied but the ordinary system directories stay on
    # PATH, because the subject is a missing cpan-audit and nothing else. Setting
    # PATH to the stub directory alone also hid /bin/bash, so the gate never ran,
    # the backtick returned undef, and the status came back as 72057594037927935
    # - a test failing for a reason that had nothing to do with what it asserts.
    unlink $stub or die "unlink $stub: $!";
    {
        local $ENV{PATH} = join ':', $fake_bin, '/usr/bin', '/bin';
        my $out = `bash $gate $scan_root 2>&1`;
        my $rc  = ${^CHILD_ERROR_NATIVE} >> 8;
        isnt( $rc, 0, 'a missing cpan-audit never reports the product clean' );
        is( $rc, 4, 'a missing cpan-audit is UNUSABLE (4) rather than a finding' );
        like( $out, qr/audited nothing|not on PATH/, 'and says the tool was missing' );
    }

    remove_tree($fake_bin);
    remove_tree($scan_root);
}

done_testing;

sub _slurp {
    my ($relative) = @_;
    my $path = File::Spec->catfile( $ROOT, split m{/}, $relative );
    return '' if !-f $path;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return defined $content ? $content : '';
}

# Purpose: the sh prologue every cpan-audit double needs so the gate's corpus
#          probe is answered the way the real binary answers it.
# Input:   none.
# Output:  a shell snippet answering --version and falling through otherwise.
#
# The gate establishes which advisory database it is auditing against before it
# audits (DD-790), so a double that ignores --version is an incomplete model of
# the binary: the gate refuses it as UNUSABLE, correctly, and every case in the
# block fails for a reason none of them is about. The stamp is today's, computed
# rather than written, so these files cannot start failing by the calendar.
sub _version_prologue {
    my @now   = gmtime(time);
    my $stamp = sprintf '%04d%02d%02d.001', $now[5] + 1900, $now[4] + 1, $now[3];
    return
        qq{for a in "\$\@"; do\n}
      . qq{  if [ "\$a" = "--version" ]; then\n}
      . qq{    echo "cpan-audit version 1.503 using:"\n}
      . qq{    echo "\tCPANSA::DB       $stamp"\n}
      . qq{    exit 0\n}
      . qq{  fi\ndone\n};
}

sub _run_gate {
    my ($root) = @_;
    # The production gate now requires an actual fixed Pod::Text from the
    # isolated dependency root before applying the reviewed podlators advisory
    # disposition. Give the unrelated advisory fixtures that same safe baseline;
    # an explicit affected-version fixture already present in its root is kept.
    my $pod_text_file = File::Spec->catfile( $root, 'Pod', 'Text.pm' );
    if ( !-f $pod_text_file ) {
        make_path( File::Spec->catdir( $root, 'Pod' ) );
        _write_file( $pod_text_file, "package Pod::Text;\nour \$VERSION = '6.1.1';\n1;\n" );
    }

    # The corpus guard (DD-790) is stood down for these cases, deliberately and
    # narrowly. Their subject is ATTRIBUTION - does a finding name the right
    # distribution and advisory id - and they read the host's real advisory
    # database to do it. Leaving the age check live would make them fail whenever
    # that database happened to be a fortnight old, which is a fact about the
    # machine and not about the code under test; it did exactly that on 2026-09-06,
    # turning thirteen attribution assertions red for a reason none of them names.
    # The freshness behaviour itself is owned by t/172-cpan-audit-database-age.t,
    # which shims the stamp and therefore tests it without depending on any host.
    local $ENV{CPAN_AUDIT_FRESH_DAYS} = 100_000;
    # The developer-machine locations come first so the gate runs against the
    # same tooling it does interactively, but the AMBIENT PATH and PERL5LIB are
    # appended rather than discarded. Replacing them outright baked one machine's
    # layout into the test: on CI the audit tool lives in audit-local/bin, HOME is
    # /home/runner, none of the paths below exist, and the gate failed with
    # "cpan-audit: command not found" - a tooling gap reported as an advisory
    # detection failure (DD-485).
    # The rescue Perl's OWN cpan-audit comes first, and it is listed before the
    # interpreter's bin rather than after it. Listing only perl-5.44.0/bin put
    # the 5.44 INTERPRETER on PATH while leaving its cpan-audit off it, so PATH
    # fell through to $HOME/perl5/bin and ran the copy installed for the system
    # Perl 5.38. A 5.44 interpreter then loaded 5.38 XS and died with "Perl API
    # version v5.38.0 of encoding.c does not match v5.44.0" before it could audit
    # anything - and died with status 1, which this gate already uses to mean a
    # disposition guard fired, so a tool that could not run was indistinguishable
    # from a real finding (DD-517). Pair the interpreter with its own tools.
    local $ENV{PATH} = join ':', grep { defined && length }
        File::Spec->catdir( $ENV{HOME}, 'perl5', 'perlbrew', 'perls', 'perl-5.44.0', 'local', 'bin' ),
        File::Spec->catdir( $ENV{HOME}, 'perl5', 'perlbrew', 'perls', 'perl-5.44.0', 'bin' ),
        File::Spec->catdir( $ENV{HOME}, 'perl5', 'bin' ),
        qw(/usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin),
        $ENV{PATH};
    # cpan-audit needs its OWN dependencies, which live beside it rather than in
    # the project's library tree. Once PATH found the tool on CI it then failed
    # with "Can't locate IO/Interactive.pm", because audit-local/lib/perl5 is
    # exported only for the two dedicated audit steps. Derive that directory from
    # wherever the binary actually is, so this works for an audit-local install,
    # a local::lib install, or a system one, without naming any of them.
    my @audit_lib;
    for my $dir ( split /:/, $ENV{PATH} ) {
        my $bin = File::Spec->catfile( $dir, 'cpan-audit' );
        next if !-x $bin;
        my $lib = File::Spec->catdir( $dir, File::Spec->updir, 'lib', 'perl5' );
        push @audit_lib, File::Spec->canonpath($lib) if -d $lib;
        last;
    }

    # Ask the interpreter that will actually run cpan-audit what version it is,
    # then keep only ambient library entries that belong to THAT Perl.
    #
    # Appending the ambient PERL5LIB wholesale is what broke this gate (DD-517).
    # On a developer machine the ambient tree is the system Perl's local::lib,
    # and PERL5LIB entries are searched before core, so a 5.44 interpreter loaded
    # 5.38 XS and died with "Perl API version v5.38.0 of encoding.c does not
    # match v5.44.0". Pairing the executables was necessary but not sufficient -
    # the paired tool still died on the mixed tree.
    #
    # Entries that name no version are kept: they are version-agnostic, and CI's
    # audit-local/lib/perl5 is one of them. Only a tree that announces a
    # DIFFERENT Perl is dropped, so this stays a fix for mixing rather than a
    # quiet narrowing of what the gate can see.
    my ($audit_perl) = grep { -x } map { File::Spec->catfile( $_, 'perl' ) } split /:/, $ENV{PATH};

    # Both probes run with PERL5LIB CLEARED, which is not tidiness - it is the
    # difference between the filter working and silently not working. Asking the
    # 5.44 interpreter its own version while the mixed 5.38 tree is still on
    # PERL5LIB makes it die on that tree before it can answer, so the probe
    # returned nothing, the filter was skipped as "no target known", and the
    # mixed tree survived. The first attempt at this fix failed exactly there,
    # and the only visible difference was that the gate died on Storable.c
    # instead of encoding.c.
    my $target = '';
    if ($audit_perl) {
        local $ENV{PERL5LIB} = '';
        $target = qx{$audit_perl -e 'printf "%vd", \$^V' 2>/dev/null};
    }
    my ($target_series) = $target =~ /\A(\d+\.\d+)/;

    # A library tree belongs to one Perl AS A WHOLE, so the ambient one travels
    # only when it is the audit interpreter's own.
    #
    # Filtering it entry by entry was tried and cannot work. Perl appends
    # $archname to every PERL5LIB directory itself, so keeping .../lib/perl5
    # silently keeps .../lib/perl5/x86_64-linux-gnu-thread-multi with it - and
    # that is where the XS is. Dropping the arch entry while leaving its parent
    # only changed which module died, from encoding.c to Storable.c.
    #
    # Same version as the Perl running this test means the ambient tree is that
    # Perl's own and is safe to pass on. That is the CI case, and the case the
    # append was added for (DD-485). A different version means it belongs to
    # somebody else.
    my ($running_series) = sprintf( '%vd', $^V ) =~ /\A(\d+\.\d+)/;
    my $same_perl = defined $target_series && defined $running_series && $target_series eq $running_series;
    my @ambient = $same_perl ? grep { defined && length } split /\Q@{[ Developer::Dashboard::PerlEnv::path_separator() ]}\E/, ( $ENV{PERL5LIB} // '' ) : ();

    local $ENV{PERL5LIB} = join Developer::Dashboard::PerlEnv::path_separator(), grep { defined && length }
        File::Spec->catdir( $ENV{HOME}, 'perl5', 'perlbrew', 'perls', 'perl-5.44.0', 'local', 'lib', 'perl5' ),
        @audit_lib,
        @ambient;
    my $out = `bash $gate $root 2>&1`;
    my $rc = ${^CHILD_ERROR_NATIVE} >> 8;
    return ( $rc, $out );
}

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
}

__END__

=head1 NAME

t/108-cpan-security-metadata.t - verify the DD-392 fail-closed CPAN vulnerability policy

=head1 PURPOSE

Verify synchronized secure dependency minimums, the hardened Perl baseline,
exact advisory exclusions, source non-applicability guards, and executable
fail-closed behavior for the project CPAN audit gate.

=head1 WHY IT EXISTS

Dependency metadata is copied across Makefile.PL, cpanfile, dist.ini, the
installer, and CI. A scanner-only test can miss drift or a gate that suppresses
its own exit status, so this acceptance test checks both declarations and real
shell execution.

The podlators finding needs an additional executable check because the CVE
affects C<Pod::Text>, while the installed scanner can attribute the distribution
through C<Pod::Man>'s independent version. The isolated-root gate verifies the
actual loaded C<Pod::Text> path and version before allowing the exact advisory
disposition; this test proves that an affected C<6.0.2> copy is rejected before
the installed scan runs.

=head1 WHEN TO USE

Run it whenever CPAN prerequisites, Perl bootstrap policy, audit exclusions, or
CI dependency installation changes.

=head1 HOW TO USE

Run C<prove -lv t/108-cpan-security-metadata.t> while iterating. Then run the
entire suite and the isolated C<script/cpan-audit-project> inventory before
advancing the CVE and TEST gates.

=head1 WHAT USES IT

The DD-392 acceptance gate, the normal C<prove -lr t> suite, CI, and release
verification use this test to keep security metadata synchronized.

=head1 EXAMPLES

Example 1:

  prove -lv t/108-cpan-security-metadata.t

Example 2:

  script/cpan-audit-project local/lib/perl5

=head1 AUTHOR

Developer Dashboard Contributors
