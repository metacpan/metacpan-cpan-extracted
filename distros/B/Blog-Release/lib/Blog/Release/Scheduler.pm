package Blog::Release::Scheduler;
our $VERSION = '0.001';
# ABSTRACT: Schedule and publish blog posts

use Object::Pad;
use DateTime;
use DateTime::Format::Strptime;
use File::Spec::Functions qw(catfile);
use File::Basename        qw(dirname basename);
use Date::Holidays;
use Blog::Release::Post;
use Blog::Release::Git qw(mv add commit);
use Blog::Release::Database;
use Carp qw(croak);
use feature qw(say);
use List::Util qw(any);

class Blog::Release::Scheduler {
  field $config :param;
  field $future :param = 0;
  field $dry_run :param = 0;
  field $strptime;
  field $now_dt;
  field $now;
  field $db;
  field @published;
  field $verbose :param = 0;

  ADJUST {
    $strptime = DateTime::Format::Strptime->new(
      pattern   => "%Y%m%d",
      time_zone => $config->timezone,
      on_error  => 'undef',
    );

    $now_dt = DateTime->now(time_zone => $config->timezone);
    $now    = $now_dt->ymd("");

    $db = Blog::Release::Database->new(config => $config);
  }

  method get_post_for_publication() {
    my $manual  = $self->get_manual_posts();
    my $auto    = $self->get_automatic_post();

    my @candidates = grep { defined } @$manual, $auto;
    if (@candidates) {
      my $changed = $self->find_changed_posts();
      push(@candidates, @$changed);
    }

    return \@candidates;
  }

  method get_manual_posts() {
    my @posts;

    my @manual = grep { exists $_->{date} && defined $_->{date} }
      @{ $config->publish_queue };

    foreach my $entry (@manual) {
      next if $entry->{date} gt $now && !$future;

      if ($verbose) {
        warn "Processing manual: $entry->{name} for $entry->{date}\n"
          if $entry->{date} gt $now && $future;
      }

      my $post = Blog::Release::Post->new(
        entry  => $entry,
        config => $config,
      );

      next unless $post->is_draft;

      push @posts, $post;
    }
    return \@posts;
  }

  method get_automatic_post() {
    return unless $self->should_auto_release();
    return $self->find_next_unpublished_draft();
  }

  method should_auto_release() {
    my $release_config = $config->release_config;

    return 0 unless $release_config;
    return 0 unless $self->is_auto_release_day();


    # Check if we already auto-released today
    if ($self->already_auto_released_today()) {
      warn "Skipping auto-release: already released today\n" if $verbose;
      return 0;
    }

    return 1;
  }

  method find_changed_posts() {

    my $prev_tag = get_previous_tag();
    return [] unless $prev_tag;

    open my $fh, '-|', 'git', 'diff', '--name-only', "$prev_tag...HEAD"
      or croak "Cannot run git diff: $!\n";

    my @changed;
    while (my $file = <$fh>) {
      chomp $file;
      next unless -f $file;

      # Only content files with YYYYMMDD- prefix
      next unless $file =~ m{^content/};
      next unless $file =~ m{/\d{8}-}; # Has date prefix
      next unless $file =~ m{\.md$};   # Is markdown

      # Verify file still exists
      my $post = Blog::Release::Post->new(
        file  => $file,
        config => $config,
      );
      push @changed, $post;
    }
    close $fh;

    return \@changed;
  }

  sub get_previous_tag {
    open my $fh, '-|', 'git', 'tag', '--sort=-v:refname' or return;
    my $tag = <$fh>;
    close $fh;

    return unless $tag;
    chomp $tag;
    return $tag;
  }

  method is_auto_release_day() {
    my $release_config = $config->release_config;

    return 0
      unless $release_config->{startDate} && $release_config->{interval};

    my $start_dt = $strptime->parse_datetime($release_config->{startDate});
    return 0 unless $start_dt;

    my $blockedDate = $release_config->{blockDate} // [];
    return 0 if any { $now eq $_ } @$blockedDate;

    return 0 if $self->is_holiday($now_dt, $release_config->{holidays});

    my $included = $release_config->{includeDate} // [];
    return 1 if any { $now eq $_ } @$included;

    my $days_since = $now_dt->delta_days($start_dt)->in_units('days');
    return ($days_since % $release_config->{interval}) == 0;
  }

  method is_holiday($date, $holiday_codes) {
    return 0 unless $holiday_codes && @$holiday_codes;

    foreach my $code (@$holiday_codes) {
      my $dh = Date::Holidays->new(countrycode => $code);
      next unless $dh;

      return 1 if $dh->is_holiday_dt($date);
    }

    return 0;
  }

  method already_auto_released_today() {
    return $db->already_published_today();
  }

  method find_next_unpublished_draft() {
    my $types = $config->types();
    my $queue = $config->publish_queue;
    my @auto = grep { !exists $_->{date} || !defined $_->{date} } @$queue;
    foreach my $entry (@auto) {
      my $post = Blog::Release::Post->new(
        entry  => $entry,
        config => $config,
        auto   => 1,
      );

      if ($post->is_draft) {
        return $post;
      }
    }
    return;
  }

  method infer_type($file) {

    # Infer type from file path
    if ($file =~ m{content/([^/]+)/}) {
      return $1;
    }
    return 'article';
  }

  method publish_post($post, $date = undef) {

    my $draft = $post->is_draft();

    $self->prepare_for_publish($post, $date);

    # Validate after setting draft to false (skip draft/filename check since we haven't renamed yet)
    my $issues = $post->validate_issues(1);
    if (@{ $issues->{errors} }) {
      die sprintf("Cannot publish %s - validation errors:\n", $post->file)
        . join("\n", map { "  - $_" } @{ $issues->{errors} }) . "\n";
    }

    my $new_file = $self->rename_for_publish($post, $date);
    my $name = $post->name;
    my $msg = $draft ? "⬈ Published $name" : "↻ Republished $name";

    unless ($new_file) {
      add($post->file);
      commit($msg);
      return
    }

    commit($msg);

    ## Record in database
    my $final_file = $new_file;
    my $filename   = basename($final_file);
    $filename = basename(dirname($final_file)) if $post->is_bundle;

    $db->record_published(
      $post->date_ymd,
      $filename,
      $post->type,
      $post->auto,
    );

    push @published,
      {
        file  => $final_file,
        post  => $post,
      };
  }

  method prepare_for_publish($post, $date = undef) {

    my $dt;
    if ($date) {
      # Parse date and add current time
      $dt = $strptime->parse_datetime($date);
      $dt->add(
        hours   => $now_dt->hour,
        minutes => $now_dt->minute,
        seconds => $now_dt->second
      );
    }
    else {
      $dt = $now_dt->clone;
    }

    if ($post->date) {
      $post->set(lastmod => $now_dt->rfc3339);
    }

    if ($post->date =~ /^\d{4}-\d{2}-\d{2}$/) {
      $dt = $strptime->parse_datetime($post->date =~ s/-//gr);
      $dt->add(
        hours   => $now_dt->hour,
        minutes => $now_dt->minute,
        seconds => $now_dt->second
      );
      $post->set(date => $dt->rfc3339);
    }

    if (!$post->date) {
      $post->set(date => $dt->rfc3339);
    }

    if (!$post->slug || length($post->slug) < 10) {
      $post->set(slug => $post->generate_slug($date));
    }

    $post->set('draft' => 0);
    $post->save();
  }

  method rename_for_publish($post, $date = undef) {
    my $old_file = $post->file;
    $date //= $post->date_ymd;

    return unless $post->type;

    # Determine new path
    my $new_file;
    my $type_config = $config->type_config($post->type);
    my $base_path   = catfile('content', $type_config->{path});

    if ($post->is_bundle) {

      # Bundle: move directory
      my $old_dir  = dirname($old_file);
      my $basename = basename($old_dir);

      # Skip if already dated
      return undef if $basename =~ /^\d{8}-/;

      my $new_dir = catfile($base_path, "$date-$basename");
      mv($old_dir, $new_dir);

      $new_file = catfile($new_dir, "index.md");
    }
    else {
      # Single file
      my $basename = basename($old_file, '.md');

      # Skip if already dated
      return undef if $basename =~ /^\d{8}-/;

      $new_file = catfile($base_path, "$date-$basename.md");
      mv($old_file, $new_file);
    }

    add($new_file);
    return $new_file;
  }

  method show_schedule {
    my $queue = $config->publish_queue;
    my $release_config = $config->release_config;
    my $today = DateTime->now(time_zone => $config->timezone)->ymd("");

    my @manual = grep { $_->{date} } @$queue;
    my @drafts = grep { !$_->{date} } @$queue;

    my %schedule;

    # 1. Add manual posts with published status
    foreach my $entry (@manual) {
      my $post = Blog::Release::Post->new(entry => $entry, config => $config);

      # Check if already published
      my $published = $db->get_published_by_date($entry->{date});
      my $in_db = grep { $_->{filename} =~ /\Q$entry->{name}\E/ } @$published;

      if (!$post->is_draft) {
        push @{$schedule{$post->date_ymd}}, {
          post => $post,
          schedule_type => 'published',
        };
        next;
      }

      push @{$schedule{$entry->{date}}}, {
        post => $post,
        schedule_type => $entry->{finished} // 1 ? 'manual' : 'draft',
      };
    }

    # 3. Calculate auto-release dates (chronologically mixed with manual)
    if (@drafts && $release_config) {
      my $dt = $self->_calculate_next_auto_date();
      if ($self->should_auto_release()) {
          $dt->add(days => $release_config->{interval});
      }

      foreach my $draft (@drafts) {
        my $post = Blog::Release::Post->new(entry => $draft, config => $config);

        if (!$post->is_draft) {
          push @{$schedule{$post->date_ymd}}, {
            post => $post,
            schedule_type => 'published',
          };
          next;
        }

        # Skip holiday slots
        while ($self->is_holiday($dt, $release_config->{holidays})) {
          $dt->add(days => $release_config->{interval});
        }

        # Skip occupied slots
        while (exists $schedule{$dt->ymd('')}) {
          $dt->add(days => $release_config->{interval});
        }

        push @{$schedule{$dt->ymd('')}}, {
          post => $post,
          schedule_type => $draft->{finished} // 1 ? 'auto' : 'draft',
        };

        $dt->add(days => $release_config->{interval});
      }
    }

    # 2. Find changed posts and batch to earliest slot
    my $changed = $self->find_changed_posts();
    my $earliest_slot = undef;

    foreach my $post (@$changed) {
      # Don't add to today if already published
      my $today_published = $db->get_published_by_date($today);

      if (@$today_published) {
        # Find earliest available slot
        $earliest_slot //= $self->_find_earliest_slot(\%schedule, $today);
      }
      else {
        $earliest_slot = $self->_find_earliest_slot(\%schedule, $today);
      }

      push @{$schedule{$earliest_slot}}, {
        post => $post,
        schedule_type => 'republish',
      };
    }


    return \%schedule;
  }

  method _find_earliest_slot($schedule, $after_date) {
    # Find first date after $after_date in the schedule
    my @dates = sort grep { $_ gt $after_date } keys %$schedule;
    return $dates[0] if @dates;

    # No scheduled dates, calculate next auto-release slot
    return $self->_calculate_next_auto_date()->ymd("");
  }

  method _calculate_next_auto_date() {
    my $release_config = $config->release_config;
    my $now = DateTime->now(time_zone => $config->timezone);
    my $start_dt = $self->_parse_date($release_config->{startDate});
    my $interval = $release_config->{interval};

    my $days_since = $now->delta_days($start_dt)->in_units('days');
    my $remainder = $days_since % $interval;
    my $dt = $now->clone;

    if ($remainder != 0) {
      $dt->add(days => $interval - $remainder);
    }

    return $dt;
  }


  method _parse_date {
    my $date_str = shift;
    return DateTime::Format::Strptime->new(
      pattern => '%Y%m%d',
      time_zone => $config->timezone,
    )->parse_datetime($date_str);
  }


}

1;

__END__

=pod

=encoding utf-8

=head1 NAME

Blog::Release::Scheduler - Schedule and publish blog posts

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use Blog::Release::Scheduler;

    my $scheduler = Blog::Release::Scheduler->new(
        config  => $config_object,
        future  => 0,
        dry_run => 0,
    );

    # Get posts ready for publication today
    my $posts = $scheduler->get_post_for_publication();

    foreach my $post (@$posts) {
        $scheduler->publish_post($post);
    }

=head1 DESCRIPTION

C<Blog::Release::Scheduler> manages the lifecycle of blog post publication. It handles
manual scheduled posts (by date), automatic "drip" releases based on intervals, and
identifies existing posts that have been modified.

It integrates with Git for file versioning and a database for tracking release history.

=head1 PARAMETERS

=head2 config

An instance of the configuration object. It must provide methods like C<timezone>,
C<publish_queue>, C<release_config>, and C<type_config>.

=head2 future (optional)

Boolean. If true, allows processing of posts dated in the future. Defaults to 0.

=head2 dry_run (optional)

Boolean. If true, actions like Git commits or file moves should be simulated.
Defaults to 0.

=head1 METHODS

=head2 get_post_for_publication()

Returns an arrayref of L<Blog::Release::Post> objects that are eligible for
publication. This includes:

=over 4

=item * Manual posts scheduled for today or earlier.

=item * One automatic post (if today is a release day).

=item * Posts that have changed since the last Git tag.

=back

=head2 get_manual_posts()

Filters the C<publish_queue> for entries with a defined C<date>.

=head2 get_automatic_post()

Determines if today is a valid release day and returns the next unpublished
draft if available.

=head2 should_auto_release()

Returns a boolean based on:

=over 4

=item * Whether a release configuration exists.

=item * If today matches the interval/start date logic.

=item * If today is a holiday (via L<Date::Holidays>).

=item * If a post has already been auto-released today.

=back

=head2 find_changed_posts()

Uses C<git diff> against the previous tag to find modified markdown files in
the C<content/> directory.

=head2 is_auto_release_day()

Calculates if the number of days since the C<startDate> is a multiple of the
configured C<interval>.

=head2 is_holiday($dt, $country_codes)

Checks if the provided L<DateTime> object is a holiday in any of the
provided country codes.

=head2 publish_post($post, $date=undef)

Performs the full publication workflow:

=over 4

=item 1. Prepares metadata (date, slug, draft status).

=item 2. Validates the post.

=item 3. Renames the file to include the YYYYMMDD prefix.

=item 4. Commits the change to Git.

=back

=head2 prepare_for_publish($post, $date=undef)

Updates the post's internal metadata. Sets the C<date>, C<lastmod>
timestamp, generates a slug if missing, and sets C<draft> to 0.

=head2 rename_for_publish($post, $entry=undef)

Physically moves the file or directory on disk to match the published
naming convention (e.g., C<20231025-my-post.md>).

=head1 PRIVATE FUNCTIONS

=head2 get_previous_tag()

Returns the most recent Git tag based on version-sort.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
