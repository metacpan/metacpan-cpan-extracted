package Local::CiPlatformSelector;

use strict;
use warnings FATAL => 'all';

# run($tag_file)
# Purpose: execute the same tag-list parser used by the GitHub workflow.
# GitHub supplies the file from `git tag --points-at HEAD`. Do not inspect
# the commit message: only real Git refs pointing to that commit count.
# Input: the path of a newline-separated Git tag list file.
# Output: 0 on success; dies on a wrong argument or an unreadable file,
# exactly as the script form did (the caller maps the die to a status).
sub run {
    my ($tag_file) = @_;
    die "Usage: select-ci-platforms GIT_TAG_LIST_FILE\n" if !defined $tag_file;

    open my $fh, '<', $tag_file or die "Cannot read $tag_file: $!\n";
    my @tags = <$fh>;
    close $fh or die "Cannot close $tag_file: $!\n";

    my @platforms = qw(mac ubuntu-amd64 ubuntu-arm64 win-amd64 win-arm64);
    my %valid = map { $_ => 1 } @platforms;
    my %selected;

    for my $tag (@tags) {
        $tag =~ s/\r?\n\z//;
        # Ignore version tags and unrelated Git refs. Exact match required.
        $selected{$tag} = 1 if $valid{$tag};
    }

    my $run_all = !%selected;
    for my $platform (@platforms) {
        ( my $output = $platform ) =~ tr/-/_/;
        my $enabled = ( $run_all || $selected{$platform} ) ? 'true' : 'false';
        print "$output=$enabled\n";
    }

    return 0;
}

1;

__END__

=head1 NAME

Local::CiPlatformSelector - select native coverage stages from Git tags

=head1 PURPOSE

Preserve the five-stage serial coverage chain when a commit has no platform Git
tags, or select only the stages named by exact Git tags pointing at that commit.

=head1 WHY IT EXISTS

The old all-or-nothing chain forced a failure on an unrelated earlier platform
to block a targeted test on a later platform. Matching Git refs, rather than
commit-message text, makes selection independent of commit wording.

=head1 WHEN TO USE

Use this module in the GitHub Actions selector job after fetching all tags and
checking out the source commit (the PR head SHA for pull requests). It is the
test-only module form of script/select-ci-platforms (R573): the regression test
loads it from t/lib and calls run() in-process, so the checks also run on CPAN
tester machines where only prove runs.

=head1 HOW TO USE

    git tag --points-at HEAD > git-tags.txt
    use Local::CiPlatformSelector ();
    Local::CiPlatformSelector::run('git-tags.txt');

=head1 WHAT USES IT

The five-platform coverage orchestrator supplies the names of Git tags
pointing at its selected commit. The regression test checks the output mapping
for zero, one, multiple, and unrelated Git tag names.

=head1 INPUTS

A newline-separated list of Git tag names produced by C<git tag --points-at
HEAD>. For pull requests, the source commit is the PR head commit, not the
synthetic merge commit. No commit-message tags or trailers are read.

=head1 OUTPUTS

Five GitHub Actions output assignments, always written in the canonical stage
order: C<mac>, C<ubuntu_amd64>, C<ubuntu_arm64>, C<win_amd64> and
C<win_arm64>. The values are the exact strings C<true> or C<false>.

=head1 EXAMPLES

If C<git-tags.txt> contains C<win-amd64> only, only Windows amd64 runs. If it
contains C<ubuntu-arm64> and C<win-arm64>, those two stages run in that order.
An empty file, or a file containing only C<v6.29>, selects every platform.

=cut
