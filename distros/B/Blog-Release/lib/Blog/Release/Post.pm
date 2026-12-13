package Blog::Release::Post;
our $VERSION = '0.001';
# ABSTRACT: Represents a single blog post

use Object::Pad;
use YAML::XS;
use File::Temp;
use File::Basename;
use Digest::MD5 qw(md5_hex);
use DateTime;
use DateTime::Format::Strptime;
use File::Spec::Functions qw(catfile);
use File::Copy;
use Carp qw(croak);
use Try::Tiny;
use List::Util qw(uniq);

class Blog::Release::Post {
  field $file :param = undef;
  field $entry :param = undef;
  field $config :param;
  field $frontmatter;
  field $content;
  field $strptime;
  field $auto :param = 0;

  # In Post.pm ADJUST block when entry is provided

  ADJUST {
    # Resolve file path from entry if needed
    if ($entry && !$file) {
      $file = $self->resolve_path_from_entry($entry);
      croak "Cannot resolve path for entry: $entry->{name}" unless $file;
    }

    croak "Either 'file' or 'entry' parameter required" unless $file;

    $self->parse_frontmatter();
    if ($entry) {
      $self->set('x-type', $entry->{type});
    }

    $strptime = DateTime::Format::Strptime->new(
      pattern   => "%Y-%m-%d",
      time_zone => $config->timezone,
      on_error  => 'undef',
    );
  }

  method name() {
    if ($self->is_bundle) {
      return basename(dirname($file));  # Return directory name
    }
    return basename($file);  # Return filename
  }


  method auto($yes = undef) {
    if (defined $yes) {
      $auto = $yes ? 1 : 0;
    }
    return $auto;
  }


  method resolve_path_from_entry($entry) {

    my $name = $entry->{name};
    my $date = $entry->{date};

    # Strip .md if present
    $name =~ s/\.md$//;

    my $type_config = $config->type_config($entry->{type});
    my $base_path = catfile('content', $type_config->{path});

    my $found;
    opendir(my $dh, $base_path) or croak("Unable to open $base_path");
    while (my $item = readdir($dh)) {
      next if $item eq '.';
      next if $item eq '..';
      if ($item =~ /^(?:[0-9]{8}-)?$name(?:\.md|)$/) {
        $found = catfile($base_path, $item);
        last if -f $found;
        if (-d $found && -f catfile($found, 'index.md')) {
          $found = catfile($found, 'index.md');
          last;
        }
        warn "Unable to find post for $entry->{name}\n";
      }
    }
    close($dh);

    return $found if $found;

    warn "Unable to find post for $entry->{name}\n";
    return undef;
  }

  method parse_frontmatter() {
    open my $fh, '<:utf8', $file or croak "Cannot open $file: $!";

    my $in_frontmatter = 0;
    my @fm_lines;
    my @content_lines;

    while (my $line = <$fh>) {
      chomp $line;

      if (!$in_frontmatter && $line eq '---') {
        $in_frontmatter = 1;
        next;
      }

      if ($in_frontmatter && $line eq '---') {
        $in_frontmatter = 0;
        last;
      }

      push(@fm_lines, $line);
    }

    if (!@fm_lines) {
      croak "No frontmatter found!";
    }
    {
      local $/ = undef;
      $content = <$fh>;
    }

    close $fh;

    my $yaml = join("\n", @fm_lines);

    try {
      my $xs   = YAML::XS->new;
      $frontmatter = $xs->load($yaml);
    }
    catch {
      croak "Unable to read frontmatter from file $file:\n$yaml";
    };

    # Ensure required fields exist with defaults
    $frontmatter->{description} //= "";
    $frontmatter->{tags}        //= [];
    $frontmatter->{draft}       //= $config->defaults->{draft} // 1;
  }

  method file() { return $file; }

  method frontmatter() { return $frontmatter; }

  method content() { return $content; }

  method title() { return $frontmatter->{title} // ""; }

  method description() { return $frontmatter->{description} // ""; }

  method tags() { return $frontmatter->{tags} // []; }

  method keywords() { return $frontmatter->{keywords} // []; }

  method is_draft() { return $frontmatter->{draft} ? 1 : 0; }

  method slug() { return $frontmatter->{slug} // ""; }

  method date() { return $frontmatter->{date} // ""; }

  method date_ymd() {
    my $dt = $strptime->parse_datetime($self->date);
    return $dt->ymd("");
  }

  method type() { return $frontmatter->{'x-type'} // ""; }

  method is_bundle() {
    return $file =~ m{/index\.md$};
  }

  method has_date_prefix() {
    my $basename
      = $self->is_bundle
      ? basename(dirname($file))
      : basename($file, '.md');
    return $basename =~ m{^\d{8}-};
  }

  method set($key, $value) {
    $frontmatter->{$key} = $value;
  }

  method get($key) {
    return $frontmatter->{$key} if exists $frontmatter->{$key};
    return;
  }


  method generate_slug($date = undef) {
    $date //= $self->date;
    my $title = $self->title;

    croak "Cannot generate slug without date and title" unless $date && $title;

    # Sanitize title
    my $sanitized = lc($title);
    $sanitized =~ s/\s+/-/g;
    $sanitized =~ s/[^a-z0-9\s-]+/-/g;
    $sanitized =~ s/^-+|-+$//g;
    $sanitized =~ s/-+/-/g;

    # MD5 suffix from date
    my $md5_hash   = md5_hex($date);
    my $md5_suffix = substr($md5_hash, 0, 4);

    return "$sanitized-$md5_suffix";
  }

  method calculate_days_until() {
    my $date_str = $self->date;
    return undef unless $date_str;

    my $publish_dt = $strptime->parse_datetime($date_str);
    return undef unless $publish_dt;

    my $now = DateTime->now(time_zone => $config->timezone);

    my $delta = $publish_dt->delta_days($now);
    return $delta->in_units('days');
  }

  method should_warn($days_until) {
    my $thresholds = $config->validation_warn_on // [14, 7, 3, 2, 1];
    return grep { $_ == $days_until } @$thresholds;
  }

  method validate_issues($skip_draft_check = 0, $strict = 0) {
    my $errors     = [];
    my $warnings   = [];
    my $days_until = $self->calculate_days_until();

    # Draft/filename mismatch - always errors (unless skipped)
    unless ($skip_draft_check) {
      if ($self->has_date_prefix && $self->is_draft) {
        push @$errors, "Dated file cannot have draft: true";
      }
      if (!$self->has_date_prefix && !$self->is_draft) {
        push @$errors, "Undated file must have draft: true";
      }
    }

    # Content validation
    # In strict mode: always validate, ignore draft status and days_until
    # In normal mode: only for non-drafts
    unless (!$strict && $self->is_draft) {

      # Description length
      my $desc_len = length($self->description);
      my ($min, $max) = $config->description_limits($self->type);

      if ($desc_len < $min || $desc_len > $max) {
        my $issue
          = "Description length $desc_len outside range $min-$max chars";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }

      # Tag count
      my $orig_count = scalar @{ $self->tags };
      my $tag_count = uniq @{ $self->tags };

      if ($orig_count != $tag_count) {
        my $issue = "Duplicate tags detected!";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }
      if ($tag_count < 2) {
        my $issue = "Need at least 2 tags, found $tag_count";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }
      if ($tag_count > 10) {
        my $issue = "Too many tags, found $tag_count (max 10)";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }

      $orig_count = scalar @{ $self->keywords };
      my $keywords = uniq @{ $self->keywords };

      if ($orig_count != $keywords) {
        my $issue = "Duplicate keywords detected!";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }
      if ($keywords < 10) {
        my $issue = "Need at least 10 keywords, found $keywords";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }
      if ($keywords > 20) {
        my $issue = "Too many keywords, found $keywords (max 20)";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }


      # Slug presence and length
      unless ($self->slug) {
        my $issue = "Missing slug";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }

      if (length($self->slug) > 0 && length($self->slug) < 10) {
        my $issue = "Slug is too short";
        if ($strict) {
          push @$warnings, $issue;
        }
        elsif (defined $days_until && $days_until == 0) {
          push @$errors, $issue;
        }
        elsif (defined $days_until && $self->should_warn($days_until)) {
          push @$warnings, $issue;
        }
      }
    }

    return { errors => $errors, warnings => $warnings };
  }

  method save() {
    my $tmp = File::Temp->new();

    binmode $tmp, ':utf8';

    # Write frontmatter
    my $xs   = YAML::XS->new;
    my $yaml = $xs->dump($frontmatter);
    print $tmp $yaml;
    print $tmp "---\n";

    # Write content
    print $tmp $content;
    print $tmp "\n" unless $content =~ /\n$/;

    close $tmp;

    # Replace original file
    move($tmp->filename, $file) or die "Cannot save $file: $!";
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Post - Represents a single blog post

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  my $post = Blog::Release::Post->new(
    file => 'content/article/my-post.md',
    config => $config
  );

  $post->set(draft => 0);
  $post->set(slug => $post->generate_slug('20260309'));

  my @issues = $post->validate_issues();
  die "Validation failed" if @issues;

  $post->save();

=head1 DESCRIPTION

Blog::Release::Post handles individual markdown posts, including
frontmatter parsing, validation, and file operations.

Automatically populates missing frontmatter fields:
- description: "" (if missing)
- tags: [] (if missing)  
- draft: true (if missing, from config defaults)

=head1 METHODS

=head2 new(%params)

  # From file path
  my $post = Blog::Release::Post->new(
    file => 'path/to/post.md',
    config => $config_object
  );

  # From queue entry
  my $post = Blog::Release::Post->new(
    entry => { name => 'my-post.md', type => 'article', date => '20260310' },
    config => $config_object
  );

Creates a new Post object. Accepts either a direct file path or a queue entry.
When given an entry, automatically resolves the correct file path (handling both
regular posts and bundles, dated and undated). Automatically parses frontmatter
on construction.

Parameters:
- file: Direct path to post file (optional if entry provided)
- entry: Queue entry hashref with name, type, date (optional if file provided)
- config: Blog::Release::Config object (required)

=head2 resolve_path_from_entry($entry)

Resolves the actual file path from a queue entry. Tries multiple candidates
to handle both regular posts and bundles, dated and undated files.

Returns the resolved path or undef if not found.

=head2 file()

Returns the file path.

=head2 frontmatter()

Returns the frontmatter hashref.

=head2 content()

Returns the post content (everything after frontmatter).

=head2 title()

Returns the post title.

=head2 description()

Returns the post description.

=head2 tags()

Returns arrayref of tags.

=head2 is_draft()

Returns true if the post is marked as draft.

=head2 slug()

Returns the post slug.

=head2 date()

Returns the post date.

=head2 type()

Infers content type from file path (article, devnull, answerit, etc).

=head2 is_bundle()

Returns true if this is a page bundle (index.md in a directory).

=head2 has_date_prefix()

Returns true if the filename/directory starts with YYYYMMDD-.

=head2 set($key, $value)

Sets a frontmatter field.

  $post->set(draft => 0);
  $post->set(date => '2026-03-09T12:00:00-04:00');

=head2 generate_slug($date)

Generates a slug from title and date. Date defaults to post's date field.

Returns sanitized-title-XXXX where XXXX is 4-char MD5 hash of date.

=head2 calculate_days_until()

Calculates days from now until the post's publish date. Returns undef if no date or invalid date.

=head2 should_warn($days_until)

Returns true if the given number of days matches a configured warning threshold.
Default thresholds: [14, 7, 3, 2, 1]

=head2 validate_issues()

Returns hashref with separate error and warning buckets:

  {
    errors   => [...],  # Critical issues
    warnings => [...]   # Issues on warning thresholds
  }

Validation logic:
- Draft/filename mismatches: always errors
- Content issues (description, tags, slug) for non-drafts:
  - 0 days until publish: errors
  - On warn-on threshold (14, 7, 3, 2, 1 days): warnings
  - Otherwise: not reported

Drafts skip content validation entirely.

=head2 save()

Writes frontmatter and content back to the file.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
