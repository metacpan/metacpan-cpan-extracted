package Blog::Release::Database;
our $VERSION = '0.001';
# ABSTRACT: SQLite database for tracking published posts and announcements

use Object::Pad;
use DBI;
use DateTime;
use File::Spec::Functions qw(catfile);

class Blog::Release::Database {
  field $config :param;
  field $dbh :accessor;
  field $db_file;

  ADJUST {
    $db_file = $config->database_file // '.blog-release.db';

    my $needs_init = !-f $db_file;

    $dbh = DBI->connect(
      "dbi:SQLite:dbname=$db_file",
      "", "",
      {
        RaiseError     => 1,
        AutoCommit     => 1,
        sqlite_unicode => 1,
      }
    ) or die "Cannot connect to database: $DBI::errstr";

    if ($needs_init) {
      $self->initialize_schema();
      $self->rebuild_from_filesystem();
    }
  }

  method initialize_schema() {
    $dbh->do(<<'SQL');
CREATE TABLE IF NOT EXISTS published (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  date TEXT NOT NULL,
  filename TEXT NOT NULL,
  type TEXT NOT NULL,
  auto_released INTEGER DEFAULT 0,
  published_at DATETIME DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(date, filename)
)
SQL

    $dbh->do(<<'SQL');
CREATE TABLE IF NOT EXISTS announced (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  date TEXT NOT NULL,
  post_name TEXT NOT NULL,
  platforms TEXT,
  announced_at DATETIME DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(date, post_name)
)
SQL

    $dbh->do(
      'CREATE INDEX IF NOT EXISTS idx_published_date ON published(date)');
    $dbh->do(
      'CREATE INDEX IF NOT EXISTS idx_published_auto ON published(auto_released)'
    );
    $dbh->do(
      'CREATE INDEX IF NOT EXISTS idx_announced_date ON announced(date)');
  }

  method record_published($date, $filename, $type, $auto_released = 0) {
    my $sth
      = $dbh->prepare(
      'INSERT OR IGNORE INTO published (date, filename, type, auto_released) VALUES (?, ?, ?, ?)'
      );
    $sth->execute($date, $filename, $type, $auto_released);
  }

  method already_published_today() {
    my $today = DateTime->now(time_zone => $config->timezone)->ymd("");

    my $sth = $dbh->prepare(
      'SELECT COUNT(*) FROM published WHERE date = ? AND auto_released = 1');
    $sth->execute($today);

    my ($count) = $sth->fetchrow_array;
    return $count > 0;
  }

  method get_published_by_date($date) {
    my $sth
      = $dbh->prepare(
      'SELECT date, filename, type, auto_released FROM published WHERE date = ? ORDER BY published_at'
      );
    $sth->execute($date);

    my $results = [];
    while (my $row = $sth->fetchrow_hashref) {
      push @$results, $row;
    }

    return $results;
  }

  method get_auto_released() {
    my $sth
      = $dbh->prepare(
      'SELECT date, filename, type FROM published WHERE auto_released = 1 ORDER BY date DESC'
      );
    $sth->execute();

    my $results = [];
    while (my $row = $sth->fetchrow_hashref) {
      push @$results, $row;
    }

    return $results;
  }

  method record_announced($date, $post_name, $platforms) {
    my $platforms_str = ref($platforms) ? join(',', @$platforms) : $platforms;

    my $sth
      = $dbh->prepare(
      'INSERT OR REPLACE INTO announced (date, post_name, platforms, announced_at) VALUES (?, ?, ?, CURRENT_TIMESTAMP)'
      );
    $sth->execute($date, $post_name, $platforms_str);
  }

  method was_announced($date, $post_name) {
    my $sth = $dbh->prepare(
      'SELECT COUNT(*) FROM announced WHERE date = ? AND post_name = ?');
    $sth->execute($date, $post_name);

    my ($count) = $sth->fetchrow_array;
    return $count > 0;
  }

  method get_announced_by_date($date) {
    my $sth
      = $dbh->prepare(
      'SELECT post_name, platforms, announced_at FROM announced WHERE date = ? ORDER BY announced_at'
      );
    $sth->execute($date);

    my $results = [];
    while (my $row = $sth->fetchrow_hashref) {
      push @$results, $row;
    }

    return $results;
  }

  method rebuild() {
    $self->rebuild_from_filesystem();
  }

  method rebuild_from_filesystem() {
    $dbh->do('DELETE FROM published');
    $dbh->do('DELETE FROM announced');

    my $today = DateTime->now(time_zone => $config->timezone)->ymd("");

    # Build queue lookup
    my $queue = $config->publish_queue;
    my %queue_lookup;  # name => has_date

    foreach my $entry (@$queue) {
      my $name = $entry->{name};
      $name =~ s/\.md$//;
      $queue_lookup{$name} = $entry->{date} // undef;
    }

    my $types = $config->types;
    foreach my $type_name (@$types) {
      my $type_config = $config->type_config($type_name);
      my $content_dir = catfile('content', $type_config->{path});

      next unless -d $content_dir;

      opendir my $dh, $content_dir or next;

      while (my $item = readdir($dh)) {
        next if $item =~ /^\./;

        my $full_path = catfile($content_dir, $item);

        # Match dated files: YYYYMMDD-name.md
        if ($item =~ /^(\d{8})-(.+)\.md$/ && -f $full_path) {
          my ($date, $name) = ($1, $2);
          my $filename = "$date-$name.md";

          my $auto = $self->_determine_auto($date, $name, \%queue_lookup, $today);

          $self->record_published($date, $filename, $type_name, $auto);
        }
        # Match dated bundles: YYYYMMDD-name/
        elsif ($item =~ /^(\d{8})-(.+)$/ && -d $full_path) {
          my ($date, $name) = ($1, $2);
          my $index = catfile($full_path, 'index.md');

          next unless -f $index;

          my $filename = "$date-$name";

          my $auto = $self->_determine_auto($date, $name, \%queue_lookup, $today);

          $self->record_published($date, $filename, $type_name, $auto);
        }
      }

      closedir($dh);
    }
  }

  method _determine_auto($date, $name, $queue_lookup, $today) {
    my $auto = 0;  # Default: manual/unknown

    # Only care about auto flag for today's posts
    if ($date eq $today) {
      # If in queue without a date → auto
      if (exists $queue_lookup->{$name} && !defined $queue_lookup->{$name}) {
        $auto = 1;
      }
    }

    return $auto;
  }

  method get_published_count() {
    my $sth = $dbh->prepare('SELECT COUNT(*) FROM published');
    $sth->execute();
    my ($count) = $sth->fetchrow_array;
    return $count;
  }

  method get_announced_count() {
    my $sth = $dbh->prepare('SELECT COUNT(*) FROM announced');
    $sth->execute();
    my ($count) = $sth->fetchrow_array;
    return $count;
  }

  method delete_published_by_date($date) {
    $dbh->do('DELETE FROM published WHERE date = ?', undef, $date);
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Database - SQLite database for tracking published posts and announcements

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  use Blog::Release::Database;

  my $db = Blog::Release::Database->new(config => $config);

  # Record a publication
  $db->record_published('20260305', 'my-post.md', 'article', 1);

  # Check if already auto-released today
  if ($db->already_published_today()) {
    # Skip auto-release
  }

  # Get all auto-released posts
  my $auto = $db->get_auto_released();

=head1 DESCRIPTION

Blog::Release::Database provides SQLite-backed tracking for published posts
and social media announcements. The database is automatically created and
populated from the filesystem if it doesn't exist.

=head1 SCHEMA

  published:
    - id (INTEGER PRIMARY KEY)
    - date (TEXT, YYYYMMDD format)
    - filename (TEXT, with or without date prefix)
    - type (TEXT, content type)
    - auto_released (INTEGER, 1 if auto-released, 0 if manual)
    - published_at (DATETIME)

  announced:
    - id (INTEGER PRIMARY KEY)
    - date (TEXT, YYYYMMDD format)
    - post_name (TEXT)
    - platforms (TEXT, comma-separated)
    - announced_at (DATETIME)

=head1 METHODS

=head2 new(%params)

  my $db = Blog::Release::Database->new(config => $config);

Creates database connection. If database doesn't exist, creates schema
and rebuilds from filesystem.

=head2 initialize_schema()

Creates tables and indexes if they don't exist.

=head2 rebuild_from_filesystem()

Scans content/** for all YYYYMMDD-* files and populates the published table.
Called automatically on first initialization.

=head2 scan_directory($path, $type)

Scans a directory for dated files/bundles and records them.

=head2 record_published($date, $filename, $type, $auto_released)

Records a published post in the database.

  $db->record_published('20260305', '20260305-my-post.md', 'article', 1);

=head2 already_published_today()

Returns true if an auto-released post was already published today.

=head2 get_published_by_date($date)

Returns arrayref of all posts published on the given date.

=head2 get_auto_released()

Returns arrayref of all auto-released posts, newest first.

=head2 record_announced($date, $post_name, $platforms)

Records that a post was announced on social platforms.

  $db->record_announced('20260305', 'my-post', ['mastodon', 'reddit']);

=head2 was_announced($date, $post_name)

Returns true if the post was already announced on the given date.

=head2 get_announced_by_date($date)

Returns arrayref of all announcements for the given date.

=head2 rebuild()

Clears all data and rebuilds from filesystem. Useful if database gets
out of sync.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
