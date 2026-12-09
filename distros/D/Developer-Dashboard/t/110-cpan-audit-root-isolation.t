#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture_merged);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

my $ROOT = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $GATE = File::Spec->catfile( $ROOT, 'script', 'cpan-audit-project' );

plan skip_all => "audit gate not present at $GATE" if !-f $GATE;
plan skip_all => 'checkout-only audit documentation is not shipped in release tarballs'
    if !-f File::Spec->catfile( $ROOT, 'docs', 'gate-map.md' );

# _bash_binary()
# Purpose: resolve the bash interpreter that runs the gate. On Windows the
#          Git for Windows usr/bin directory is not on PATH (only Git\cmd
#          is), so a bare 'bash' is never found and system() fails before the
#          gate runs at all - every assertion about the gate then passes or
#          fails on the strength of a missing interpreter instead of the
#          gate's behaviour. Resolve bash.exe from the Git for Windows
#          install, mirroring the product's own lookup in
#          Developer::Dashboard::Platform::_git_for_windows_shell (derive the
#          Git root from the git on PATH, then try the conventional
#          %ProgramFiles% installs), and fall back to the bare name when no
#          Git bash is found.
# Input:   none.
# Output:  absolute bash path string on Windows when Git bash is found,
#          otherwise the bare name 'bash'.
sub _bash_binary {
    return 'bash' if $^O ne 'MSWin32';

    my @roots;
    my %seen;

    # git.exe lives in <root>\cmd, <root>\bin or <root>\mingw64\bin: strip
    # those trailing components to recover the Git install root.
    for my $dir ( split /;/, $ENV{PATH} // '' ) {
        my $git = File::Spec->catfile( $dir, 'git.exe' );
        next if !-f $git;
        my ( $volume, $dirs ) = File::Spec->splitpath($git);
        my @parts = grep { $_ ne '' } File::Spec->splitdir($dirs);
        pop @parts while @parts && $parts[-1] =~ /\A(?:cmd|bin|mingw64|mingw32)\z/i;
        my $root = File::Spec->catdir( $volume . File::Spec->rootdir(), @parts );
        push @roots, $root if !$seen{$root}++;
        last;
    }

    for my $program_files ( grep { defined && $_ ne '' } $ENV{ProgramFiles}, $ENV{'ProgramFiles(x86)'} ) {
        my $root = File::Spec->catdir( $program_files, 'Git' );
        push @roots, $root if !$seen{$root}++;
    }

    for my $root (@roots) {
        my $bash = File::Spec->catfile( $root, 'usr', 'bin', 'bash.exe' );
        return $bash if -f $bash;
    }
    return 'bash';
}

# _run_gate($root, %env)
# Purpose: execute the audit gate against a library root and report exactly what
#          it did, without letting a pipe launder the exit status.
# Input:   $root = the library root to audit; %env = extra environment pairs.
# Output:  a two-element list ($exit_status, $combined_output).
sub _run_gate {
    my ( $root, %env ) = @_;

    local @ENV{ keys %env } = values %env;
    # Convert Windows native paths to MSYS paths before Bash opens the script.
    # Use list-form system so the native Perl shell never strips backslashes.
    my @args = ( $GATE, $root );
    my $bash = 'bash';
    if ( $^O eq 'MSWin32' ) {
        for my $path (@args) {
            $path =~ s{\\}{/}g;
            $path =~ s{\A([A-Za-z]):}{'/' . lc($1)}e;
        }
        $bash = _bash_binary();
    }
    # The gate is a bash script that also calls dirname and grep, so the
    # interpreter alone is not enough: those helpers must resolve to the
    # Git for Windows tools as well. On this box a native coreutils
    # dirname is first on PATH and returns a C:/ spelling, which makes
    # the gate's own repo_root come out as /tmp/... (bash's pwd spells
    # the Windows temp directory that way) while the audited root keeps
    # the /c/... spelling it was given - so the gate's in-tree comparison
    # sees two spellings of the same tree and refuses a root inside the
    # checkout. Prepend the tool directory the interpreter came from, so
    # dirname and grep resolve to the MSYS tools and both sides agree.
    # Scoped to this call; a bare 'bash' leaves PATH untouched.
    my $path = $ENV{PATH} // '';
    if ( $bash ne 'bash' ) {
        my ( $volume, $bash_dir ) = File::Spec->splitpath($bash);
        $path = $volume . $bash_dir . ';' . $path;
    }
    local $ENV{PATH} = $path;
    my $status;
    my $out = capture_merged {
        system $bash, @args;
        $status = $?;
    };
    return ( $status < 0 ? 255 : ( $status >> 8 ), $out );
}

# _seed_root($dir)
# Purpose: make a directory look enough like a Perl library root that the gate
#          gets past its argument checks and reaches the isolation precondition.
# Input:   $dir = the directory to populate.
# Output:  the same directory path, now containing a distribution metadata dir.
sub _seed_root {
    my ($dir) = @_;
    make_path( File::Spec->catdir( $dir, '.meta', 'Fake-Dist-1.00' ) );
    return $dir;
}

# _slurp($path)
# Purpose: read a repository documentation file whole, failing loudly if it is
#          missing rather than letting an empty string satisfy an assertion.
# Input:   $path = absolute path to the file.
# Output:  the file's contents as a single string.
sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot read $path: $!";
    local $/ = undef;
    my $contents = <$fh>;
    close $fh or die "cannot close $path: $!";
    return $contents;
}

# A root OUTSIDE the repository working tree is a shared library tree, not an
# isolated product root. The gate must refuse it rather than reporting whatever
# unrelated software happens to be installed there as this product's exposure.
{
    my $outside = _seed_root( tempdir( CLEANUP => 1 ) );
    my ( $rc, $out ) = _run_gate($outside);

    is( $rc, 3, 'gate exits 3 - distinct from clean, finding and usage - on a non-isolated root' );
    like( $out, qr/not an isolated/i, 'gate says the root is not isolated' );
    like(
        $out,
        qr/Local::DeclaredChainAudit/,
        'gate names the instrument that does answer the question for a shared tree'
    );
    my $display_root = $outside;
    if ( $^O eq 'MSWin32' ) {
        # The audited Bash gate reports the MSYS path it actually receives.
        $display_root =~ s{\\}{/}g;
        $display_root =~ s{\A([A-Za-z]):}{'/' . lc($1)}e;
    }
    like( $out, qr/\Q$display_root\E/, 'gate states the subject it was pointed at' );
}

# The escape hatch exists so a genuinely isolated root built outside the
# checkout (a container path, a scratch directory) stays auditable. It must be
# explicit: the default is refusal, and the caller has to say so on purpose.
{
    my $outside = _seed_root( tempdir( CLEANUP => 1 ) );
    my ( $rc, $out ) = _run_gate( $outside, DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT => '1' );

    isnt( $rc, 3, 'explicit opt-in suppresses the isolation refusal' );
    unlike( $out, qr/not an isolated/i, 'opt-in root is not reported as non-isolated' );
}

# A root INSIDE the repository working tree is what CI builds and audits
# (the Jenkins proof builds an isolated root at local/lib/perl5 and runs
# the gate against it), so the precondition must never fire there - a
# guard that red-lines CI is worse than the misreading it set out to
# prevent.
{
    my $inside = File::Spec->catdir( $ROOT, '.t110-isolated-root' );
    remove_tree($inside) if -d $inside;
    _seed_root($inside);

    my ( $rc, $out ) = _run_gate($inside);

    isnt( $rc, 3, 'a root inside the checkout is never refused as non-isolated' );
    unlike( $out, qr/not an isolated/i, 'in-tree root produces no isolation complaint' );

    remove_tree($inside);
}

# The refusal is only half the fix. What produced DD-499 was an operator
# following the documentation, and the documentation named the invocation the
# gate now rejects. Docs that instruct a refused command reproduce the original
# failure with an extra step, so the gate map is pinned here rather than left
# to drift away from the script it describes. (doc/security.md carried two
# further pins from this block until the repo tidy-up moved it to the
# Documentation tab; the gate map is the documentation that stays in the
# repo, so it is the one pinned here now.)
{
    my $gate_map  = _slurp( File::Spec->catfile( $ROOT, 'docs', 'gate-map.md' ) );
    my ($cve_row) = $gate_map =~ /^(.*100% CVE FREE.*)$/m;

    ok( defined $cve_row, 'gate map still carries a CVE FREE row to check' );
    like(
        $cve_row // '',
        qr/Local::DeclaredChainAudit/,
        'gate map sends a shared tree to the instrument whose subject is the product'
    );
    unlike(
        $cve_row // '',
        qr/cpan-audit-project` against the pinned chain/,
        'gate map no longer instructs the invocation the gate refuses with exit 3'
    );
    like(
        $cve_row // '',
        qr/cpan-audit-project.*refuses anything else with exit 3\b/,
        'gate map documents exit 3 as the refusal status for a non-isolated root'
    );
    like(
        $cve_row // '',
        qr/DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT=1\b.*explicit opt-in/,
        'gate map documents the external-root opt-in variable and what it confirms'
    );
}

done_testing();

__END__

=head1 NAME

t/110-cpan-audit-root-isolation.t - prove the CPAN audit gate refuses a library
root that is not an isolated product root

=head1 PURPOSE

An executable guard over the isolation precondition in
C<script/cpan-audit-project>, covering both halves of that precondition: what
the gate DOES, and what the repository TELLS an operator to do. It runs the real
gate as a subprocess against purpose-built library roots and asserts the outcome
of each, then asserts that the operator-facing documentation still describes the
contract the gate actually implements.

C<script/cpan-audit-project> asks "is the set of distributions installed in this
root vulnerable?". That question is only meaningful about the product when the
root contains the product's dependencies and nothing else. Pointed at a shared
CPAN tree it faithfully reports every advisory affecting every module any
project on that machine ever installed - an answer that is true about the tree
and worthless about the product.

=head1 WHY IT EXISTS

Under DD-499 the gate was found exiting 88 against C<$HOME/perl5/lib/perl5>,
reporting twenty-four advisories across seven distributions. Not one of those
distributions was a declared runtime dependency: C<DBI> is a develop-time
recommendation and the rest - CryptX, Sereal, Crypt-PBKDF2,
String-Compare-ConstantTime and the host interpreter - were not declared
anywhere. The product's real position was clean, which
C<script/cpan-audit-declared-chain> established over 81 distributions.

Three separate rounds read that red as a release blocker before anyone checked
what it had measured. A gate that reports its own environment as a product
defect is a guardrail pointed the wrong way, and the cost is paid every time
somebody believes it.

The documentation assertions exist because the first attempt at that fix was
incomplete. Hardening the gate while leaving the repository's gate map and its
project rules naming the now-refused invocation would have turned exit 88 into
exit 3 for the next operator who followed the instructions - a different
unexplained red on the same gate, and a fresh ticket. Prose describing a tool's
contract is part of that contract, so it is pinned here and cannot drift away
from the script in silence.

=head1 WHEN TO USE

It runs with the suite. Extend it when the isolation precondition changes -
particularly if the definition of an isolated root is tightened, since the
in-tree case below is what stops such a change from red-lining CI. The last
block pins the gate map's CVE FREE row: that it exists, that it sends a
shared tree to Local::DeclaredChainAudit, that it no longer instructs the
refused invocation, and that it documents exit 3 as the refusal status. The
opt-in variable is exercised in this file, and the same block pins the
gate map's naming of it as the explicit opt-in for an isolated root that
lives outside the checkout.

=head1 HOW TO USE

  prove -lv t/110-cpan-audit-root-isolation.t

To watch the guard fail on purpose - which is the only way to know it can -
remove the isolation check from C<script/cpan-audit-project> and rerun.

=head1 WHAT USES IT

The suite, through C<prove -lr t>. It exercises C<script/cpan-audit-project>
directly and shares its subject with C<t/108-cpan-security-metadata.t>, which
covers the gate's other preconditions.

=head1 EXAMPLES

Refusing a shared tree, which is the case that caused DD-499:

  bash script/cpan-audit-project "$HOME/perl5/lib/perl5"
  # exit 3, naming Local::DeclaredChainAudit as the right instrument

Auditing the isolated root CI builds:

  bash script/cpan-audit-project local/lib/perl5

Auditing a genuinely isolated root built outside the checkout:

  DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT=1 bash script/cpan-audit-project /opt/deps/lib/perl5

=cut
