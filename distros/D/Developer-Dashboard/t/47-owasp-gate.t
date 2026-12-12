use strict;
use warnings FATAL => 'all';

use Cwd qw(abs_path);
use File::Find qw(find);
use File::Spec;
use FindBin qw($RealBin);
use Test::More;

plan skip_all => 'checkout-only OWASP repository gate; release tarballs exclude SECURITY_CHECKS.md'
    if !-f 'SECURITY_CHECKS.md';

my $ROOT = abs_path( File::Spec->catdir( $RealBin, File::Spec->updir ) );

my $security_checks = _slurp_repo('SECURITY_CHECKS.md');
# README.md stays out of the CPAN release (R562), so a tarball tree has
# no README.md and _slurp_repo would die on it; read it only when it is
# present, as in the repo, and let the README pair below skip cleanly
# when it is absent (R563).
my $readme_path = File::Spec->catfile( $ROOT, 'README.md' );
my $readme = -f $readme_path ? _slurp_repo('README.md') : '';

# Item 36's POD decomposition moved the deep topics out of Dashboard.pm
# into the Guide pods under lib/Developer/Dashboard/Guide/ - the OWASP
# gate text the main-POD assertions below guard now lives in
# Guide/Maintainer.pod. Read the manual set as a whole (Dashboard.pm
# plus every Guide pod), the same re-pointing t/15 took in R489 and
# t/187 took in R558.
my $guide_dir = File::Spec->catdir( 'lib', 'Developer', 'Dashboard', 'Guide' );
my @guide_pods;
if ( opendir( my $guide_dh, $guide_dir ) ) {
    @guide_pods = sort grep { /\.pod\z/ } readdir($guide_dh);
    closedir($guide_dh);
}
my $main_pod = join( "\n",
    _slurp_repo( File::Spec->catfile( 'lib', 'Developer', 'Dashboard.pm' ) ),
    map { _slurp_repo( File::Spec->catfile( $guide_dir, $_ ) ) } @guide_pods );
my $web_app         = _slurp_repo( File::Spec->catfile( 'lib', 'Developer', 'Dashboard', 'Web', 'App.pm' ) );
my $web_server      = _slurp_repo( File::Spec->catfile( 'lib', 'Developer', 'Dashboard', 'Web', 'Server.pm' ) );
my $auth_module     = _slurp_repo( File::Spec->catfile( 'lib', 'Developer', 'Dashboard', 'Auth.pm' ) );
my $web_security_t  = _slurp_repo( File::Spec->catfile( 't', '08-web-update-coverage.t' ) );
my $static_files_t  = _slurp_repo( File::Spec->catfile( 't', 'web_app_static_files.t' ) );
my $ssl_t           = _slurp_repo( File::Spec->catfile( 't', '17-web-server-ssl.t' ) );

for my $doc (
    [ SECURITY_CHECKS => $security_checks ],
  )
{
    my ( $label, $text ) = @{$doc};

    like( $text, qr/OWASP ASVS 5\.0|ASVS 5\.0/, "$label names the current ASVS generation" );
    like( $text, qr/Level 2/, "$label sets Level 2 as the default floor" );
    like( $text, qr/Level 3/, "$label escalates higher-trust work to Level 3 review" );
    like( $text, qr/OWASP Top 10/i, "$label cross-maps the gate to OWASP Top 10" );

    for my $chapter ( 1 .. 14 ) {
        like( $text, qr/\bV$chapter\b/, "$label covers ASVS chapter V$chapter" );
    }

    for my $risk ( 1 .. 10 ) {
        like( $text, qr/\bA0?$risk\b/, "$label covers Top 10 risk A0$risk" );
    }
}

for my $pattern (
    qr/LWP::Simple\|HTTP::Tiny\|JSON::PP\|capture_merged/,
    qr/Transient token URLs are disabled\|_transient_url_tokens_allowed\|verify_user\|login_response\|_session_cookie/,
    qr/DBI->connect\|\\\\\$dbh->prepare\\\\\(\\\\\$sql\\\\\)\|table_info\|column_info/,
    qr/_sanitize_redirect_target\|Location\|redirect/,
    qr/dashboards\/public/,
    qr/dashboards\/ajax/,
    qr/skills\/\.\+\/dashboards/,
    qr/system\\\\\(\|exec\\\\\(\|open STDOUT\|open STDERR\|timeout_ms\|alarm\\\\\(/,
    qr/prove -lv t\/08-web-update-coverage\.t t\/web_app_static_files\.t t\/17-web-server-ssl\.t/,
  )
{
    like( $security_checks, $pattern, "SECURITY_CHECKS.md carries required OWASP audit evidence: $pattern" );
}

SKIP: {
    skip 'README.md is absent from this tree (release tarballs exclude it)', 2
        if !-f $readme_path;
    like( $readme, qr/OWASP ASVS 5\.0|ASVS 5\.0/, 'README exposes the full OWASP verification gate' );
    like( $readme, qr/OWASP Top 10/i, 'README exposes the Top 10 cross-check requirement' );
}
like( $main_pod, qr/OWASP ASVS 5\.0|ASVS 5\.0/, 'main POD exposes the full OWASP verification gate' );
like( $main_pod, qr/OWASP Top 10/i, 'main POD exposes the Top 10 cross-check requirement' );

like( $web_app, qr/sub _sanitize_redirect_target\b/, 'web app still owns redirect target sanitization' );
like( $web_app, qr/HttpOnly; SameSite=Strict/, 'web app keeps strict live session cookie attributes' );
like( $web_server, qr/'X-Frame-Options'\s*=>\s*'DENY'/, 'web server keeps frame denial header' );
like( $web_server, qr/'X-Content-Type-Options'\s*=>\s*'nosniff'/, 'web server keeps nosniff header' );
like( $web_server, qr/'Referrer-Policy'\s*=>\s*'no-referrer'/, 'web server keeps no-referrer policy' );
like( $web_server, qr/'Content-Security-Policy'\s*=>/, 'web server still sets a CSP header' );
like( $auth_module, qr/sub verify_user\b/, 'auth module still owns helper credential verification' );

# Auth.pm's loopback trust surface: the full strict-octet 127.0.0.0/8 plus
# both IPv6 loopback literal forms, alias hosts only via
# web.ssl_subject_alt_names, and no trust for hostnames that merely resolve
# to loopback. The security baseline doc that described the same surface
# moved to the Documentation tab in the repo tidy-up; the implementation
# pins below stay here, so narrowing or widening the code still shows up
# as a test change.
my $auth_v4_loopback_source = quotemeta('127(?:\.(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}');
my $auth_v6_loopback_source = quotemeta(q{$ip eq '::1' || $ip eq '0:0:0:0:0:0:0:1'});
like( $auth_module, qr/$auth_v4_loopback_source/, 'auth module still implements the documented strict-octet 127.0.0.0\/8 loopback check' );
like( $auth_module, qr/$auth_v6_loopback_source/, 'auth module still implements the documented IPv6 loopback literal forms' );

like( $web_security_t, qr/redirect_to/, 'focused web regression test still covers post-login redirect behavior' );
like( $web_security_t, qr/Content-Security-Policy/, 'focused web regression test still covers security headers' );
like( $static_files_t, qr/\.\.\/\.\.\/\.\.\/etc\/passwd/, 'static-file regression test still covers traversal blocking' );
like( $ssl_t, qr/307/, 'SSL regression test still covers redirect status handling' );
like( $ssl_t, qr/https:\/\//, 'SSL regression test still covers HTTPS redirect targets' );

my $source_code = _code_only_repo_sources();

for my $forbidden (
    qr/\bLWP::Simple\b/,
    qr/\bHTTP::Tiny\b/,
    qr/\bcapture_merged\b/,
    qr/\bDBI->connect\b/,
    qr/\$dbh->prepare\(\$sql\)/,
    qr/\btable_info\b/,
    qr/\bcolumn_info\b/,
  )
{
    unlike( $source_code, $forbidden, "repo code body avoids forbidden security pattern: $forbidden" );
}

# JSON::PP carries one scoped exception (ticket 275). The house JSON
# module's salvage fallback is accepted design: when the XS encoder
# refuses a value in a process the GoRoutine engine has flipped, the
# encode retries once through the pure-Perl backend under identical
# settings. That fallback lives in lib/Developer/Dashboard/JSON.pm and
# nowhere else, so the pattern is checked over the code body with
# that one file excluded - for this pattern only; every other
# forbidden pattern above still applies to JSON.pm in full. The pins
# below keep the exception from widening: JSON.pm's occurrences must
# stay exactly the known fallback shape, and every occurrence in the
# whole body must be JSON.pm's, so a hit in any other file still
# fails this gate.
my $json_pm_path = File::Spec->catfile( $ROOT, 'lib', 'Developer', 'Dashboard', 'JSON.pm' );
my $json_pm_text = _slurp_absolute($json_pm_path);
$json_pm_text =~ s/\n__END__\n.*\z//s;
my @json_pp_lines = grep { /\bJSON::PP\b/ } split /\n/, $json_pm_text;
is( scalar @json_pp_lines, 4,
    'JSON.pm carries exactly the four known JSON::PP occurrences' );
is( scalar( grep { $_ eq 'use JSON::PP ();' } @json_pp_lines ), 1,
    'one of them is the module load' );
is( scalar( grep { /JSON::PP->new->utf8->canonical->pretty->encode/ } @json_pp_lines ), 1,
    'one of them is the json_encode salvage call site' );
is( scalar( grep { /JSON::PP->new->canonical\(1\)/ } @json_pp_lines ), 1,
    'one of them is the json_encode_with_options salvage call site' );
is( scalar( grep { /^\s*#/ && /JSON::PP::Boolean/ } @json_pp_lines ), 1,
    'one of them is the comment mention of the boolean class' );
my $body_json_pp_count = () = $source_code =~ /\bJSON::PP\b/g;
is( $body_json_pp_count, 4,
    'every JSON::PP occurrence in the repo code body is inside JSON.pm' );
unlike( _code_only_repo_sources($json_pm_path), qr/\bJSON::PP\b/,
    'repo code body outside JSON.pm avoids forbidden security pattern: JSON::PP' );

done_testing();

sub _slurp_repo {
    my ($relative_path) = @_;
    my $path = File::Spec->catfile( $ROOT, split m{/}, $relative_path );
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return $text;
}

sub _code_only_repo_sources {
    my ($exclude_path) = @_;
    my @paths;

    find(
        {
            no_chdir => 1,
            wanted   => sub {
                return if !-f $_;
                return if $_ !~ /\.(?:pm|pl|t)\z/ && $_ !~ m{/dashboard\z};
                return if $_ =~ m{/OLD_CODE/};
                push @paths, $File::Find::name;
            },
        },
        File::Spec->catdir( $ROOT, 'lib' ),
        File::Spec->catdir( $ROOT, 'bin' ),
    );

    my @chunks;
    for my $path (@paths) {
        next if _same_path( $path, File::Spec->catfile( $ROOT, 'lib', 'Developer', 'Dashboard.pm' ) );
        next if $exclude_path && _same_path( $path, $exclude_path );
        my $text = _slurp_absolute($path);
        $text =~ s/\n__END__\n.*\z//s;
        push @chunks, $text;
    }

    return join "\n", @chunks;
}

# Purpose: say whether two paths name the same file, whatever separator each
# was spelt with. File::Find joins with a forward slash and File::Spec with
# the platform separator, so on Windows the same file arrives in two
# spellings and a plain string comparison never matches.
# Input: two path strings. Output: true when both canonicalise to one path.
sub _same_path {
    my ( $left, $right ) = @_;
    return File::Spec->canonpath($left) eq File::Spec->canonpath($right);
}

sub _slurp_absolute {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return $text;
}

__END__

=pod

=head1 NAME

t/47-owasp-gate.t - enforce full-repository OWASP gate coverage and security invariants

=head1 PURPOSE

This test is the executable regression contract for the repository-wide OWASP
gate. It keeps the ASVS scope, Top 10 cross-check, audit-command evidence, and
core repo-side security invariants from silently drifting apart.

=head1 WHY IT EXISTS

The repository had real security controls and focused tests, but the formal
OWASP gate was too easy to narrow back down to a baseline-only statement. This
test exists so the wider enterprise-style gate fails loudly if the docs, main
manual, or core security-sensitive code paths regress.

=head1 WHEN TO USE

Use this file when changing security policy, release gating, auth/session
behavior, redirect handling, static-file safety, TLS headers, or any repo docs
that define what the security gate is supposed to enforce.

=head1 HOW TO USE

Run C<prove -lv t/47-owasp-gate.t> while iterating on security-policy or
security-sensitive runtime changes. Keep it green under C<prove -lr t> and the
coverage gate before calling the work complete. When it fails, either restore
the missing gate coverage or update the repo-wide security contract and the
implementation together.

=head1 WHAT USES IT

Developers during TDD, the repository test suite, the release metadata gate,
and future security-audit work all use this file to keep the OWASP gate
concrete instead of leaving it as prose-only guidance.

=head1 EXAMPLES

Example 1:

  prove -lv t/47-owasp-gate.t

Run the dedicated OWASP gate regression check by itself.

Example 2:

  prove -lr t

Run the dedicated gate inside the full repository suite before release.

=cut
