use strict;
use warnings;

use Test::More;

use Carp qw(confess);
use FindBin    ();
use Path::Tiny ();
use Test::Script;

use Test::CodeAudit ();

use lib "$FindBin::Bin/lib";
use Local::Script qw(script_fails_in_dir);

# Long literal messages, clearer without /x
## no critic (RegularExpressions::RequireExtendedFormatting RegularExpressions::ProhibitComplexRegexes)

# What relative paths resolve against. Each case lays out a repo in a temp
# dir, writes a test script there and runs it from a dir under the temp dir,
# so the current dir and the calling file are both real. Expected root shown
# by probe file in its lib/, listed relative to root.

# Temp dir removed when $temp goes out of scope. Cases use its real path,
# as root found from calling file always is.
my $temp     = Path::Tiny->tempdir;
my $temp_dir = $temp->realpath;

if ( my $skip_reason = skip_reason_for_temp_dir($temp_dir) ) {
    plan skip_all => $skip_reason;
} else {
    plan tests => 8;
}

# A developer's own setting would turn finding the root on in every case
delete $ENV{TEST_CODEAUDIT_FIND_ROOT};

# Unique probe names: earlier case's probe can't stand in for this one's
my $probe_count = 0;

# Lay out tree, write script calling code_audit_ok with args, run it from
# cwd (dir under temp dir; default the temp dir, which has no root marker).
# import_args: script's import of Test::CodeAudit, as Perl source.
# helper_import_args: script instead imports code_audit_ok from a helper
# module that imports it with them, as a suite's own test module would.
# Pattern matches only probe files. expected_root (dir under temp dir): probe
# in its lib/, audit fails listing it relative to root. expected_exception:
# dies, message matches. expected_note: what the root was found from, noted
# once on stdout; without it, nothing noted.
sub code_audit_ok_root {
    my %args = @_;

    my $test_name          = delete $args{test_name} or confess 'test_name is required';
    my $tree               = delete $args{tree} || [];
    my $script             = delete $args{script} or confess 'script is required';
    my $cwd                = delete $args{cwd}         || '.';
    my $import_args        = delete $args{import_args} || '';
    my $helper_import_args = delete $args{helper_import_args};
    my $args               = delete $args{args} or confess 'args is required';
    my $calls              = delete $args{calls} || 1;
    my $string_eval        = delete $args{string_eval};
    my $env_find_root      = delete $args{ENV_TEST_CODEAUDIT_FIND_ROOT};
    my $expected_root      = delete $args{expected_root};
    my $expected_exception = delete $args{expected_exception};
    my $expected_note      = delete $args{expected_note};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    for my $file (@$tree) {
        write_file_in_temp_dir( $file, '' );
    }

    my $probe = 'lib/probe' . ++$probe_count . '.pm';

    if ( defined $expected_root ) {
        write_file_in_temp_dir( "$expected_root/$probe", 'probe' );
    }

    my $call = "code_audit_ok( name => 'audit', pattern => qr/\\Aprobe\\z/, $args )";

    # String eval: no calling file
    if ($string_eval) {
        $call = "eval q{ $call; 1 } or die \$@";
    }

    my $import = "require Test::CodeAudit; Test::CodeAudit->import($import_args);";

    # Helper module beside script, exporting code_audit_ok as it imported it
    if ( defined $helper_import_args ) {
        my $helper_lib = path_in_temp_dir($script)->parent->child('lib');

        $helper_lib->child('Local/Helper.pm')->touchpath->spew_raw(<<"END_MODULE");
package Local::Helper;
use Test::CodeAudit $helper_import_args;
require Exporter;
our \@ISA    = qw(Exporter);
our \@EXPORT = qw(code_audit_ok);
1;
END_MODULE

        $import = "use lib '$helper_lib'; require Local::Helper; Local::Helper->import;";
    }

    my $cwd_path = path_in_temp_dir($cwd);

    # die exits with \$!, which varies, so script prints exception, exits 255.
    # BEGIN block is the use line.
    write_file_in_temp_dir( $script, <<"END_SCRIPT" );
use strict;
use warnings;
use Test::More tests => $calls;
BEGIN {
    eval { $import 1 }
        or do { print STDERR \$@; exit 255 };
}
chdir '$cwd_path' or die "cannot chdir: \$!";
for ( 1 .. $calls ) {
    eval { $call; 1 } or do { print STDERR \$@; exit 255 };
}
END_SCRIPT

    local $ENV{TEST_CODEAUDIT_FIND_ROOT} = $env_find_root || '';

    if ( defined $expected_root ) {
        script_fails_in_dir(
            dir       => $temp_dir,
            script    => path_in_temp_dir($script),
            exit      => $calls,
            test_name => "$test_name: finds the probe",
        );
        script_stderr_like( qr/^\#\s+\Q$probe\E:1$/m, "$test_name: lists it relative to the root" );
    } else {
        script_fails_in_dir(
            dir       => $temp_dir,
            script    => path_in_temp_dir($script),
            exit      => 255,
            test_name => "$test_name: dies",
        );
        script_stderr_like( $expected_exception, "$test_name: says why" );
    }

    if ( defined $expected_note ) {
        my $root_path = path_in_temp_dir($expected_root);

        script_stdout_like(
            qr/^\# code_audit_ok: relative paths resolve against \Q$root_path\E, \Q$expected_note\E\n(?!.*^\# code_audit_ok:)/ms,
            "$test_name: notes the root once"
        );
    } else {
        script_stdout_unlike( qr/^\# code_audit_ok:/m, "$test_name: notes nothing" );
    }

    return;
}

subtest 'code_audit_ok(paths => ?, ...) resolves against the current directory' => sub {
    my @cases = (
        {   test_name     => 'run from the root',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            cwd           => 'git',
            args          => "paths => 'lib'",
            expected_root => 'git',
        },
        {   test_name     => 'run from elsewhere, nothing is found',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            cwd           => 'git/t',
            args          => "paths => 'lib'",
            expected_root => 'git/t',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

subtest 'code_audit_ok(root => ?, ...)' => sub {
    my @cases = (
        {   test_name     => 'a relative root resolves against the current directory',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            cwd           => 'git',
            args          => "paths => 'lib', root => 'sub'",
            expected_root => 'git/sub',
        },
        {   test_name     => 'an absolute root',
            tree          => [ 'git/.git/HEAD', 'other/lib/C.pm' ],
            script        => 'git/t/x.t',
            cwd           => 'git',
            args          => "paths => 'lib', root => '${\ path_in_temp_dir('other') }'",
            expected_root => 'other',
        },
        {   test_name     => 'the root argument beats find_root',
            tree          => [ 'git/.git/HEAD', 'other/lib/C.pm' ],
            script        => 'git/t/x.t',
            args          => "paths => 'lib', find_root => 1, root => '${\ path_in_temp_dir('other') }'",
            expected_root => 'other',
        },
        {   test_name     => "the import's root beats find_root",
            tree          => [ 'git/.git/HEAD', 'other/lib/C.pm' ],
            script        => 'git/t/x.t',
            import_args   => "code_audit_ok => { root => '${\ path_in_temp_dir('other') }' }",
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'other',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

subtest 'code_audit_ok(find_root => 1, ...) finds the nearest .git' => sub {
    my @cases = (
        {   test_name     => 'a .git directory',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/deep/dir/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'git',
            expected_note => 'the root found from .git',
        },
        {   test_name     => 'not fooled by a nested t/',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/fixtures/t/y.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'git',
            expected_note => 'the root found from .git',
        },
        {   test_name     => 'a .git file, as in worktrees',
            tree          => ['worktree/.git'],
            script        => 'worktree/t/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'worktree',
            expected_note => 'the root found from .git',
        },
        {   test_name     => 'over a nearer build file',
            tree          => [ 'both/.git/HEAD', 'both/sub/Makefile.PL' ],
            script        => 'both/sub/t/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'both',
            expected_note => 'the root found from .git',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

subtest 'code_audit_ok(find_root => 1, ...) finds the nearest root marker, in priority order' => sub {
    my @cases = (
        (   map {
                +{  test_name     => $_,
                    tree          => ["marker-$_/$_"],
                    script        => "marker-$_/t/x.t",
                    args          => "paths => 'lib', find_root => 1",
                    expected_root => "marker-$_",
                    expected_note => "the root found from $_",
                 }
                } Test::CodeAudit::_ROOT_MARKERS()    ## no critic (Subroutines::ProtectPrivateSubs) shared list
        ),
        {   test_name     => 'Makefile.PL over a nearer dist.ini',
            tree          => [ 'ranked/Makefile.PL', 'ranked/sub/dist.ini' ],
            script        => 'ranked/sub/t/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'ranked',
            expected_note => 'the root found from Makefile.PL',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

subtest 'code_audit_ok(find_root => 1, ...) without a root marker finds the parent of the outermost t/, xt/ or qa/' => sub {
    my @cases = (
        {   test_name     => 'outermost t/',
            script        => 'plain/t/fixtures/t/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'plain',
            expected_note => 'the root found as the parent of t',
        },
        {   test_name     => 'xt/',
            script        => 'plain-xt/xt/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'plain-xt',
            expected_note => 'the root found as the parent of xt',
        },
        {   test_name     => 'qa/',
            script        => 'plain-qa/qa/server/unit/x.t',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'plain-qa',
            expected_note => 'the root found as the parent of qa',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

subtest 'code_audit_ok(...) finds the root with find_root => 1 from the import or TEST_CODEAUDIT_FIND_ROOT, unless turned off' =>
    sub {
    my @cases = (
        {   test_name     => 'find_root from the import',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            import_args   => 'code_audit_ok => { find_root => 1 }',
            args          => "paths => 'lib'",
            expected_root => 'git',
            expected_note => 'the root found from .git',
        },
        {   test_name => 'find_root from the import, exported by a helper module, finds the root above the calling script',
            tree      => ['git/.git/HEAD'],
            script    => 'git/t/x.t',
            helper_import_args => 'code_audit_ok => { find_root => 1 }',
            args               => "paths => 'lib'",
            expected_root      => 'git',
            expected_note      => 'the root found from .git',
        },
        {   test_name                    => 'TEST_CODEAUDIT_FIND_ROOT',
            tree                         => ['git/.git/HEAD'],
            script                       => 'git/t/x.t',
            args                         => "paths => 'lib'",
            ENV_TEST_CODEAUDIT_FIND_ROOT => 1,
            expected_root                => 'git',
            expected_note                => 'the root found from .git',
        },
        {   test_name     => "find_root => 0 beats the import's",
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            import_args   => 'code_audit_ok => { find_root => 1 }',
            args          => "paths => 'lib', find_root => 0",
            expected_root => '.',
        },
        {   test_name                    => "the import's find_root => 0 beats TEST_CODEAUDIT_FIND_ROOT",
            tree                         => ['git/.git/HEAD'],
            script                       => 'git/t/x.t',
            import_args                  => 'code_audit_ok => { find_root => 0 }',
            args                         => "paths => 'lib'",
            ENV_TEST_CODEAUDIT_FIND_ROOT => 1,
            expected_root                => '.',
        },
        {   test_name                    => 'find_root => 0 beats TEST_CODEAUDIT_FIND_ROOT',
            tree                         => ['git/.git/HEAD'],
            script                       => 'git/t/x.t',
            args                         => "paths => 'lib', find_root => 0",
            ENV_TEST_CODEAUDIT_FIND_ROOT => 1,
            expected_root                => '.',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
    };

subtest 'code_audit_ok(find_root => 1, ...) notes a root other than the current directory once' => sub {
    my @cases = (
        {   test_name     => 'two calls',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            args          => "paths => 'lib', find_root => 1",
            calls         => 2,
            expected_root => 'git',
            expected_note => 'the root found from .git',
        },
        {   test_name     => 'run from the root it finds',
            tree          => ['git/.git/HEAD'],
            script        => 'git/t/x.t',
            cwd           => 'git',
            args          => "paths => 'lib', find_root => 1",
            expected_root => 'git',
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

subtest 'code_audit_ok(...) dies, saying how the root was chosen' => sub {
    my $nowhere = path_in_temp_dir('nothing/here');
    my $git     = path_in_temp_dir('git');

    my @cases = (
        {   test_name          => 'find_root, and no root above the calling file',
            tree               => ['nothing/here/README'],
            script             => 'nothing/here/x.t',
            args               => "paths => 'lib', find_root => 1",
            expected_exception => qr/^cannot find the root above \Q$nowhere\E; pass root => \.\.\. at /m,
        },
        {   test_name          => 'find_root, and no calling file, as in a string eval',
            tree               => ['git/.git/HEAD'],
            script             => 'git/t/eval.t',
            args               => "paths => 'lib', find_root => 1",
            string_eval        => 1,
            expected_exception =>
                qr/^cannot find the root: the calling file is unknown, as in a string eval; pass root => \.\.\. at /m,
        },
        {   test_name          => 'a path missing from the current directory',
            tree               => ['git/.git/HEAD'],
            script             => 'git/t/x.t',
            cwd                => 'git',
            args               => "paths => 'nope'",
            expected_exception => qr/^path 'nope' does not exist under \Q$git\E, the current directory at /m,
        },
        {   test_name          => 'a path missing from the root found',
            tree               => ['git/.git/HEAD'],
            script             => 'git/t/x.t',
            args               => "paths => 'nope', find_root => 1",
            expected_exception => qr/^path 'nope' does not exist under \Q$git\E, the root found from \.git at /m,
        },
    );

    plan tests => 3 * @cases;

    code_audit_ok_root(%$_) for @cases;
};

# Why tests can't run in $temp_dir_to_check, or undef if they can. Root-like
# things outside it change answers: root marker in it or above, or test dir
# anywhere in its path.
sub skip_reason_for_temp_dir {
    my ($temp_dir_to_check) = @_;

    my @dirs = ($temp_dir_to_check);

    while ( !$dirs[-1]->is_rootdir ) {
        push @dirs, $dirs[-1]->parent;
    }

    my %test_dirs = map { $_ => 1 } Test::CodeAudit::_TEST_DIRS();    ## no critic (Subroutines::ProtectPrivateSubs) shared list

    my $skip_reason;

    for my $dir (@dirs) {
        if ( my ($marker) = grep { $dir->child($_)->exists } Test::CodeAudit::_ROOT_MARKERS() ) {    ## no critic (Subroutines::ProtectPrivateSubs) shared list
            $skip_reason = "$dir, at or above the temporary directory, has $marker, so it looks like a repository root";
            last;
        }

        if ( $test_dirs{ $dir->basename } ) {
            $skip_reason = "the temporary directory $temp_dir_to_check is under a ${\ $dir->basename }/ directory";
            last;
        }
    }

    return $skip_reason;
}

sub path_in_temp_dir {
    my ($relative) = @_;
    return $temp_dir->child($relative);
}

sub write_file_in_temp_dir {
    my ( $relative, $content ) = @_;
    path_in_temp_dir($relative)->touchpath->spew_raw($content);
    return;
}
