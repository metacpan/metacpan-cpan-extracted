package Blog::Release::CLI::Publish;
our $VERSION = '0.001';
# ABSTRACT: Deploy to Netlify and notify search engines

use Moo;
use v5.40;
use Blog::Release::FileMap;
use Blog::Release::Publisher;
use Blog::Release::Publisher::CleanPublicationRSS;
use Blog::Release::Notifier::SEO;
use namespace::autoclean;
use utf8;

with qw(
  YA::CLI::ActionRole
  Blog::Release::CLI::Role::Base
);

sub action    { 'publish' }
sub usage_pod { 1 }

sub cli_options {
  return ('config=s', 'filemap|filemap-only', 'verbose');
}

sub run {
  my $self = shift;

  # Fix RSS publication dates before filemap SHA generation
  my $rss = Blog::Release::Publisher::CleanPublicationRSS->new(
    builddir => $self->config->builddir,
  );
  $rss->fix_dates();

  # Generate filemap
  my $filemap = Blog::Release::FileMap->new(config => $self->config);
  $filemap->generate();

  # Load filemap into hashes for Netlify
  my ($files, $sha_map) = $self->load_filemap();

  my $file_count = scalar(keys %$files);

  # If filemap-only mode, show stats and exit
  if ($self->_cli_args->{'filemap'}) {
    $self->show_filemap_stats($files, $sha_map);
    return;
  }

  # Check for Netlify API key (only needed for actual deploy)
  my $api_key = $ENV{NETLIFY_API_KEY} || $ENV{NETLIFY_API_TOKEN};
  $self->_croak("NETLIFY_API_KEY or NETLIFY_API_TOKEN environment variable required")
    unless $api_key;

  # Initialize publisher
  my $publisher = Blog::Release::Publisher->new(
    config  => $self->config,
    api_key => $api_key
  );

  # Deploy
  my $result = $publisher->deploy($files, $sha_map);

  unless ($result->{deployed}) {
    $self->say_verbose($result->{message});
    return;
  }

  # Commit updated RSS baseline now that deploy succeeded
  $rss->update_baseline();

  if ($self->verbose) {
    say "Loaded $file_count files from filemap";
    say "Deployed as tag: $result->{tag}";
    say "Upload $result->{files_uploaded} files";
    say "Deploy ID: $result->{deploy_id}";
  }

  # Handle sitemap changes and notifications
  if ($result->{sitemap_changed}) {
    $self->handle_sitemap_changes($result->{sitemap_changed});
  }
}

sub handle_sitemap_changes {
  my ($self, $changes) = @_;

  my $added   = $changes->{added};
  my $removed = $changes->{removed};
  my $updated = $changes->{updated};

  my @changes = (@$added, @$removed, @$updated);

  return unless @changes;

  my $seo           = Blog::Release::Notifier::SEO->new(config => $self->config);
  my $notifications = $seo->notify(\@changes);

  if ($self->verbose) {
    foreach my $notif (@$notifications) {
      if ($notif->{success}) {
        say "  ✓ $notif->{engine}";
      }
      else {
        say "  ✗ $notif->{engine}: $notif->{message}";
      }
    }
  }
}

sub load_filemap {
  my $self = shift;

  my $mapfile = $self->config->filemap;
  my %files;
  my %sha_map;

  open my $fh, '<', $mapfile or die "Cannot open $mapfile: $!\n";
  while (<$fh>) {
    chomp;
    next if /^\s*$/;

    my ($sha, $path) = split(/\s+/, $_, 2);
    next unless $sha && $path;

    $sha_map{$sha} = $path;

    # Strip builddir prefix for Netlify
    my $builddir = $self->config->builddir;
    my $relative = $path;
    $relative =~ s{^\Q$builddir\E/}{};

    $files{$relative} = $sha;
  }
  close $fh;

  return (\%files, \%sha_map);
}

sub show_filemap_stats {
  my ($self, $files, $sha_map) = @_;

  my $builddir = $self->config->builddir;

  # Calculate file sizes
  my @file_stats;
  foreach my $sha (keys %$sha_map) {
    my $path = $sha_map->{$sha};
    if (-f $path) {
      my $size = -s $path;
      my $relative = $path;
      $relative =~ s{^\Q$builddir\E/}{};
      push @file_stats, {
        path => $relative,
        size => $size,
        sha  => substr($sha, 0, 7)
      };
    }
  }

  if ($self->verbose) {
    @file_stats = sort { $b->{size} <=> $a->{size} } @file_stats;
    my $total_size = 0;
    $total_size += $_->{size} for @file_stats;

    say "\nFilemap Summary:";
    say "  Total files: " . scalar(@file_stats);
    say "  Total size: " . format_bytes($total_size);

    if (@file_stats) {
      say "\nTop 10 files by size:";
      my $count = @file_stats > 10 ? 10 : scalar(@file_stats);
      for (my $i = 0; $i < $count; $i++) {
        my $stat = $file_stats[$i];
        printf("  %s  %-9s %-50s\n",
          $stat->{sha},
          format_bytes($stat->{size}),
          $stat->{path},
        );
      }
    }
  }
}

sub format_bytes {
  my $bytes = shift;

  return "${bytes}B" if $bytes < 1024;

  my $kb = $bytes / 1024;
  return sprintf("%.3fKB", $kb) if $kb < 1024;

  my $mb = $kb / 1024;
  return sprintf("%.3fMB", $mb) if $mb < 1024;

  my $gb = $mb / 1024;
  return sprintf("%.3fGB", $gb);
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Publish - Deploy to Netlify and notify search engines

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release publish [options]

  # Deploy changes
  blog-release publish

  # Use different config
  blog-release publish --config other-release.yml

=head1 DESCRIPTION

Handles the full deployment workflow:

=over 4

=item 1. Fix RSS publication dates

Restores original publication dates for existing posts before filemap
generation, preventing republishes from spamming Planet Perl.

=item 2. Generate filemap

Scans build directory and creates SHA1 checksums for all files.

=item 3. Deploy to Netlify

Uploads changed files to Netlify. Netlify determines what actually
needs deploying - if no files needed, deployment is cancelled.

=item 4. Update RSS baseline

Commits the fixed RSS as the new baseline. Only runs on successful deploy.

=item 5. Update sitemap

Compares old and new sitemaps, commits if changed.

=item 6. Create git tag

Tags the release with YYYYMMDD## format.

=item 7. Notify search engines

Sends IndexNow notifications for new URLs.

=back

=head1 OPTIONS

=over 4

=item --config=FILE

Path to release.yml config file (default: release.yml)

=item --filemap-only

Generate filemap and show statistics without deploying.

=back

=head1 ENVIRONMENT

Requires either:

=over 4

=item NETLIFY_API_KEY

Netlify API key for authentication

=item NETLIFY_API_TOKEN

Alternative to NETLIFY_API_KEY

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
