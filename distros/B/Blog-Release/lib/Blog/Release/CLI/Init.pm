package Blog::Release::CLI::Init;
our $VERSION = '0.001';
# ABSTRACT: Initialize or rebuild the database

use Moo;
use v5.40;
use namespace::autoclean;
use utf8;
use XML::LibXML;
use File::Spec::Functions qw(catfile);

with qw(
  YA::CLI::ActionRole
  Blog::Release::CLI::Role::Base
);

sub action    { 'init' }
sub usage_pod { 1 }

sub cli_options {
  return ('config=s', 'force');
}

sub run {
  my $self = shift;

  my $config_file = $self->_cli_args->{config} // 'release.yml';
  my $db_file     = $self->config->database_file // '.blog-release.db';

  # Create config if it doesn't exist
  if (!-f $config_file) {
    say "Creating $config_file...";
    $self->create_default_config($config_file);
  }

  # Initialize RSS baseline
  $self->init_rss_baseline();

  # Initialize sitemap baseline
  $self->init_sitemap_baseline();

  # Initialize/rebuild database
  if (-f $db_file && !$self->_cli_args->{force}) {
    say "Database already exists. Use --force to rebuild.";
    return;
  }

  say "Rebuilding database from filesystem...";
  $self->db->rebuild();
  say "Database initialized successfully";

  my $count = $self->db->get_published_count();
  say "Found $count published posts";

}

sub init_rss_baseline {
  my $self = shift;

  my $baseline_file = $self->config->rss;

  if (-f $baseline_file && !$self->_cli_args->{force}) {
    say "RSS baseline already exists, skipping (use --force to reinitialize)";
    return;
  }

  my $source_rss = catfile($self->config->builddir, 'index.xml');

  unless (-f $source_rss) {
    say "No RSS feed found at $source_rss, skipping RSS baseline";
    say "Run hugo --minify first, then blog-release init";
    return;
  }

  my $xml     = XML::LibXML->load_xml(location => $source_rss);
  $_->unbindNode() for $xml->findnodes('//item');
  $xml->toFile($baseline_file);

  say "Created RSS baseline: $baseline_file";
}

sub init_sitemap_baseline {
  my $self = shift;

  my $baseline_file = 'sitemap.xml';

  if (-f $baseline_file && !$self->_cli_args->{force}) {
    say "Sitemap baseline already exists, skipping (use --force to reinitialize)";
    return;
  }

  my $source_sitemap = catfile($self->config->builddir, 'sitemap.xml');

  unless (-f $source_sitemap) {
    say "No sitemap found at $source_sitemap, skipping sitemap baseline";
    say "Run hugo --minify first, then blog-release init";
    return;
  }

  my $xml = XML::LibXML->load_xml(location => $source_sitemap);

  # Remove all url entries, keep the skeleton
  $_->unbindNode() for $xml->findnodes('//url');
  $xml->toFile($baseline_file);

  say "Created sitemap baseline: $baseline_file";
}

sub create_default_config {
  my ($self, $filename) = @_;

  my $tz = $ENV{TZ} // 'America/Aruba';

  my $today = DateTime->now(time_zone => $tz)->ymd('');

  write_file($filename, <<"EOF");
---
timezone: $tz
builddir: public
filemap: filemap
database: .blog-release.db

release:
  startDate: $today
  interval: 14
  holidays: []
  maxPublished: 4
  minPublished: 4

types:
  article:
    path: article
    desc:
      min: 100
      max: 180

site:
  id: your-netlify-site-id
  hostname: example.com
  indexnow: your-indexnow-key
  searchengines:
    - api.indexnow.org
    - www.bing.com
    - indexnow.amazonbot.amazon
    - yandex.com
    - indexnow.yep.com
    - searchadvisor.naver.com
    - search.seznam.cz

publish: []

EOF

  say "Created $filename - please edit with your site details";
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Init - Initialize or rebuild the database

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release init [options]

  # Initialize database and baselines
  blog-release init

  # Force rebuild of everything
  blog-release init --force

=head1 DESCRIPTION

Initializes or rebuilds the blog release system. Run this once after a fresh
checkout, or after C<hugo --minify> on an existing site.

Creates:

=over 4

=item Database

Rebuilt from filesystem. Existing published posts are detected by filename
prefix.

=item RSS baseline (C<index-publication-dates.xml>)

An empty RSS skeleton used by C<blog-release rss> and C<blog-release publish>
to preserve original publication dates. Created without items so all existing
posts appear as "new" on the first publish - after which the baseline is
updated automatically.

=item Sitemap baseline (C<sitemap.xml>)

An empty sitemap skeleton used to detect URL changes between deploys.

=back

Both baseline files require a Hugo build to exist in the configured builddir
first. If they are not found, init will skip them with instructions.

=head1 OPTIONS

=over 4

=item --config=FILE

Path to release.yml config file (default: release.yml)

=item --force

Reinitialize everything, including existing database and baseline files.

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
