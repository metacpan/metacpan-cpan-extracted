package FakeHTTP;

# A stand-in for HTTP::Tiny: records each get() and answers from a queue.

use strict;
use warnings;
use JSON::PP ();

sub new { bless { requests => [], answers => [] }, shift }

sub push_json {
    my ( $self, $data, $status ) = @_;
    $status ||= 200;
    push @{ $self->{answers} },
      { status => $status, reason => $status < 400 ? 'OK' : 'Error', content => JSON::PP->new->utf8->canonical->encode($data) };
    return $self;
}

sub push_raw {
    my ( $self, %res ) = @_;
    push @{ $self->{answers} }, \%res;
    return $self;
}

sub get {
    my ( $self, $url, $opts ) = @_;
    push @{ $self->{requests} }, { url => $url, headers => { %{ $opts->{headers} || {} } } };
    my $res = shift @{ $self->{answers} } or die "FakeHTTP: no answer queued for $url\n";
    $res->{success} = $res->{status} >= 200 && $res->{status} < 300 ? 1 : '';
    return $res;
}

sub requests     { @{ $_[0]{requests} } }
sub last_request { $_[0]{requests}[-1] }

1;
