package PDL::ML::Agent::Trace;

use 5.016;
use strict;
use warnings;
use JSON::PP qw(encode_json);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        path   => $args{path},
        events => [],
    }, $class;
}

sub record {
    my ($self, %ev) = @_;
    $ev{ts} //= time();
    push @{ $self->{events} }, \%ev;
    if ($self->{path}) {
        if (open my $fh, '>>:raw', $self->{path}) {
            print {$fh} encode_json(\%ev) . "\n";
            close $fh;
        }
    }
    return 1;
}

sub events { $_[0]->{events} }

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Agent::Trace> (PDL::ML::Agent::Trace public interface).

=head2 record

=for ref

C<record> in L<PDL::ML::Agent::Trace> (PDL::ML::Agent::Trace public interface).

=head2 events

=for ref

C<events> in L<PDL::ML::Agent::Trace> (PDL::ML::Agent::Trace public interface).

=cut
