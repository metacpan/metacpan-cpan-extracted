package Blog::Release::Publisher;
our $VERSION = '0.001';
# ABSTRACT: Deploy to Netlify and manage releases

use Object::Pad;
use DateTime;
use WebService::Netlify;
use File::Copy;
use XML::LibXML;
use XML::LibXML::XPathContext;
use Blog::Release::Git qw(add commit tag next_tag);

class Blog::Release::Publisher {
  field $config  : param;
  field $netlify : param;

  sub BUILDARGS {
    my ($class, %args) = @_;

    my $netlify = WebService::Netlify->new(api_key => delete $args{api_key});

    $args{netlify} = $netlify;

    return (%args);
  }

  method deploy($files, $sha_map) {

    # Generate next tag
    my $release_tag = next_tag();

    # Deploy to Netlify
    my $answer = $netlify->deploy_site($config->site->{id}, $files,
      title => $release_tag);

    my $deploy_id      = $answer->{id};
    my $required_files = $answer->{required};

    # Netlify says nothing needed - cancel and exit
    if (!@$required_files) {
      $netlify->cancel_deploy($deploy_id);
      return {
        deployed => 0,
        tag      => $release_tag,
        message  => 'No changes, deployment cancelled'
      };
    }

    # Upload required files
    foreach my $sha (@$required_files) {
      next unless exists $sha_map->{$sha};
      $netlify->deploy_file($deploy_id, delete $sha_map->{$sha});
    }

    # Commit filemap
    add($config->filemap);
    commit("Update filemap for $release_tag");

    # Check sitemap changes
    my $sitemap_changed = $self->update_sitemap($release_tag);

    # Create release tag
    tag($release_tag, "Release $release_tag");

    return {
      deployed        => 1,
      tag             => $release_tag,
      deploy_id       => $deploy_id,
      files_uploaded  => scalar @$required_files,
      sitemap_changed => $sitemap_changed,
    };
  }

  method update_sitemap($release_tag) {
    my $builddir    = $config->builddir;
    my $new_sitemap = "$builddir/sitemap.xml";
    my $old_sitemap = "sitemap.xml";

    return 0 unless -f $new_sitemap;

    # Load both sitemaps
    my $curr_urls = $self->sitemap_urls($new_sitemap);
    my $prev_urls = -f $old_sitemap ? $self->sitemap_urls($old_sitemap) : {};

    # Find changes
    my @removed = grep { !exists $curr_urls->{$_} } keys %$prev_urls;
    my @added   = grep { !exists $prev_urls->{$_} } keys %$curr_urls;
    my @updated = grep {
      exists $prev_urls->{$_}
        && $prev_urls->{$_} ne $curr_urls->{$_}
    } keys %$curr_urls;

    # No changes
    return 0 if !@added && !@removed && !@updated;

    # Copy new sitemap
    copy($new_sitemap, $old_sitemap) or die "Cannot copy sitemap: $!";

    # Commit
    add($old_sitemap);
    commit("Update sitemap for $release_tag");

    return {
      added   => \@added,
      removed => \@removed,
      updated => \@updated,
    };
  }

  method sitemap_urls($file) {
    return {} unless -f $file;

    my %urls;
    my $doc    = XML::LibXML->load_xml(location => $file, suppress_errors=> 1);
    my $parser = XML::LibXML::XPathContext->new($doc);
    $parser->registerNs('sm', 'http://www.sitemaps.org/schemas/sitemap/0.9');


    my $nodes = $parser->findnodes('//sm:urlset/sm:url/sm:loc');
    $nodes->foreach(
      sub {
        my $uri = $_->textContent;
        # some pages don't have lastmod..
        my $ts = $parser->findnodes('sm:lastmod', $_->parentNode)->[0];
        $urls{$uri} = $ts ? $ts->textContent : 1;
      }
    );

    return \%urls;
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Publisher - Deploy to Netlify and manage releases

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  use Blog::Release::Publisher;

  my $publisher = Blog::Release::Publisher->new(
    config => $config,
    api_key => $ENV{NETLIFY_API_KEY} || $ENV{NETLIFY_API_TOKEN}
  );

  # Read filemap and build both structures
  my %files;     # relative paths for Netlify
  my %sha_map;   # full paths for file upload

  open my $fh, '<', 'filemap' or die $!;
  while (<$fh>) {
    chomp;
    next if /^\s*$/;
    my ($sha, $path) = split(/\s+/, $_, 2);
    next unless $sha && $path;

    $sha_map{$sha} = $path;

    # Strip builddir prefix for Netlify
    my $relative = $path;
    $relative =~ s{^public/}{};
    $files{$relative} = $sha;
  }
  close $fh;

  my $result = $publisher->deploy(\%files, \%sha_map);

  if ($result->{deployed}) {
    say "Deployed as $result->{tag}";
  }

=head1 DESCRIPTION

Blog::Release::Publisher handles deployment to Netlify, sitemap updates,
and git tagging.

Netlify determines what actually needs deploying - if it says no files
are needed, the deployment is cancelled and nothing else happens.

=head1 METHODS

=head2 new(%params)

  my $publisher = Blog::Release::Publisher->new(
    config => $config,
    api_key => $api_key
  );

Creates a new Publisher. Requires:
- config: Blog::Release::Config object
- api_key: Netlify API key or token

=head2 deploy($files, $sha_map)

Handles the full deployment workflow:

1. Generate next tag
2. Deploy to Netlify with file list
3. Netlify responds with required files
4. If empty → cancel deploy, return deployed => 0
5. If has files → upload them
6. Update sitemap if URLs changed
7. Commit filemap (and sitemap if changed)
8. Create git tag

Parameters:
- $files: hashref of { 'path/to/file.html' => 'sha1...' } (relative paths)
- $sha_map: hashref of { 'sha1...' => 'public/path/to/file.html' } (full paths)

Returns hashref:
  {
    deployed => 1,
    tag => '2026030600',
    deploy_id => 'abc123',
    files_uploaded => 42,
    sitemap_changed => { added => [...], removed => [...] }
  }

=head2 update_sitemap($release_tag)

Compares old and new sitemaps, updates if changed, commits.

Returns false if no changes, or hashref:
  { added => [...], removed => [...] }

=head2 sitemap_urls($file)

Parses sitemap XML and returns hashref of URLs.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
