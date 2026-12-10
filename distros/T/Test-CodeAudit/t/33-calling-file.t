use strict;
use warnings;

use Test::More tests => 4;

use Carp qw(confess);
use FindBin    ();
use Path::Tiny ();
use Test::Script;

use lib "$FindBin::Bin/lib";
use Local::Script qw(script_fails_in_dir);

# Long literal messages, clearer without /x
## no critic (RegularExpressions::RequireExtendedFormatting)

# The calling file holds the patterns it audits for, so it is skipped. Each
# case lays out its own repo in a temp dir and runs a test script there, so
# the calling file is real:
#
#   lib/Bad.pm          the banned word
#   lib/AuditHelper.pm  a wrapper that raises $Test::Builder::Level
#   t/audit.t           calls code_audit_ok, so holds the banned word
#
# Searching for the banned word lists only lib/Bad.pm, and counts 2 files:
# the script is skipped, the helper is not.

# Temp dir removed when $temp goes out of scope
my $temp     = Path::Tiny->tempdir;
my $temp_dir = $temp->realpath;

my $audit_helper = <<'END_HELPER';
package AuditHelper;
use strict;
use warnings;
use Test::CodeAudit;
sub audit {
    my @args = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    return code_audit_ok(@args);
}
1;
END_HELPER

# Lay out repo in temp dir's repo_dir, write script calling code_audit_ok
# through call to ban FORBIDDEN in paths (Perl source), run it. Fails,
# listing only lib/Bad.pm, of 2 files. import_args: the script's import of
# Test::CodeAudit, as Perl source.
sub code_audit_ok_skips_calling_file {
    my %args = @_;

    my $test_name   = delete $args{test_name} or confess 'test_name is required';
    my $repo_dir    = delete $args{repo_dir}  or confess 'repo_dir is required';
    my $call        = delete $args{call}      or confess 'call is required';
    my $paths       = delete $args{paths}     or confess 'paths is required';
    my $import_args = delete $args{import_args} || '';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $repo = $temp_dir->child($repo_dir);
    write_file( $repo->child('lib/Bad.pm'),         "FORBIDDEN\n" );
    write_file( $repo->child('lib/AuditHelper.pm'), $audit_helper );
    write_file( $repo->child('t/audit.t'),          <<"END_SCRIPT" );
use strict;
use warnings;
use lib '${\ $repo->child('lib') }';
use Test::More tests => 1;
use Test::CodeAudit $import_args;
use AuditHelper;
$call( root => '$repo', pattern => qr/FORBIDDEN/, paths => $paths );
END_SCRIPT

    script_fails_in_dir(
        dir       => $temp_dir,
        script    => $repo->child('t/audit.t'),
        exit      => 1,
        test_name => "$test_name: fails",
    );
    script_stderr_like(
        qr/^\#\s+1 of 2 files in [^\n]* match .*:\n\#\s+lib\/Bad\.pm:1\n(?!\#\s{4})/m,
        "$test_name: lists only lib/Bad.pm, and does not count the calling file"
    );

    return;
}

subtest 'code_audit_ok(...) skips the file that called it' => sub {
    plan tests => 2;

    code_audit_ok_skips_calling_file(
        test_name => 'a direct call',
        repo_dir  => 'direct',
        call      => 'code_audit_ok',
        paths     => q{'.'},
    );
};

subtest 'code_audit_ok(...) through a helper that raises $Test::Builder::Level skips the helper\'s caller' => sub {
    plan tests => 2;

    code_audit_ok_skips_calling_file(
        test_name => 'through a helper',
        repo_dir  => 'helper',
        call      => 'AuditHelper::audit',
        paths     => q{'.'},
    );
};

subtest 'code_audit_ok(...) imported with defaults skips the file that called it' => sub {
    plan tests => 2;

    code_audit_ok_skips_calling_file(
        test_name   => 'imported with defaults',
        repo_dir    => 'defaults',
        import_args => q{code_audit_ok => { -as => 'audit_ok', skip_named => ['blib'] }},
        call        => 'audit_ok',
        paths       => q{'.'},
    );
};

subtest 'code_audit_ok(paths => ?, ...) skips the file that called it, even when named' => sub {
    plan tests => 2;

    code_audit_ok_skips_calling_file(
        test_name => 'named in paths',
        repo_dir  => 'named',
        call      => 'code_audit_ok',
        paths     => q{[ 't/audit.t', 'lib' ]},
    );
};

sub write_file {
    my ( $path, $content ) = @_;
    $path->touchpath->spew_raw($content);
    return;
}
