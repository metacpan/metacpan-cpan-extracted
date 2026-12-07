# Copyright 2026 Google LLC and contributors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

package Google::Auth::Credentials;

use strict;
use warnings;

use Moo;
use URI;
use Time::Piece;
use Google::Auth::Exceptions;
use Time::HiRes;
use Log::Any qw($log);

has access_token => (is => 'rw',);

has expires_at => (is => 'rw',);

has universe_domain => (
  is      => 'ro',
  default => sub { 'googleapis.com' },
);

has quota_project_id => (
  is       => 'ro',
  required => 0,
);

has project_id => (
  is       => 'ro',
  required => 0,
);

has _is_universe_pinned => (
  is      => 'ro',
  default => sub { 0 },
);

has clock_skew => (
  is      => 'ro',
  default => sub { 300 },
);

has is_refreshing => (
  is      => 'rw',
  default => sub { 0 },
);

has transport => (
  is      => 'ro',
  lazy    => 1,
  builder => '_build_transport',
);

sub _build_transport {
  my ($self) = @_;
  if ($self->can('ua') && defined $self->ua) {
    if (eval { $self->ua->can('_is_google_transport') }) {
      return $self->ua;
    }
    if (eval { $self->ua->isa('LWP::UserAgent') }) {
      require Google::Cloud::Transport::Adapter::LWP;
      return Google::Cloud::Transport::Adapter::LWP->new(
        user_agent => $self->ua);
    }
  }
  require Google::Cloud::Transport::Adapter::HTTPTiny;
  return Google::Cloud::Transport::Adapter::HTTPTiny->new();
}

around BUILDARGS => sub {
  my ($orig, $class, @args) = @_;

  # Standardize arguments to a hashref
  my $args;
  if (@args == 1 && ref $args[0] eq 'HASH') {
    $args = {%{$args[0]}};
  } else {
    $args = {@args};
  }

  # If universe_domain is explicitly passed in code/options, it is pinned (trusted).
  if (exists $args->{universe_domain}) {
    $args->{_is_universe_pinned} //= 1;
  }

  if (my $json = $args->{json_key}) {
    $args->{quota_project_id} //= $json->{quota_project_id};
    $args->{project_id}       //= $json->{project_id};
  }

  $args->{project_id} //= $ENV{GOOGLE_CLOUD_PROJECT};

  return $class->$orig($args);
};

sub fetch_access_token {
  my ($self, %options) = @_;
  Google::Auth::Error->throw(
    'fetch_access_token must be implemented by subclasses');
}

sub is_expired {
  my ($self, %options) = @_;
  my $expires = $self->expires_at;
  return 1 if !defined $expires;

  my $skew = $options{clock_skew} // $self->clock_skew;

  my $expiry_epoch;
  if ($expires =~ /^\d+$/) {
    $expiry_epoch = $expires;
  } else {
    my $tp = eval { Time::Piece->strptime($expires, '%Y-%m-%dT%H:%M:%SZ') };
    if ($@ || !$tp) {
      $tp = eval { Time::Piece->strptime($expires, '%Y-%m-%dT%H:%M:%S.%fZ'); };
    }
    $expiry_epoch = $tp ? $tp->epoch : time();
  }

  my $now     = time;
  my $expired = ($now + $skew >= $expiry_epoch) ? 1 : 0;
  $log->tracef(
'Token expiration check for %s: expires_at=%s (epoch=%s), skew=%d, now=%s, expired=%d',
    ref $self, $expires, $expiry_epoch, $skew, $now, $expired);
  return $expired;
}

sub get_token {
  my ($self, %options) = @_;

  if ($self->is_refreshing) {
    $log->debugf(
'Token refresh is already active in another thread/coroutine for %s. Yielding...',
      ref $self
    );
    my $limit = 30;
    while ($self->is_refreshing && $limit-- > 0) {
      if (exists $INC{'Coro.pm'}) {
        Coro::cede();
      } elsif (exists $INC{'threads.pm'}) {
        threads->yield();
      } else {
        Time::HiRes::sleep(0.1);
      }
    }
    $log->debugf('Resume from lock for %s. Access token is: %s',
      ref $self, defined $self->access_token ? 'PRESENT' : 'MISSING');
    return $self->access_token;
  }

  if ($self->is_expired(%options) || !defined $self->access_token) {
    $log->infof(
      'Access token is missing or expired for %s. Initiating refresh...',
      ref $self);
    $self->is_refreshing(1);
    eval { $self->fetch_access_token(%options); };
    my $err = $@;
    $self->is_refreshing(0);
    if ($err) {
      $log->errorf('Failed to fetch access token for %s: %s', ref $self, $err);
      die $err;
    }
    $log->infof('Successfully refreshed access token for %s.', ref $self);
  }
  return $self->access_token;
}

sub apply {
  my ($self, $req_or_headers, %options) = @_;
  $log->debugf('Applying credentials decoration for %s...', ref $self);
  my $token = $self->get_token(%options);

  if (ref $req_or_headers eq 'HASH') {
    $req_or_headers->{Authorization}         = 'Bearer ' . $token;
    $req_or_headers->{'X-Goog-User-Project'} = $self->quota_project_id
      if $self->quota_project_id;
  } elsif (eval { $req_or_headers->isa('HTTP::Request') }) {
    $req_or_headers->header(Authorization         => 'Bearer ' . $token);
    $req_or_headers->header('X-Goog-User-Project' => $self->quota_project_id)
      if $self->quota_project_id;
  } else {
    $log->errorf(
      'Invalid apply target type: %s',
      ref $req_or_headers || $req_or_headers
    );
    Google::Auth::Error->throw(
      'apply expected a HASH reference or HTTP::Request object');
  }
  $log->debugf('Credentials applied successfully.');
}

sub _validate_url {
  my ($self, $url_str, $name) = @_;
  return unless defined $url_str;

  my $uri    = URI->new($url_str);
  my $scheme = lc($uri->scheme // '');

  unless ($scheme eq 'https') {
    $log->errorf('URL %s (%s) uses non-HTTPS scheme (%s)',
      $name, $url_str, $scheme);
    Google::Auth::Error->throw('URL ' .
        $name . ' (' .
        $url_str .
        ') carries security violation: scheme must be https');
  }

  my $host = lc($uri->can('host') ? ($uri->host // '') : '');

  unless ($host) {
    Google::Auth::Error->throw('Invalid URL for ' . $name . ': ' . $url_str);
  }

  my $universe_domain = $self->universe_domain // 'googleapis.com';

  my $is_valid = 0;
  if ($host eq 'googleapis.com' || $host =~ /\.googleapis\.com$/) {
    $is_valid = 1;
  } elsif ($host eq $universe_domain || $host =~ /\.\Q$universe_domain\E$/) {
    my $is_pinned = $self->_is_universe_pinned;

    if ($is_pinned) {
      $is_valid = 1;
    } else {
      # Not pinned, came from JSON. Only allow if explicitly enabled via env var.
      if (($ENV{GOOGLE_EXTERNAL_ACCOUNT_ALLOW_CUSTOM_UNIVERSES} // '0') eq '1')
      {
        $is_valid = 1;
      } else {
        $log->warnf(
"Custom universe_domain %s detected in JSON but not enabled via GOOGLE_EXTERNAL_ACCOUNT_ALLOW_CUSTOM_UNIVERSES=1",
          $universe_domain
        );
      }
    }
  }

  unless ($is_valid) {
    $log->errorf("URL %s (%s) does not match expected domain (%s)",
      $name, $url_str, $universe_domain);
    Google::Auth::Error->throw(
"URL $name ($url_str) carries security violation: domain does not match $universe_domain or googleapis.com"
    );
  }
}

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Auth::Credentials - Base class for all Google::Auth credential implementations

=head1 SYNOPSIS

    # Subclasses implement fetch_access_token(); callers use:
    my $token = $creds->get_token();
    my $hdrs  = $creds->apply({});

=head1 DESCRIPTION

Base Moo class providing token caching, expiry tracking, pluggable transport integration, URL validation, and Authorization header injection for all Google::Auth credential classes.

=head1 METHODS AND ATTRIBUTES

=over 4

=item * B<access_token>

=item * B<expires_at>

=item * B<universe_domain>

=item * B<quota_project_id>

=item * B<project_id>

=item * B<clock_skew>

=item * B<is_refreshing>

=item * B<transport>

=item * B<fetch_access_token>

=item * B<is_expired>

=item * B<get_token>

=item * B<apply>

=back

=head1 SEE ALSO

L<Google::Auth>, L<Google::Auth::Credentials>

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 LICENSE AND COPYRIGHT

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under the same terms as Perl itself.

=cut
