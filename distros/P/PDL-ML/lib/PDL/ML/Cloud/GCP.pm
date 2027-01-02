package PDL::ML::Cloud::GCP;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Encode ();
use HTTP::Tiny ();
use JSON::PP ();
use Scalar::Util qw(looks_like_number);

our $VERSION = '0.010';

my $GCP_PROJ_RE = qr/\A[a-z0-9-]+\z/;
my $GCP_LOC_RE  = qr/\A[a-z0-9-]+\z/;
my $RESOURCE_RE = qr/\A[A-Za-z0-9._-]+\z/;

sub CLONE_SKIP { 1 }

sub _default_location { return 'us-central1'; }

sub _service_label { return 'GCP'; }

sub _validate_location {
    my ($class, $val) = @_;
    croak 'location is required' unless defined $val && length $val;
    croak "Invalid location '$val'" unless $val =~ $GCP_LOC_RE;
    return $val;
}

sub _validate_project {
    my ($class, $val) = @_;
    croak 'project is required' unless defined $val && length $val;
    croak "Invalid project '$val'" unless $val =~ $GCP_PROJ_RE;
    return $val;
}

sub _validate_resource_id {
    my ($self, $val, $label) = @_;
    croak "$label is required" unless defined $val && length $val;
    croak "Invalid $label '$val'"
        if $val eq '.' || $val eq '..' || $val !~ $RESOURCE_RE;
    return $val;
}

sub _uri_escape {
    my ($self, $str) = @_;
    my $octets = Encode::encode('UTF-8', $str);
    $octets =~ s/([^A-Za-z0-9._~-])/sprintf('%%%02X', ord($1))/ge;
    return $octets;
}

sub new {
    my ($class, %opts) = @_;
    my $project  = $class->_validate_project($opts{project});
    my $location = $class->_validate_location(
        defined $opts{location} ? $opts{location} : $class->_default_location,
    );
    my $timeout = defined $opts{timeout} ? $opts{timeout} : 30;
    croak 'timeout must be a positive number'
        unless looks_like_number($timeout) && $timeout > 0;

    my $access_token = $opts{access_token};
    my $http_client  = $opts{http_client};
    if (defined $http_client) {
        croak 'http_client must be a coderef' unless ref($http_client) eq 'CODE';
    }

    my $auth;
    if (!defined $access_token && !defined $http_client) {
        my $has_auth = eval { require Google::Auth; 1 };
        if (!$has_auth) {
            croak 'Provide access_token or http_client, or install Google::Auth';
        }
        $auth = Google::Auth->new;
    }

    return bless {
        project      => $project,
        location     => $location,
        timeout      => $timeout,
        access_token => $access_token,
        http_client  => $http_client,
        auth         => $auth,
        ua           => HTTP::Tiny->new(verify_SSL => 1, timeout => $timeout),
    }, $class;
}

sub _get_token {
    my ($self) = @_;
    return $self->{access_token} if defined $self->{access_token};
    return '' if defined $self->{http_client};
    my $tok = $self->{auth}->get_access_token;
    croak 'Failed to acquire access token from Google::Auth'
        unless defined $tok && length $tok;
    return $tok;
}

sub _request {
    my ($self, $method, $url, $payload, $extra_headers) = @_;
    my $label = $self->_service_label;
    my $token = $self->_get_token;
    my %headers = (
        'Accept' => 'application/json',
    );
    if (defined $extra_headers && ref($extra_headers) eq 'HASH') {
        $headers{$_} = $extra_headers->{$_} for keys %$extra_headers;
    }
    $headers{'Authorization'} = "Bearer $token" if defined $token && length $token;

    my %req_opts = (headers => \%headers);
    if (defined $payload) {
        $headers{'Content-Type'} = 'application/json';
        $req_opts{content} = JSON::PP::encode_json($payload);
    }

    my $res = $self->{http_client}
        ? $self->{http_client}->($method, $url, \%req_opts)
        : $self->{ua}->request($method, $url, \%req_opts);

    if (!$res || !$res->{success}) {
        my $status = $res->{status} // 'unknown';
        my $reason = $res->{reason} // 'request failed';
        my $body   = defined $res->{content} ? $res->{content} : '';
        if (defined $token && length $token) {
            $body =~ s/\Q$token\E/[REDACTED]/g;
        }
        croak "$label HTTP $status ($reason): $body";
    }

    return {} unless defined $res->{content} && length $res->{content};
    my $decoded = eval { JSON::PP::decode_json($res->{content}) };
    croak "Invalid JSON response from $label: $@" unless defined $decoded;
    return $decoded;
}

1;
__END__

=head1 NAME

PDL::ML::Cloud::GCP - Shared base class for Google Cloud ML REST clients

=head1 SYNOPSIS

    package PDL::ML::Cloud::MyService;
    use parent qw(PDL::ML::Cloud::GCP);

=head1 DESCRIPTION

C<PDL::ML::Cloud::GCP> provides shared project/location validation, OAuth2
token acquisition via optional L<Google::Auth>, HTTPS transport via
L<HTTP::Tiny> (with C<< verify_SSL => 1 >>), UTF-8-safe RFC 3986 percent-encoding,
and token redaction in HTTP error messages for L<PDL::ML::Cloud::VertexAI>,
L<PDL::ML::Cloud::BigQueryML>, and L<PDL::ML::Cloud::Pretrained>.

=head1 METHODS

=head2 new

=for ref

Create a Google Cloud ML REST client for a GCP project and location.

=for usage

    my $c = PDL::ML::Cloud::GCP->new(
        project => $proj, location => 'us-central1',
        access_token => $tok, http_client => $cb, timeout => 30);

Validates C<project> against C</\A[a-z0-9-]+\z/> and C<location> via the
subclass's location validator. If neither C<access_token> nor C<http_client>
is supplied, loads L<Google::Auth> at runtime.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
