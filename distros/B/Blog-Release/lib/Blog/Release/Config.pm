package Blog::Release::Config;
our $VERSION = '0.001';
# ABSTRACT: Load and access release.yml configuration

use Object::Pad;
use YAML::XS qw(LoadFile);

class Blog::Release::Config {
  field $config_file : param = 'release.yml';
  field $data;

  ADJUST {
    die "Config file $config_file not found"
      unless -f $config_file && -r $config_file;
    $data = LoadFile($config_file);
    $data->{timezone} //= $ENV{TZ} // 'America/Aruba';
  }

  method timezone() {
    return $data->{timezone};
  }

  method publish_queue() {
    return $data->{publish} // [];
  }

  method announce_queue() {
    return $data->{announce} // [];
  }

  method type_config($type) {
    return $data->{types}{$type} // {};
  }

  method description_limits($type) {
    my $type_cfg = $self->type_config($type);
    my $min      = $type_cfg->{desc}{min} // 100;
    my $max      = $type_cfg->{desc}{max} // 160;
    return ($min, $max);
  }

  method defaults() {
    return $data->{defaults} // { draft => 0, announce => 0 };
  }

  method site() {
    return $data->{site} // {};
  }

  method builddir() {
    return $data->{builddir} // 'public';
  }

  method filemap() {
    return $data->{filemap} // 'filemap';
  }

  method rss() {
    return $data->{rss} // 'index-publication-dates.xml';
  }

  method sitemap() {
    return $data->{sitemap} // 'sitemap.xml';
  }

  method searchengines() {
    return $self->site->{searchengines} // [];
  }

  method validation_warn_on() {
    return $data->{validation}{'warn-on'} // [14, 7, 3, 2, 1];
  }

  method release_config() {
    return $data->{release};
  }

  method database_file() {
    return $data->{database} // '.blog-release.db';
  }

  method lingua() {
    return $data->{lingua} // {};
  }

  method types() {
    return [keys %{ $data->{types} // {} }];
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Config - Load and access release.yml configuration

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  my $config = Blog::Release::Config->new(
    config_file => 'release.yml'
  );

  my $tz = $config->timezone;
  my @queue = $config->publish_queue;
  my ($min, $max) = $config->description_limits('article');

=head1 DESCRIPTION

Blog::Release::Config loads and provides access to the release.yml
configuration file that drives the blog publishing system.

=head1 METHODS

=head2 new(%params)

  my $config = Blog::Release::Config->new(
    config_file => 'release.yml'  # optional, defaults to 'release.yml'
  );

Creates a new config object. Dies if the config file doesn't exist or isn't readable.

=head2 timezone()

Returns the configured timezone string (defaults to $ENV{TZ} or 'America/Aruba').

=head2 publish_queue()

Returns list of entries from the publish queue.

=head2 announce_queue()

Returns list of entries from the announce queue.

=head2 type_config($type)

Returns configuration hash for a given content type ('article', 'devnull', etc).

=head2 description_limits($type)

Returns ($min, $max) description length limits for a content type.

=head2 defaults()

Returns the defaults hash (draft, announce, etc).

=head2 site()

Returns site configuration (hostname, indexnow key, etc).

=head2 builddir()

Returns the build directory path (default: 'public').

=head2 filemap()

Returns the filemap path (default: 'filemap').

=head2 searchengines()

Returns list of search engine URLs for IndexNow notifications.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
