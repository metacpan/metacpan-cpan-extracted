package t::MockResolver;
use strict;
use parent 'Net::DNS::Resolver';
use Test::More;

sub new {
    my $class = shift;
    return bless {
        proxy => Net::DNS::Resolver->new,
        fake_record => {},
    }, $class;
}

# set_fake_record($host, $packet[, $type])
# Without $type, the packet is returned for every query type of $host.
sub set_fake_record {
    my ($self, $host, $packet, $type) = @_;
    $self->{fake_record}{ defined $type ? "$host/$type" : $host } = $packet;
}

sub _make_proxy {
    my $method = shift;
    return sub {
        my $self = shift;
        my $fr = $self->{fake_record};
        my $type = defined $_[1] ? $_[1] : 'A';
        if ($method eq "bgsend" && defined $_[0] && grep { /\A\Q$_[0]\E(?:\/|\z)/ } keys %$fr) {
            # Known host: answer with the packet for this type, or an empty
            # packet if there is none.
            $self->{next_fake_packet} = $fr->{"$_[0]/$type"} || $fr->{$_[0]}
                || Net::DNS::Packet->new($_[0], $type);
            Test::More::note("mock DNS resolver doing fake bgsend() of $_[0]\n")
                if $ENV{VERBOSE};
            return "MOCK";  # magic value that'll not be treated as a socket
        }
        if ($method eq "bgread" && $_[0] eq "MOCK") {
            Test::More::note("mock DNS resolver returning mock packet for bgread.")
                if $ENV{VERBOSE};
            return $self->{next_fake_packet};
        }
        # No verbose conditional on this one because it shouldn't happen:
        Test::More::note("Calling through to Net::DNS::Resolver proxy method '$method'");
        return $self->{proxy}->$method(@_);
    };
}

BEGIN {
    *search = _make_proxy("search");
    *query = _make_proxy("query");
    *send = _make_proxy("send");
    *bgsend = _make_proxy("bgsend");
    *bgread = _make_proxy("bgread");
}

1;
