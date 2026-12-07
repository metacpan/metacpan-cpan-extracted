package Praxo::Candidate::Options;

use strict;
use warnings;
use Praxo::Agent ();

our @ISA = ('Praxo::Agent::AgentOptions');

sub new {
    my ($class, $model) = @_;
    my $self = Praxo::Agent::AgentOptions::new($class, $model);
    $self->{allowed_tools} = undef;
    $self->{allow_no_policy} = 0;
    $self->{allow_all_tools} = 0;
    return $self;
}

sub all_registered_tools {
    my ($self) = @_;
    my $registry = $self->{tools};
    my @names = $registry ? sort keys %{ $registry->{tools} // {} } : ();
    $self->{allowed_tools} = \@names;
    return $self;
}

1;
