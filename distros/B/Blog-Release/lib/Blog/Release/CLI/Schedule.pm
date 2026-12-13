package Blog::Release::CLI::Schedule;
our $VERSION = '0.001';
# ABSTRACT: Process article scheduling and auto-release

use Moo;
use v5.40;
use utf8;

with qw(
  YA::CLI::ActionRole
  Blog::Release::CLI::Role::Base
);

use namespace::autoclean;
binmode(STDOUT, ':utf8');

sub action    { 'schedule' }
sub usage_pod { 1 }

sub cli_options {
  return ('config=s', 'future', 'republish|republish-only',
    'dry_run|dry-run|n', 'show');
}

sub run {
  my $self = shift;

  if ($self->_cli_args->{show}) {
    return $self->show_schedule();
  }

  if ($self->_cli_args->{republish}) {
    return $self->republish;
  }

  my $posts = $self->scheduler->get_post_for_publication();

  if ($self->dry) {
    $self->dry_run_say("No files will be modified");

    $self->dry_run_say(sprintf("Scheduled %s for publication", $_->name))
      for @$posts;

    $self->dry_run_say("Schedule processing complete");
    return;
  }

  exit 1 if !@$posts;

  $self->scheduler->publish_post($_) for @$posts;
  return;
}

sub republish {
  my $self = shift;

  my $changed = $self->scheduler->find_changed_posts();

  if ($self->dry) {
    $self->dry_run_say("No files will be modified");

    $self->dry_run_say(sprintf("Would reschedule %s", $_->name))
      for @$changed;

    return;
  }

  $self->scheduler->publish_post($_) for @$changed;
  return;
}

sub get_icon_for_type {
  my $type = shift;

  return '󱦹' if $type eq 'draft';
  return "↻" if $type eq 'republish';
  return "⬈" if $type eq 'published';
  return '⚙' if $type eq 'auto';
  return '󰢧' if $type eq 'manual';
}

sub show_schedule {
  my $self = shift;

  my $schedule = $self->scheduler->show_schedule();
  # Print sorted schedule
  foreach my $date (sort keys %$schedule) {
    say "$date:";
    foreach my $data (@{$schedule->{$date}}) {
      my $post = $data->{post};

      my $icon = get_icon_for_type($data->{schedule_type});

      say sprintf("  %s %s", $icon, $post->name . ($post->is_bundle ? " (bundle)" : ""));
      say sprintf("  ├ %s", $post->title);
      say sprintf("  ├ %s", substr($post->description, 0, 72) .'...');
      say sprintf("  └ %s", $post->file);
      say "";
    }
  }
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Schedule - Process article scheduling and auto-release

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release schedule [options]

  # Process today's schedule
  blog-release schedule

  # Include future-dated posts
  blog-release schedule --future

  # Use different config
  blog-release schedule --config other-release.yml

=head1 DESCRIPTION

Processes article scheduling with three main functions:

=over 4

=item 1. Auto-update lastmod

Detects published files changed since last tag and updates their lastmod
frontmatter to current datetime.

=item 2. Auto-release

On configured release days (startDate + interval), finds next unpublished draft,
renames with date prefix, and sets draft: false.

=item 3. Process publish queue

Handles manual entries from release.yml publish queue.

=back

Only runs when:

=over 4

=item * Publish queue has entries, OR

=item * fixAlways is true, OR

=item * Today is an auto-release day

=back

=head1 OPTIONS

=over 4

=item --config=FILE

Path to release.yml config file (default: release.yml)

=item --future

Process future-dated posts (for testing)

=item --republish-only

Only check for and mark updated posts for republishing. Skips auto-release
and manual queue processing. Use this before Hugo rebuilds to mark content
changes without scheduling new releases.

=item --dry-run, -n

Show what would be done without actually modifying any files. Useful for
previewing changes before running the actual schedule operation.

=back

=head1 AUTO-UPDATE LOGIC

Detects published files changed since last tag:

  git diff --name-only LAST_TAG...HEAD | grep content | grep -E '[0-9]{8}-.+\.md'

Updates lastmod frontmatter to current datetime for each changed file.

=head1 AUTO-RELEASE

On configured release days (startDate + interval):

=over 4

=item * Skips if holiday

=item * Skips if already auto-released today

=item * Finds next unpublished draft

=item * Renames with date prefix

=item * Sets draft: false

=item * Records in database

=back

=head1 EXAMPLES

  # Daily cron job
  blog-release schedule

  # Preview what would be scheduled
  blog-release schedule --dry-run

  # Test with future posts
  blog-release schedule --future

  # Mark updates for template/style rebuild
  blog-release schedule --republish-only
  hugo
  blog-release publish

  # Preview republish changes
  blog-release schedule --republish-only --dry-run

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
