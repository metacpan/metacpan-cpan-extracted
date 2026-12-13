package Blog::Release::CLI::Validate;
our $VERSION = '0.001';
# ABSTRACT: Validate blog posts

use Moo;
use v5.40;
use File::Spec::Functions qw(catfile);
use Blog::Release::Post;
use namespace::autoclean;
use utf8;

with qw(
  YA::CLI::ActionRole
  Blog::Release::CLI::Role::Base
);

sub action    { 'validate' }
sub usage_pod { 1 }

sub cli_options {
  return ('config=s', 'strict', 'verbose');
}

sub run {
  my $self = shift;

  my @posts = $self->_collect_posts_to_validate();

  $self->_croak("No files to validate") unless @posts;

  my $results = $self->_validate_all_posts(\@posts);

  $self->_check_queue_constraints($results) unless @ARGV;

  exit $self->_determine_exit_code($results);
}

sub _collect_posts_to_validate {
  my $self = shift;

  return @ARGV
    ? $self->_collect_from_args(\@ARGV)
    # This should also gather posts from republish
    : $self->_collect_from_queue();
}

sub _collect_from_args {
  my ($self, $args) = @_;

  my @items;

  foreach my $arg (@$args) {
    if (-f $arg) {
      push @items, { file => $arg };
    }
    elsif (-d $arg) {
      push @items, $self->_scan_directory($arg);
    }
    else {
      warn "Skipping $arg: not a file or directory\n";
    }
  }

  return @items;
}

sub _scan_directory {
  my ($self, $dir) = @_;

  my @items;

  opendir my $dh, $dir or do {
    warn "Cannot open directory $dir: $!\n";
    return ();
  };

  while (my $entry = readdir($dh)) {
    next if $entry =~ /^\./;

    my $path = catfile($dir, $entry);

    # Regular .md file
    if ($entry =~ /\.md$/ && -f $path) {
      push @items, { file => $path };
    }
    # Bundle (directory with index.md)
    elsif (-d $path && -f catfile($path, 'index.md')) {
      push @items, { file => catfile($path, 'index.md') };
    }
  }
  closedir($dh);

  return @items;
}

sub _collect_from_queue {
  my $self = shift;

  my $queue = $self->config->publish_queue;
  my @items;

  foreach my $entry (@$queue) {
    push @items, { entry => $entry, db => $self->db };
  }

  return @items;
}

sub _validate_all_posts {
  my ($self, $items) = @_;

  my $strict = $self->_cli_args->{strict} // 0;

  my %results = (
    has_threshold_warnings => 0,
    already_published => 0,
    unpublished => 0,
    errors => [],
    strict => $strict,
  );

  foreach my $item (@$items) {
    my $post = $self->_create_post($item);
    next unless $post;

    # Track published/unpublished
    if ($post->has_date_prefix) {
      $results{already_published}++;

      # Record in DB if from queue
      if ($item->{entry} && $item->{db}) {
        $self->_record_published_post($post, $item->{entry});
      }

      # Skip validation unless lastmod flag
      unless ($post->frontmatter->{lastmod}) {
        $self->say_verbose("✓ " . $post->file . " - Already published, remove from queue");
        next;
      }

      $self->say_verbose("↻ " . $post->file . " - Republishing with updates");
    }
    else {
      $results{unpublished}++;
    }

    # Validate this post
    my $issues = $post->validate_issues(0, $strict);

    # Filter out "Missing slug" warnings
    @{$issues->{warnings}} = grep { $_ ne 'Missing slug' } @{$issues->{warnings}};

    if (@{$issues->{warnings}} || @{$issues->{errors}}) {
      say "» " . $post->file;
      $self->_print_issues($issues->{warnings}, $issues->{errors});
      say "";
    }

    # Track errors
    push @{$results{errors}}, @{$issues->{errors}};

    # Check for threshold warnings
    if (@{$issues->{warnings}}) {
      if ($strict) {
        $results{has_threshold_warnings} = 1;
      }
      else {
        my $days_until = $post->calculate_days_until;
        if (defined $days_until && $post->should_warn($days_until)) {
          $results{has_threshold_warnings} = 1;
        }
      }
    }
  }

  return \%results;
}

sub _create_post {
  my ($self, $item) = @_;

  return $item->{entry}
    ? Blog::Release::Post->new(entry => $item->{entry}, config => $self->config)
    : Blog::Release::Post->new(file => $item->{file}, config => $self->config);
}

sub _record_published_post {
  my ($self, $post, $entry) = @_;

  my $filename = $post->file;
  $filename =~ s{^content/[^/]+/}{};

  my $existing = $self->db->get_published_by_date($entry->{date});
  my $in_db = grep { $_->{filename} eq $filename } @$existing;

  unless ($in_db) {
    $self->db->record_published($entry->{date}, $filename, $entry->{type}, 0);
  }
}

sub _print_issues {
  my ($self, $warnings, $errors) = @_;

  if (@{$warnings // []}) {
    say "  Warnings:";
    say "  ⚠ $_" for @{$warnings};
  }

  if (@{$errors // []}) {
    say "\nErrors:";
    say "  ✗ $_" for @{$errors};
  }
}

sub _check_queue_constraints {
  my ($self, $results) = @_;

  my $release_config = $self->config->release_config;
  return unless $release_config;

  my $max_published = $release_config->{maxPublished};
  my $min_published = $release_config->{minPublished};

  say "\nQueue status:";

  # Check max published
  if (defined $max_published && $results->{already_published} > $max_published) {
    say "  ✗ $results->{already_published} already published (max: $max_published)";
    $results->{queue_violation} = 1;
  }
  elsif (defined $max_published) {
    say "  ✓ $results->{already_published} already published (max: $max_published)";
  }

  # Check min published
  if (defined $min_published && $results->{unpublished} < $min_published) {
    say "  ✗ $results->{unpublished} unpublished scheduled (min: $min_published)";
    $results->{queue_violation} = 1;
  }
  elsif (defined $min_published) {
    say "  ✓ $results->{unpublished} unpublished scheduled (min: $min_published)";
  }
}

sub _determine_exit_code {
  my ($self, $results) = @_;

  # Errors or queue violations
  return 2 if @{$results->{errors}} || $results->{queue_violation};

  # Threshold warnings
  return 1 if $results->{has_threshold_warnings};

  # Clean
  return 0;
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Validate - Validate blog posts

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release validate [options] [files...]

  # Validate all posts in publish queue
  blog-release validate

  # Validate specific files
  blog-release validate content/article/my-post.md

  # Validate directory
  blog-release validate content/article/

=head1 DESCRIPTION

Validates blog posts for required fields, proper frontmatter, and content
quality. Time-aware validation warns about incomplete posts as they approach
their publish date.

=head1 OPTIONS

=over 4

=item --config=FILE

Path to release.yml config file (default: release.yml)

=item --strict

Validate ALL posts regardless of draft status or publish date.

=item --verbose

Show validation progress and details.

=back

=head1 EXIT CODES

=over 4

=item 0 - All posts validated successfully

=item 1 - Posts have threshold warnings

=item 2 - Validation errors or queue violations

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
