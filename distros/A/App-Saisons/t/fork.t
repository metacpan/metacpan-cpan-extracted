use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use File::Copy::Recursive qw(dircopy);
use lib 'lib';
use App::Saisons;
use App::Saisons::Fork;
use App::Saisons::UI;
use App::Saisons::Adapter::Aider;
use App::Saisons::Adapter::Claude;

my $fixtures = File::Spec->rel2abs(File::Spec->catdir('t', 'fixtures'));
my $tmp      = tempdir(CLEANUP => 1);
local $App::Saisons::QUIET = 1;

subtest 'Claude Code' => sub {
    local $ENV{HOME} = "$tmp/claude";
    dircopy("$fixtures/claude", $ENV{HOME}) or die "copy: $!";
    my $adapter = App::Saisons::Adapter::Claude->new;
    my ($orig) = grep { $_->{id} eq 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' } $adapter->find_sessions;

    my $fork = $adapter->fork_session($orig, '/home/user/elsewhere');
    isnt($fork->{id}, $orig->{id},                       'fork gets a new id');
    like($fork->{id}, qr/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/, 'a UUID');
    is($fork->{fork_of}, $orig->{id},                    'fork knows its original');
    ok(-f $orig->{_file},                                'original left in place');
    my ($found) = grep { $_->{id} eq $fork->{id} } $adapter->find_sessions;
    is($found->{cwd},   '/home/user/elsewhere',          'fork lives in the new folder');
    is($found->{title}, $orig->{title},                  'same conversation');
    is_deeply([$adapter->load_messages($found)], [$adapter->load_messages($orig)], 'same messages');
    is(App::Saisons::Fork::checksum($found), App::Saisons::Fork::checksum($orig), 'same checksum');

    my $same = $adapter->fork_session($orig, $orig->{cwd});
    ok(-f $same->{_file} && $same->{_file} ne $orig->{_file}, 'fork into the same folder');
};

subtest 'Aider' => sub {
    my $src = "$tmp/aider/myproject";
    dircopy("$fixtures/aider/myproject", $src) or die "copy: $!";
    local $ENV{SAISONS_SEARCH_DIRS} = "$tmp/aider";
    my $adapter = App::Saisons::Adapter::Aider->new;
    my ($older, $newer) = sort { $a->{epoch} <=> $b->{epoch} } $adapter->find_sessions;
    ok($adapter->one_session_per_folder, 'one session per folder');

    ok(!eval { $adapter->fork_session($newer, $src); 1 }, 'same folder refused');
    like($@, qr/one chat history per folder/, 'and says why');

    make_path("$tmp/aider/taken");
    open my $fh, '>', "$tmp/aider/taken/.aider.chat.history.md" or die; close $fh;
    ok(!eval { $adapter->fork_session($newer, "$tmp/aider/taken"); 1 }, 'folder with a history refused');

    make_path("$tmp/aider/copy");
    my $fork = $adapter->fork_session($older, "$tmp/aider/copy");
    is($fork->{fork_of}, $older->{id},             'fork knows its original');
    is($fork->{title},   $older->{title},          'same session');
    isnt($fork->{id},    $older->{id},             'new id from the new folder');
    my @in_copy = grep { $_->{cwd} eq "$tmp/aider/copy" } $adapter->find_sessions;
    is(scalar @in_copy, 2, 'history up to and including the session is copied');

    # Windows checkouts can have CRLF line endings
    my $crlf = "$tmp/aider-crlf/myproject";
    dircopy($src, $crlf) or die "copy: $!";
    unlink "$crlf/.aider.chat.history.md";
    { open my $i, q{<:raw}, "$src/.aider.chat.history.md" or die; local $/; (my $c = <$i>) =~ s/\r?\n/\r\n/g;
      open my $o, q{>:raw}, "$crlf/.aider.chat.history.md" or die; print $o $c; close $o }
    local $ENV{SAISONS_SEARCH_DIRS} = "$tmp/aider-crlf";
    my ($crlf_session) = App::Saisons::Adapter::Aider->new->find_sessions;
    make_path("$tmp/aider-crlf/copy");
    ok(eval { $adapter->fork_session($crlf_session, "$tmp/aider-crlf/copy") }, 'CRLF history forks') or diag $@;
};

subtest 'fork record and tree' => sub {
    local $ENV{HOME} = "$tmp/home";
    is_deeply(App::Saisons::Fork::forks(), {}, 'no forks yet');
    App::Saisons::Fork::record('new', 'old');
    is_deeply(App::Saisons::Fork::forks(), { new => 'old' }, 'fork recorded');

    my @sessions = ({ id => 'old', title => 'Original', epoch => 1 },
                    { id => 'new', title => 'Fork',     epoch => 2 },
                    { id => 'x',   title => 'Other',    epoch => 3 });
    App::Saisons::UI::_mark_forks(\@sessions);
    App::Saisons::UI::_mark_continued(\@sessions);
    my @rows = map { [$_->{session}{id}, $_->{tree}] } grep { $_->{type} eq 'session' }
               App::Saisons::UI::_entry_rows(reverse @sessions);
    is_deeply(\@rows, [['x', ''], ['old', ''], ['new', "\x{2514} "]], 'fork listed under its original');
    ok(!$sessions[0]{_continued}, 'original of a fork is not marked as continued');
};

subtest 'git' => sub {
    my $repo = "$tmp/repo";
    make_path($repo);
    my $git = sub { (App::Saisons::Fork::_run('git', '-C', $repo, '-c', 'user.name=t', '-c', 'user.email=t@t', @_))[0] };
    # git may be missing, or unable to use this perl's paths (Windows git under Cygwin)
    plan skip_all => 'git cannot use the temp folder'
        unless $git->('init', '-q') && -d "$repo/.git";
    $git->('commit', '-q', '--allow-empty', '-m', 'first') or die 'git commit failed';
    ok(App::Saisons::Fork::git_root($repo), 'inside a repo');
    is(App::Saisons::Fork::git_root($tmp), undef, 'outside a repo');

    App::Saisons::Fork::add_worktree($repo, "$tmp/wt", 'forked');
    # git may spell the path differently, e.g. on Windows
    my $root = App::Saisons::Fork::git_root("$tmp/wt");
    ok($root && -e "$root/.git" && !-d "$root/.git", q{worktree created});
    chomp(my $branch = `git -C $tmp/wt branch --show-current`);
    is($branch, 'forked', 'on the new branch');
    ok(!eval { App::Saisons::Fork::add_worktree($repo, "$tmp/wt2", 'forked'); 1 }, 'existing branch name fails');
    like($@, qr/git worktree add failed/, 'with git\'s message');
};

done_testing;
