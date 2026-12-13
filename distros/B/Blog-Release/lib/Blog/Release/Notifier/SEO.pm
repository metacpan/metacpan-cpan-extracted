package Blog::Release::Notifier::SEO;
our $VERSION = '0.001';
# ABSTRACT: Notify search engines via IndexNow

use Object::Pad;
use LWP::UserAgent;
use HTTP::Request;
use HTTP::Headers;
use JSON::XS qw(encode_json);
use Blog::Release;

class Blog::Release::Notifier::SEO {
  field $config : param;
  field $ua;

  ADJUST {
    $ua = LWP::UserAgent->new(
      agent => sprintf("%s/%s", 'Blog::Release', $Blog::Release::VERSION),
      protocols_allowed => [qw(https http)],
      timeout           => 10,
    );
  }

  method notify($urls) {
    return unless @$urls;

    my $site = $config->site;

    my $data = {
      host    => $site->{hostname},
      key     => $site->{indexnow},
      urlList => $urls,
    };

    my $json = encode_json($data);

    my @results;
    foreach my $engine (@{ $config->searchengines }) {
      my $result = $self->notify_engine($engine, $json);
      push @results,
        {
        engine  => $engine,
        success => $result->{success},
        status  => $result->{status},
        message => $result->{message},
        };
    }

    return \@results;
  }

  method notify_engine($engine, $json) {
    my $req = HTTP::Request->new(
      POST => "https://$engine/indexnow",
      HTTP::Headers->new('Content-Type' => 'application/json',),
      $json
    );

    my $res = $ua->request($req);

    if ($res->is_success) {
      return {
        success => 1,
        status  => $res->code,
        message => 'Notification sent successfully',
      };
    }
    else {
      warn "IndexNow notification failed for $engine:\n";
      warn $req->as_string, "\n";
      warn $res->as_string, "\n";

      return {
        success => 0,
        status  => $res->code,
        message => $res->status_line,
      };
    }
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::Notifier::SEO - Notify search engines via IndexNow

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  use Blog::Release::Notifier::SEO;

  my $notifier = Blog::Release::Notifier::SEO->new(config => $config);

  my $results = $notifier->notify([
    'https://example.com/new-post/',
    'https://example.com/another-post/',
  ]);

  foreach my $result (@$results) {
    if ($result->{success}) {
      say "Notified $result->{engine}";
    } else {
      warn "Failed to notify $result->{engine}: $result->{message}";
    }
  }

=head1 DESCRIPTION

Blog::Release::Notifier::SEO sends IndexNow notifications to search engines
when new URLs are published.

IndexNow is a protocol that allows websites to instantly notify search engines
about latest content changes.

=head1 METHODS

=head2 new(%params)

  my $notifier = Blog::Release::Notifier::SEO->new(config => $config);

Creates a new SEO notifier. Requires config with:
- site->hostname
- site->indexnow (API key)
- searchengines (arrayref of endpoints)

=head2 notify($urls)

Sends IndexNow notifications to all configured search engines.

Parameters:
- $urls: arrayref of URLs to notify about

Returns arrayref of results:
  [
    {
      engine => 'api.indexnow.org',
      success => 1,
      status => 200,
      message => 'Notification sent successfully'
    },
    ...
  ]

=head2 notify_engine($engine, $json)

Sends notification to a single search engine endpoint.

Parameters:
- $engine: search engine endpoint (e.g., 'api.indexnow.org')
- $json: JSON payload to send

Returns hashref with success, status, and message.

=head1 SUPPORTED SEARCH ENGINES

IndexNow is supported by:

=over

=item IndexNox

api.indexnow.org

=item Bing

www.bing.com

=item Yandex

yandex.com

=item Seznam.cz

search.seznam.cz

=item Naver

searchadvisor.naver.com

=item Amazon

indexnow.amazonbot.amazon

=item Yep

indexnow.yep.com

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
