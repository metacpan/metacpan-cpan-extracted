package Local::Canned;

# Stands in for a server that answers what a test says, for what no real server was recorded
# doing: a proxy that hides the version, a broken answer, a server that is down.
# Local::Replay is the stand-in for everything a server did answer.

use 5.014;
use strict;
use warnings;

use HTTP::Response;
use HTTP::Status qw(status_message);

use SimpleDNSPlus;

our $VERSION = '0.001';

my $URL = 'http://dns.example.net:8053';

# A client and the list of the requests it sends, which grows as it is used. Each request
# gets the next of the answers, and the last one goes on answering. An answer is
# [$status, $body, header => value, ...], or a text for a server that cannot be reached,
# which is the reason LWP would give.
sub client {
  my ($class, $answers, %arguments) = @_;
  my @pending = @{$answers};
  my @sent;
  my $dns = SimpleDNSPlus->new(url => $URL, %arguments);
  $dns->user_agent->add_handler(
    request_send => sub {
      push @sent, $_[0];
      my $answer = @pending > 1 ? shift @pending : $pending[0];
      return ref $answer ? _response(@{$answer}) : _no_answer($answer);
    }
  );
  return ($dns, \@sent);
}

sub _response {
  my ($status, $body, @headers) = @_;
  return HTTP::Response->new($status, status_message($status), \@headers, $body // q{});
}

sub _no_answer {
  my ($why) = @_;
  my $internal_error = HTTP::Response->new(500, $why);    ## no critic (ProhibitMagicNumbers)
  $internal_error->header('Client-Warning' => 'Internal response');
  return $internal_error;
}

1;
