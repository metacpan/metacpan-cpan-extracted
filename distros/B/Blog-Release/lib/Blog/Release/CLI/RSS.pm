package Blog::Release::CLI::RSS;
our $VERSION = '0.001';
# ABSTRACT: Fix RSS publication dates after Hugo build

use Moo;
use v5.40;
use Blog::Release::Publisher::CleanPublicationRSS;
use DateTime::Format::Mail;
use XML::LibXML;
use namespace::autoclean;
use utf8;

with qw(
  YA::CLI::ActionRole
  Blog::Release::CLI::Role::Base
);

sub action    { 'rss' }
sub usage_pod { 1 }

sub cli_options {
  return ('config=s', 'verbose', 'refresh-date=s');
}

sub run {
  my $self = shift;

  my $refresh_date;
  if (my $date_str = $self->_cli_args->{'refresh-date'}) {
    $refresh_date = DateTime::Format::Mail->parse_datetime($date_str);
  }

  my $rss = Blog::Release::Publisher::CleanPublicationRSS->new(
    builddir      => $self->config->builddir,
    baseline_file => $self->config->rss,
    defined $refresh_date ? (refresh_date => $refresh_date) : (),
  );

  if ($self->verbose) {
    $self->_fix_dates_verbose($rss);
  }
  else {
    $rss->fix_dates();
  }
}

sub _fix_dates_verbose {
  my ($self, $rss) = @_;

  my $builddir      = $self->config->builddir;
  my $baseline_file = $self->config->rss;
  my $source_rss    = "$builddir/index.xml";
  my $fixed_rss     = "$builddir/index-publication-dates.xml";

  # Snapshot dates before
  my %before;
  if (-f $baseline_file) {
    my $xml = XML::LibXML->load_xml(location => $baseline_file);
    for my $item ($xml->findnodes('//item')) {
      $before{ $item->findvalue('link') } = $item->findvalue('pubDate');
    }
  }
  elsif (-f $source_rss) {
    my $xml = XML::LibXML->load_xml(location => $source_rss);
    for my $item ($xml->findnodes('//item')) {
      $before{ $item->findvalue('link') } = $item->findvalue('pubDate');
    }
  }

  $rss->fix_dates();

  # Snapshot dates after
  return unless -f $fixed_rss;

  my $xml = XML::LibXML->load_xml(location => $fixed_rss);
  for my $item ($xml->findnodes('//item')) {
    my $link  = $item->findvalue('link');
    my $after = $item->findvalue('pubDate');
    my $title = $item->findvalue('title');

    if (!exists $before{$link}) {
      say "  + $title (new)";
    }
    elsif ($before{$link} ne $after) {
      say "  ~ $title";
      say "      $before{$link}";
      say "    → $after";
    }
  }
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::RSS - Fix RSS publication dates after Hugo build

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release rss [options]

  # Fix RSS dates silently
  blog-release rss

  # Show what changed
  blog-release rss --verbose

  # Refresh posts older than a given date
  blog-release rss --refresh-date "Mon, 01 Jan 2023 00:00:00 +0000"

=head1 DESCRIPTION

Fixes RSS publication dates after a Hugo build. Hugo updates C<pubDate> for
any post with a changed C<lastModified>, which would cause republished posts
to appear as new in feed readers and Planet Perl.

This command restores original publication dates for existing posts using the
stored baseline, leaving only genuinely new posts with their Hugo-generated
dates.

Does not commit anything to git. Run before C<blog-release publish> if you
want to inspect changes first.

=head1 OPTIONS

=over 4

=item --config=FILE

Path to release.yml config file (default: release.yml)

=item --verbose

Show which posts had dates restored and what changed.

=item --refresh-date=DATE

Allow posts with a pubDate older than this date to get a refreshed date.
Accepts mail-format dates: C<Mon, 01 Jan 2023 00:00:00 +0000>

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
