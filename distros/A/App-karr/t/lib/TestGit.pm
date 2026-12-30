package TestGit;
use strict;
use warnings;
use Test::More;
use Exporter 'import';
use TestEnv; # k288: scrub KARR_CLAIM before any test using this helper runs

our @EXPORT_OK = qw( require_git_c git_at_least require_git_worktree short_deadline );

# Call at the top of a test file (before use_ok / subtests).
# Emits plan skip_all and exits if git < 2.4, karr's support floor.
sub require_git_c {
    my $raw = `git --version 2>/dev/null` || '';
    my ($maj, $min, $pat) = $raw =~ /(\d+)\.(\d+)\.(\d+)/;
    ($maj, $min, $pat) = (0, 0, 0) unless defined $maj;
    unless ($maj > 2 || ($maj == 2 && $min >= 4)) {
        plan skip_all => "git $maj.$min.$pat too old (need >= 2.4 for karr)";
    }
}

# True when the git on PATH is at least MAJOR.MINOR (k355: the oldest git karr
# works with is 2.4, what a test needs beyond that it states and skips for).
sub git_at_least {
    my ($want_maj, $want_min) = @_;
    my $raw = `git --version 2>/dev/null` || q{};
    my ($maj, $min) = $raw =~ /(\d+)\.(\d+)/ or return 0;
    return $maj > $want_maj || ($maj == $want_maj && $min >= $want_min) ? 1 : 0;
}

# git worktree arrived in git 2.5. Call at the top of a file about worktrees.
sub require_git_worktree {
    return if git_at_least( 2, 5 );
    my $raw = `git --version 2>/dev/null` || q{git ?};
    chomp $raw;
    plan skip_all => "$raw has no worktrees (git worktree needs git 2.5)";
}

# For `local $App::karr::Git::CAS_DEADLINE = short_deadline();`. A lock nobody
# will release is retried until the deadline and then reported, so a scene that
# plants one shortens the wait; the outcome is the same, sooner (k402). Not for
# a lock that clears during the retries, nor for a whole file: a loaded host
# needs the full deadline for ordinary writes.
sub short_deadline { return 0.3 }

1;
