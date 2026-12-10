use strict;
use warnings;

use Test::Tester tests => 8;

use Carp qw(confess);
use Errno qw(EACCES);
use FindBin    ();
use Path::Tiny ();
use Test::More;

use Test::CodeAudit;

# Long literal messages, clearer without /x
## no critic (RegularExpressions::RequireExtendedFormatting)

# Bad args, or a file it can't read: code_audit_ok dies, records nothing.
# Valid args record one result. Two tests per case: dies or not, then
# message or result count.

# Real path, as the root is shown in messages
my $t_dir = Path::Tiny::path($FindBin::Bin)->realpath;

my @base = ( paths => 'fixtures/repo/lib', root => $t_dir );

# Call code_audit_ok with args. expected_exception: dies, message matches.
# expected_results_count: lives, records that many results.
sub code_audit_ok_args_validation {
    my %args = @_;

    my $test_name              = delete $args{test_name} or confess 'test_name is required';
    my $args                   = delete $args{args}      or confess 'args is required';
    my $expected_exception     = delete $args{expected_exception};
    my $expected_results_count = delete $args{expected_results_count};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    local $@ = '';
    my @results;

    my $lived = eval {
        ( undef, @results ) = run_tests( sub { code_audit_ok(@$args) } );
        1;
    };
    my $exception = $@;

    if ( defined $expected_exception ) {
        ok( !$lived, "$test_name: dies" );

        # First line only: stack trace repeats callers' args, including
        # expected_exception, so would always match
        my ($message) = split /\n/, $exception;
        like( $message, $expected_exception, "$test_name: says why" );
    } else {
        ok( $lived, "$test_name: lives" ) or diag "died: $exception";
        is( scalar @results, $expected_results_count, "$test_name: records $expected_results_count result(s)" );
    }

    return;
}

subtest 'code_audit_ok([invalid args])' => sub {
    my @cases = (
        {   test_name          => 'unrecognized argument',
            args               => [ @base, pattern => qr/x/, colour => 'red' ],
            expected_exception => qr/Unrecognized parameters: colour/,
        },
        {   test_name          => 'old test_name argument',
            args               => [ @base, test_name => 'x', pattern => qr/x/ ],
            expected_exception => qr/Unrecognized parameters: test_name/,
        },
        {   test_name          => 'removed exclude_binary argument',
            args               => [ @base, pattern => qr/x/, exclude_binary => 1 ],
            expected_exception => qr/Unrecognized parameters: exclude_binary/,
        },
        {   test_name          => 'old directory argument',
            args               => [ @base, pattern => qr/x/, directory => 'fixtures/repo/lib' ],
            expected_exception => qr/Unrecognized parameters: directory/,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

subtest 'code_audit_ok(root => ?, ...)' => sub {
    my $missing_root = $t_dir->child('fixtures/missing');

    my @cases = (
        {   test_name          => 'a root that does not exist',
            args               => [ pattern => qr/x/, paths => 'lib', root => $missing_root ],
            expected_exception => qr/\Aroot '\Q$missing_root\E' is not a directory at /,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

subtest 'code_audit_ok(paths => ?, ...)' => sub {
    my $missing_path = $t_dir->child('fixtures/repo/nope');

    my @cases = (
        {   test_name          => 'no paths argument',
            args               => [ pattern => qr/x/ ],
            expected_exception => qr/paths is required/,
        },
        {   test_name          => 'empty paths list',
            args               => [ pattern => qr/x/, paths => [] ],
            expected_exception => qr/paths must not be an empty list/,
        },
        {   test_name          => 'a path that does not exist, even among others that do',
            args               => [ pattern => qr/x/, root => $t_dir, paths => [ 'fixtures/repo/lib', 'fixtures/repo/nope' ] ],
            expected_exception => qr/\Apath 'fixtures\/repo\/nope' does not exist under \Q$t_dir\E, the root given at /,
        },
        {   test_name          => 'an absolute path that does not exist',
            args               => [ pattern => qr/x/, root => $t_dir, paths => $missing_path ],
            expected_exception => qr/\Apath '\Q$missing_path\E' does not exist at /,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

# A stale exclusion would silently cover a new file added at that path
subtest 'code_audit_ok(exclude_paths => ?, ...)' => sub {
    my $gone = 'fixtures/repo/lib/Gone.pm';

    my @cases = (
        {   test_name          => 'a path that does not exist, even among others that do',
            args               => [ @base, pattern => qr/x/, exclude_paths => [ 'fixtures/repo/lib/Legacy', $gone ] ],
            expected_exception => qr/\Aexclude path '\Q$gone\E' does not exist under \Q$t_dir\E, the root given at /,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

# Names, not paths: a path would be an exclusion that never dies when stale
subtest 'code_audit_ok(skip_named => ?, ...)' => sub {
    my @cases = (
        {   test_name          => 'a path with a slash, even among names',
            args               => [ @base, pattern => qr/x/, skip_named => [ 'blib', 'lib/Legacy' ] ],
            expected_exception => qr/skip_named entry 'lib\/Legacy' is a path, not a name/,
        },
        {   test_name          => 'a path with a backslash',
            args               => [ @base, pattern => qr/x/, skip_named => ['lib\\Legacy'] ],
            expected_exception => qr/skip_named entry 'lib\\Legacy' is a path, not a name/,
        },
        {   test_name          => 'a pattern',
            args               => [ @base, pattern => qr/x/, skip_named => [qr/MYMETA/] ],
            expected_exception => qr/skip_named entry \S+ is not a name; skip_named takes names, not patterns/,
        },
        {   test_name              => 'a name nothing has',
            args                   => [ @base, pattern => qr/x/, skip_named => ['no_such_name'] ],
            expected_results_count => 1,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, rules => ?, ...)' => sub {
    my @cases = (
        {   test_name          => 'neither pattern nor rules',
            args               => [@base],
            expected_exception => qr/pattern or rules is required/,
        },
        {   test_name          => 'string pattern',
            args               => [ @base, pattern => 'x' ],
            expected_exception => qr/rule pattern must be a Regexp/,
        },
        {   test_name          => 'undef pattern is no pattern',
            args               => [ @base, pattern => undef ],
            expected_exception => qr/pattern or rules is required/,
        },
        {   test_name          => 'empty rules',
            args               => [ @base, rules => [] ],
            expected_exception => qr/pattern or rules is required/,
        },
        {   test_name          => 'rule with an unrecognized key',
            args               => [ @base, rules => [ { pattern => qr/x/ }, { pattern => qr/y/, flags => 'i' } ] ],
            expected_exception => qr/rule has unrecognized keys: flags/,
        },
        {   test_name          => 'rule without pattern',
            args               => [ @base, rules => [ { name => 'x' } ] ],
            expected_exception => qr/rule pattern must be a Regexp/,
        },
        {   test_name          => 'rule with string pattern',
            args               => [ @base, rules => [ { pattern => 'x' } ] ],
            expected_exception => qr/rule pattern must be a Regexp/,
        },
        {   test_name          => 'unless_file_matches without pattern',
            args               => [ @base, rules => [ { pattern => qr/x/ } ], unless_file_matches => qr/y/ ],
            expected_exception => qr/unless_file_matches requires pattern/,
        },
        {   test_name          => 'string unless_file_matches',
            args               => [ @base, pattern => qr/x/, unless_file_matches => 'y' ],
            expected_exception => qr/rule unless_file_matches must be a Regexp/,
        },
        {   test_name          => 'rule with string unless_file_matches',
            args               => [ @base, rules => [ { pattern => qr/x/, unless_file_matches => 'y' } ] ],
            expected_exception => qr/rule unless_file_matches must be a Regexp/,
        },
        {   test_name          => 'unless_line_matches without pattern',
            args               => [ @base, rules => [ { pattern => qr/x/ } ], unless_line_matches => qr/y/ ],
            expected_exception => qr/unless_line_matches requires pattern/,
        },
        {   test_name          => 'string unless_line_matches',
            args               => [ @base, pattern => qr/x/, unless_line_matches => 'y' ],
            expected_exception => qr/rule unless_line_matches must be a Regexp/,
        },
        {   test_name          => 'rule with string unless_line_matches',
            args               => [ @base, rules => [ { pattern => qr/x/, unless_line_matches => 'y' } ] ],
            expected_exception => qr/rule unless_line_matches must be a Regexp/,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

subtest 'code_audit_ok(...) on an unreadable file' => sub {
    my $unreadable_dir = Path::Tiny->tempdir;
    my $unreadable     = $unreadable_dir->child('Secret.pm')->touch;
    $unreadable->chmod(0000);
    plan skip_all => 'an unreadable file stays readable here, as for root or on Windows' if -r $unreadable;

    my $permission_denied = do { local $! = EACCES; "$!" };

    my @cases = (
        {   test_name          => 'a file it cannot read',
            args               => [ root => $unreadable_dir, pattern => qr/File::Temp/, paths => '.' ],
            expected_exception => qr/\Q$unreadable\E.*\Q$permission_denied\E/,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};

subtest 'code_audit_ok([valid args])' => sub {
    my @cases = (
        {   test_name              => 'a pattern that matches nothing',
            args                   => [ @base, pattern => qr/never appears anywhere/ ],
            expected_results_count => 1,
        },
        {   test_name              => 'pattern and rules together',
            args                   => [ @base, pattern => qr/never appears/, rules => [ { pattern => qr/nor does this/ } ] ],
            expected_results_count => 1,
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_args_validation(%$_) for @cases;
};
