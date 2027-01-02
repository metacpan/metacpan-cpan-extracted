package PDL::ML::A2A::AgentCard;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    croak 'name is required' unless defined $args{name} && length $args{name};
    croak 'url is required'  unless defined $args{url}  && length $args{url};
    return bless {
        name         => $args{name},
        description  => $args{description}  // '',
        url          => $args{url},
        version      => $args{version}      // '0.001',
        capabilities => $args{capabilities} // { streaming => JSON::PP::false, pushNotifications => JSON::PP::false },
        skills       => $args{skills}       // [],
    }, $class;
}

sub to_hash {
    my ($self) = @_;
    return { %$self };
}

sub to_json {
    my ($self) = @_;
    return encode_json($self->to_hash);
}

sub from_json {
    my ($class, $json) = @_;
    my $data = decode_json($json);
    return $class->new(%$data);
}

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::A2A::AgentCard> (PDL::ML::A2A::AgentCard public interface).

=head2 to_hash

=for ref

C<to_hash> in L<PDL::ML::A2A::AgentCard> (PDL::ML::A2A::AgentCard public interface).

=head2 to_json

=for ref

C<to_json> in L<PDL::ML::A2A::AgentCard> (PDL::ML::A2A::AgentCard public interface).

=head2 from_json

=for ref

C<from_json> in L<PDL::ML::A2A::AgentCard> (PDL::ML::A2A::AgentCard public interface).

=cut
